import Foundation

/// Where you stopped in each movie, so it continues from there next time.
/// Kept for the 300 most recent movies; a movie watched to the end (or barely started) is forgotten.
enum PlaybackMemory {
    private static let key = "resumePositions"   // [path: [seconds, duration, lastWatched]]

    private static var all: [String: [Double]] {
        get { UserDefaults.standard.dictionary(forKey: key) as? [String: [Double]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    static func save(_ url: URL, seconds: Double, duration: Double) {
        guard seconds.isFinite, duration.isFinite, duration > 0 else { return }
        var a = all
        if seconds < 15 || seconds > duration - max(60, duration * 0.04) {
            a.removeValue(forKey: url.path)                 // not really started, or finished
        } else {
            a[url.path] = [seconds, duration, Date().timeIntervalSince1970]
        }
        if a.count > 300 {
            for (k, _) in a.sorted(by: { ($0.value[safe: 2] ?? 0) < ($1.value[safe: 2] ?? 0) }).prefix(a.count - 300) {
                a.removeValue(forKey: k)
            }
        }
        all = a
    }

    static func forget(_ url: URL) { var a = all; a.removeValue(forKey: url.path); all = a }

    /// Seconds to continue from, if the movie was left part-way.
    static func position(_ url: URL) -> Double? { all[url.path]?.first }

    /// 0…1 watched, for progress bars (nil = not started or finished).
    static func progress(_ url: URL) -> Double? {
        guard let v = all[url.path], v.count >= 2, v[1] > 0 else { return nil }
        return v[0] / v[1]
    }
}

/// The movies in the same folder as the one playing, in Finder's order ("Episode 2" before "Episode 10").
enum Playlist {
    static let videoExtensions: Set<String> = Remuxer.extensions.union(["mp4", "m4v", "mov", "qt", "3gp", "mpg", "mpeg"])

    static func folder(of url: URL) -> [URL] {
        let dir = url.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        return files.filter { videoExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func neighbor(of url: URL, offset: Int) -> URL? {
        let list = folder(of: url)
        guard let i = list.firstIndex(where: { $0.standardizedFileURL == url.standardizedFileURL }) else { return nil }
        let j = i + offset
        return list.indices.contains(j) ? list[j] : nil
    }
}

/// One subtitle track: a name for the menu and its cues (from an .srt file).
struct SubtitleTrack {
    struct Cue { let start: Double; let end: Double; let text: String }
    let name: String
    let cues: [Cue]

    /// Text showing at `t` seconds (cues are sorted by start).
    func text(at t: Double) -> String? {
        var lo = 0, hi = cues.count - 1, found = -1
        while lo <= hi {                       // last cue starting at or before t
            let mid = (lo + hi) / 2
            if cues[mid].start <= t { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        guard found >= 0 else { return nil }
        // Overlapping cues: show every one that covers t.
        var lines: [String] = []
        var i = found
        while i >= 0, i >= found - 3 {
            if cues[i].start <= t, t < cues[i].end { lines.insert(cues[i].text, at: 0) }
            i -= 1
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// SubRip (.srt) parser: tolerant of BOMs, Windows line ends, missing numbers and <i>/<b>/{\an8} tags.
    static func parseSRT(_ raw: String, name: String) -> SubtitleTrack {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
        var cues: [Cue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let ti = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[ti].components(separatedBy: "-->")
            guard parts.count == 2, let a = time(parts[0]), let b = time(parts[1]) else { continue }
            let body = lines[(ti + 1)...].joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\\{\\\\[^}]*\\}", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { cues.append(Cue(start: a, end: b, text: body)) }
        }
        return SubtitleTrack(name: name, cues: cues.sorted { $0.start < $1.start })
    }

    /// "01:02:03,456" (or with a dot) -> seconds.
    static func time(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        let hms = t.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard hms.count == 3, let h = Double(hms[0]), let m = Double(hms[1]), let sec = Double(hms[2]) else { return nil }
        return h * 3600 + m * 60 + sec
    }

    /// Reads a subtitle file in UTF-8, or the usual legacy encodings (Windows-1256 Arabic, 1252, …).
    static func load(_ url: URL, name: String) -> SubtitleTrack? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let encodings: [String.Encoding] = [.utf8, .utf16, String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.windowsArabic.rawValue))), .windowsCP1252, .isoLatin1]
        for e in encodings {
            if let s = String(data: data, encoding: e) {
                let track = parseSRT(s, name: name)
                if !track.cues.isEmpty { return track }
            }
        }
        return nil
    }

    /// Subtitle files for a movie: next to it ("Movie.srt", "Movie.en.srt", "Movie.Arabic.srt") and ones
    /// taken out of an MKV while it was converted (cache).
    static func files(for movie: URL) -> [(url: URL, name: String)] {
        let base = movie.deletingPathExtension().lastPathComponent
        let dir = movie.deletingLastPathComponent()
        var found: [(URL, String)] = []
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for f in items where f.pathExtension.lowercased() == "srt" {
            let n = f.deletingPathExtension().lastPathComponent
            guard n == base || n.hasPrefix(base + ".") else { continue }
            let tag = n == base ? "" : String(n.dropFirst(base.count + 1))
            found.append((f, tag.isEmpty ? "Subtitles" : languageName(tag)))
        }
        for (f, lang) in Remuxer.extractedSubtitles(for: movie) {
            found.append((f, languageName(lang) + " (from the movie)"))
        }
        return found.sorted { $0.1 < $1.1 }
    }

    static func languageName(_ code: String) -> String {
        let c = code.lowercased()
        if let name = Locale(identifier: "en").localizedString(forLanguageCode: c), c.count <= 3 { return name }
        return code.isEmpty ? "Subtitles" : code
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
