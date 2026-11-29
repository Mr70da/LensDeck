import Foundation
import CryptoKit

/// Makes MKV (and other containers macOS can't open) playable by repackaging them into MP4 with ffmpeg.
/// H.264/HEVC video is copied untouched (no quality loss, runs at disk speed). Audio AVFoundation
/// can't decode (DTS, TrueHD, FLAC, Opus…) becomes AAC. Other video codecs get re-encoded on the GPU.
/// Results are cached, so opening the same movie again starts instantly.
final class Remuxer {
    enum Failure: LocalizedError {
        case noFFmpeg, probeFailed, noVideo, ffmpegFailed(String)
        var errorDescription: String? {
            switch self {
            case .noFFmpeg: return "MKV needs ffmpeg. In Terminal run:  brew install ffmpeg"
            case .probeFailed: return "ffmpeg couldn't read this file."
            case .noVideo: return "This file has no video track."
            case .ffmpegFailed(let log): return "Conversion failed.\n\(log)"
            }
        }
    }

    static let extensions: Set<String> = ["mkv", "mk3d", "webm", "avi", "ts", "m2ts", "mts", "flv", "wmv", "ogv"]
    static func needsRemux(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    private static let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LensDeck", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private static let keepCached = 3   // converted movies are as big as the originals

    private static func tool(_ name: String) -> String? { Tools.find(name) }

    /// Same file (path + size + date) -> same cache name.
    static func cachedURL(for url: URL) -> URL {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let key = "\(url.path)|\(attrs?[.size] ?? 0)|\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent("\(hash).mp4")
    }

    static func cached(_ url: URL) -> URL? {
        let out = cachedURL(for: url)
        guard FileManager.default.fileExists(atPath: out.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: out.path)  // mark as recently used
        return out
    }

    /// Subtitle files taken out of `movie` (an MKV) when it was converted: (file, language code).
    static func extractedSubtitles(for movie: URL) -> [(URL, String)] {
        guard needsRemux(movie) else { return [] }
        let prefix = cachedURL(for: movie).deletingPathExtension().lastPathComponent + ".s"
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "srt" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { f in
                let parts = f.deletingPathExtension().lastPathComponent.split(separator: ".")
                return (f, parts.count >= 3 ? String(parts[2]) : "")
            }
    }

    private var process: Process?
    private var cancelled = false

    func cancel() {
        cancelled = true
        process?.terminate()
    }

    /// progress and completion are called on the main queue.
    func convert(_ url: URL, progress: @escaping (Double) -> Void,
                 completion: @escaping (Result<URL, Error>) -> Void) {
        let finish = { (r: Result<URL, Error>) in DispatchQueue.main.async { completion(r) } }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            guard let ffmpeg = Self.tool("ffmpeg"), let ffprobe = Self.tool("ffprobe") else {
                return finish(.failure(Failure.noFFmpeg))
            }
            guard let info = Self.probe(ffprobe, url) else { return finish(.failure(Failure.probeFailed)) }
            guard let video = info.streams.first(where: { $0.codec_type == "video" && $0.disposition?.attached_pic != 1 })
            else { return finish(.failure(Failure.noVideo)) }

            var args = ["-hide_banner", "-nostdin", "-y", "-i", url.path, "-map", "0:\(video.index)"]
            let vcodec = video.codec_name ?? ""
            if vcodec == "hevc" {
                args += ["-c:v", "copy", "-tag:v", "hvc1"]       // hvc1 tag is required for macOS to play HEVC
            } else if vcodec == "h264" {
                args += ["-c:v", "copy"]
            } else {
                args += ["-c:v", "hevc_videotoolbox", "-q:v", "70", "-tag:v", "hvc1"]   // VP9, AV1, MPEG-2…
            }

            let playable: Set<String> = ["aac", "ac3", "eac3", "mp3", "alac"]
            let audio = info.streams.filter { $0.codec_type == "audio" }
            for (n, a) in audio.enumerated() {
                args += ["-map", "0:\(a.index)"]
                if playable.contains(a.codec_name ?? "") {
                    args += ["-c:a:\(n)", "copy"]
                } else {
                    args += ["-c:a:\(n)", "aac", "-b:a:\(n)", "384k", "-ac:a:\(n)", "\(min(a.channels ?? 2, 6))"]
                }
            }
            let out = Self.cachedURL(for: url)
            let partial = out.deletingPathExtension().appendingPathExtension("partial.mp4")
            args += ["-sn", "-dn", "-progress", "pipe:1", "-nostats", partial.path]
            // Text subtitles (SRT, ASS, WebVTT…) go to .srt files next to the conversion, so both eyes can
            // show them. Picture subtitles (PGS/VobSub) can't be turned into text and are skipped.
            let textSubs: Set<String> = ["subrip", "srt", "ass", "ssa", "webvtt", "mov_text", "text"]
            for sub in info.streams where sub.codec_type == "subtitle" && textSubs.contains(sub.codec_name ?? "") {
                let lang = (sub.tags?["language"] ?? sub.tags?["title"] ?? "und").replacingOccurrences(of: "/", with: "-")
                let file = out.deletingPathExtension().appendingPathExtension("s\(sub.index).\(lang).srt")
                args += ["-map", "0:\(sub.index)", "-c:s", "srt", file.path]
            }

            let p = Process()
            p.executableURL = URL(fileURLWithPath: ffmpeg)
            p.arguments = args
            let stdout = Pipe(), stderr = Pipe()
            p.standardOutput = stdout
            p.standardError = stderr
            var errLog = Data()
            stderr.fileHandleForReading.readabilityHandler = { h in errLog.append(h.availableData) }

            let duration = info.format?.duration.flatMap(Double.init) ?? 0
            var lastPct = -1
            stdout.fileHandleForReading.readabilityHandler = { h in
                guard duration > 0, let text = String(data: h.availableData, encoding: .utf8) else { return }
                for line in text.split(separator: "\n") where line.hasPrefix("out_time_us=") {
                    guard let us = Double(line.dropFirst("out_time_us=".count)) else { continue }
                    let pct = Int(min(us / 1e6 / duration, 1) * 100)
                    if pct != lastPct {
                        lastPct = pct
                        DispatchQueue.main.async { progress(Double(pct) / 100) }
                    }
                }
            }

            process = p
            do { try p.run() } catch { return finish(.failure(error)) }
            p.waitUntilExit()
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            process = nil

            if cancelled || p.terminationStatus != 0 {
                try? FileManager.default.removeItem(at: partial)
                if cancelled { return }
                let tail = String(decoding: errLog, as: UTF8.self)
                    .split(separator: "\n").suffix(2).joined(separator: "\n")
                return finish(.failure(Failure.ffmpegFailed(tail)))
            }
            try? FileManager.default.removeItem(at: out)
            do { try FileManager.default.moveItem(at: partial, to: out) } catch { return finish(.failure(error)) }
            Self.pruneCache()
            finish(.success(out))
        }
    }

    /// Keep only the most recently used conversions.
    private static func pruneCache() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        let sorted = files.filter { $0.pathExtension == "mp4" && !$0.lastPathComponent.contains(".partial.") }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
        sorted.dropFirst(keepCached).forEach { movie in
            try? fm.removeItem(at: movie)
            let prefix = movie.deletingPathExtension().lastPathComponent + ".s"
            files.filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "srt" }.forEach { try? fm.removeItem(at: $0) }
        }
    }

    // MARK: ffprobe

    private struct Probe: Decodable {
        struct Stream: Decodable {
            struct Disposition: Decodable { let attached_pic: Int? }
            let index: Int
            let codec_type: String?
            let codec_name: String?
            let channels: Int?
            let disposition: Disposition?
            let tags: [String: String]?
        }
        struct Format: Decodable { let duration: String? }
        let streams: [Stream]
        let format: Format?
    }

    private static func probe(_ ffprobe: String, _ url: URL) -> Probe? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffprobe)
        p.arguments = ["-v", "error", "-show_entries",
                       "format=duration:stream=index,codec_type,codec_name,channels:stream_disposition=attached_pic:stream_tags=language,title",
                       "-of", "json", url.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return try? JSONDecoder().decode(Probe.self, from: data)
    }
}
