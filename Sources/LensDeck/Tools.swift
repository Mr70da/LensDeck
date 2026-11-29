import Foundation

/// Finds the command-line tools the app uses (yt-dlp for YouTube, ffmpeg/ffprobe for MKV and other
/// formats). Apps started from Finder don't get your shell's PATH, so the usual install folders
/// (Homebrew on Apple silicon and Intel, MacPorts, pip --user) are searched too.
enum Tools {
    static let searchPath: [String] = {
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin",
                    NSHomeDirectory() + "/.local/bin", NSHomeDirectory() + "/bin", "/usr/bin"]
        let env = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        for d in env where !dirs.contains(d) { dirs.append(d) }
        return dirs
    }()

    static func find(_ name: String) -> String? {
        searchPath.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var ytDlp: String? { find("yt-dlp") }
    static var ffmpeg: String? { find("ffmpeg") }
    static var ffprobe: String? { find("ffprobe") }
    static var homebrew: String? { ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) } }

    /// PATH for the tools we start (yt-dlp needs a JavaScript runtime and ffmpeg from the same places).
    static var environmentPath: String { searchPath.joined(separator: ":") }

    static let installCommand = "brew install yt-dlp ffmpeg"
}
