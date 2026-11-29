import Foundation
import VideoToolbox

/// Downloads a YouTube video with yt-dlp into a playable MP4 (AV1 when the Mac decodes it in hardware,
/// else H.264) and reports what kind of video it is (flat, 3D, 360).
final class YouTubeFetcher {
    struct Video {
        let file: URL
        let id: String
        let title: String
        let size: CGSize
        let spherical: Bool          // yt-dlp marks 360/180 formats "…s, mesh"
        let sphericalInfo: SphericalInfo?   // read from the video stream: 180 vs 360, eye packing
    }

    enum Failure: LocalizedError {
        case noYtDlp, failed(String)
        var errorDescription: String? {
            switch self {
            case .noYtDlp: return "YouTube needs yt-dlp. In Terminal run:  brew install yt-dlp"
            case .failed(let log): return "Couldn't get this video.\n\(log)"
            }
        }
    }

    static let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LensDeck/YouTube", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private static let keepCached = 5

    static func videoID(from url: URL) -> String? {
        guard let host = url.host?.lowercased(), host.contains("youtube.com") || host.contains("youtu.be") else { return nil }
        if host.contains("youtu.be") { return url.pathComponents.dropFirst().first }
        if url.path == "/watch" {
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
        }
        let parts = url.pathComponents   // /shorts/ID, /live/ID, /embed/ID
        if parts.count >= 3, ["shorts", "live", "embed"].contains(parts[1]) { return parts[2] }
        return nil
    }

    private var process: Process?
    private var cancelled = false

    func cancel() { cancelled = true; process?.terminate() }

    /// progress (0…1, status text) and completion arrive on the main queue.
    func fetch(id: String, progress: @escaping (Double, String) -> Void,
               completion: @escaping (Result<Video, Error>) -> Void) {
        let finish = { (r: Result<Video, Error>) in DispatchQueue.main.async { completion(r) } }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            guard let ytdlp = Tools.ytDlp else {
                return finish(.failure(Failure.noYtDlp))
            }
            // Video codecs macOS can play: AV1 only with hardware decode (M3/A17 Pro and newer); H.264 always.
            // YouTube's VP9 isn't playable by AVFoundation. 360/180 ("mesh") versions come first, up to 8K
            // (an 8K VR180 is 3840 per eye); flat videos stop at 4K.
            let av1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
            var selectors: [String] = []
            if av1 { selectors.append("bv*[vcodec^=av01][format_note*=mesh][width<=7680]+ba[ext=m4a]") }
            selectors.append("bv*[vcodec^=avc1][format_note*=mesh]+ba[ext=m4a]")
            if av1 { selectors.append("bv*[vcodec^=av01][width<=3840]+ba[ext=m4a]") }
            selectors += ["bv*[vcodec^=avc1][width<=3840]+ba[ext=m4a]", "b[ext=mp4]"]

            let template = Self.cacheDir.appendingPathComponent("%(id)s.%(ext)s").path
            let args = [
                // -k keeps the video-only part: merging drops YouTube's 180/360 metadata, so we read it there.
                "--no-playlist", "--newline", "--no-warnings", "--no-simulate", "--progress", "-k",
                "-f", selectors.joined(separator: "/"), "--merge-output-format", "mp4",
                "--print", "before_dl:SBSINFO\t%(id)s\t%(width)s\t%(height)s\t%(format_note)s\t%(title)s",
                "--print", "after_move:SBSFILE\t%(filepath)s",
                "-o", template, "https://www.youtube.com/watch?v=\(id)",
            ]
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ytdlp)
            p.arguments = args
            var env = ProcessInfo.processInfo.environment   // yt-dlp needs ffmpeg and deno from Homebrew
            env["PATH"] = Tools.environmentPath + ":/bin"
            p.environment = env
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err

            var info: (id: String, w: Int, h: Int, note: String, title: String)?
            var file: URL?
            var errLog = Data()
            var part = 0, rawLast = 0.0, lastPct = -1.0
            var buffer = ""
            err.fileHandleForReading.readabilityHandler = { errLog.append($0.availableData) }
            out.fileHandleForReading.readabilityHandler = { h in
                buffer += String(decoding: h.availableData, as: UTF8.self)
                while let nl = buffer.firstIndex(of: "\n") {
                    let line = String(buffer[..<nl]); buffer.removeSubrange(...nl)
                    let f = line.components(separatedBy: "\t")
                    if f.first == "SBSINFO", f.count >= 6 {
                        info = (f[1], Int(f[2]) ?? 0, Int(f[3]) ?? 0, f[4], f[5...].joined(separator: "\t"))
                    } else if f.first == "SBSFILE", f.count >= 2 {
                        file = URL(fileURLWithPath: f[1])
                    } else if line.hasPrefix("[download]"), let r = line.range(of: #"(\d+(\.\d+)?)%"#, options: .regularExpression),
                              let pct = Double(line[r].dropLast()) {
                        // Video downloads first, then audio; a percentage falling back marks the switch.
                        if pct + 20 < rawLast { part += 1 }
                        rawLast = pct
                        // Video is ~90% of the bytes; audio the rest.
                        let total = part == 0 ? pct / 100 * 0.9 : 0.9 + pct / 100 * 0.1
                        if abs(total - lastPct) >= 0.005 {
                            lastPct = total
                            let status = part == 0 ? "Downloading video" : "Downloading audio"
                            DispatchQueue.main.async { progress(total, status) }
                        }
                    } else if line.hasPrefix("[Merger]") {
                        DispatchQueue.main.async { progress(1, "Joining video and audio") }
                    }
                }
            }

            process = p
            do { try p.run() } catch { return finish(.failure(error)) }
            p.waitUntilExit()
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            process = nil
            if cancelled { return }

            guard p.terminationStatus == 0, let file, FileManager.default.fileExists(atPath: file.path) else {
                let tail = String(decoding: errLog, as: UTF8.self).split(separator: "\n")
                    .filter { $0.contains("ERROR") }.suffix(2).joined(separator: "\n")
                return finish(.failure(Failure.failed(tail.isEmpty ? "yt-dlp exited with \(p.terminationStatus)" : tail)))
            }
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            let i = info ?? (id, 0, 0, "", id)
            let sphericalInfo = Self.sphericalInfo(id: i.id, merged: file)
            Self.pruneCache(keeping: file)
            finish(.success(Video(file: file, id: i.id, title: i.title, size: CGSize(width: i.w, height: i.h),
                                  spherical: i.note.contains("mesh") || i.note.range(of: #"\d+s\b"#, options: .regularExpression) != nil,
                                  sphericalInfo: sphericalInfo)))
        }
    }

    /// Reads 180/360 metadata from the kept video-only part (then deletes the parts), and remembers it
    /// next to the cached MP4 so re-opening the video from the cache still knows its layout.
    private static func sphericalInfo(id: String, merged: URL) -> SphericalInfo? {
        let fm = FileManager.default
        let sidecar = cacheDir.appendingPathComponent("\(id).spherical.json")
        let parts = ((try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("\(id).f") }      // e.g. ID.f571.mp4, ID.f140.m4a
        var found: SphericalInfo?
        for part in parts where part.pathExtension == "mp4" { found = found ?? SphericalInfo.read(part) }
        parts.forEach { try? fm.removeItem(at: $0) }
        if found == nil { found = SphericalInfo.read(merged) }        // single-file downloads keep it
        if let found, let data = try? JSONEncoder().encode(found) {
            try? data.write(to: sidecar)
            return found
        }
        return (try? Data(contentsOf: sidecar)).flatMap { try? JSONDecoder().decode(SphericalInfo.self, from: $0) }
    }

    private static func pruneCache(keeping keep: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        files.filter { $0.pathExtension == "mp4" && $0 != keep && !$0.lastPathComponent.contains(".f") }
            .sorted { date($0) > date($1) }
            .dropFirst(keepCached - 1)
            .forEach {
                try? fm.removeItem(at: $0)
                try? fm.removeItem(at: $0.deletingPathExtension().appendingPathExtension("spherical.json"))
            }
    }
}
