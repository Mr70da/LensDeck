import AVFoundation
import AppKit

/// Everything that follows one movie while it plays: subtitles (files next to it, ones taken out of an
/// MKV, or the movie's own text tracks) drawn in both eyes, the remembered position, and the end of the movie.
final class MovieSession: NSObject, AVPlayerItemLegibleOutputPushDelegate {
    private let player: AVPlayer
    private let view: StereoView
    private(set) var movie: URL?
    private weak var item: AVPlayerItem?

    private enum Source { case file(SubtitleTrack), embedded(AVMediaSelectionOption, AVMediaSelectionGroup) }
    private var sources: [(name: String, source: Source)] = []
    private(set) var selected: Int?          // index into sources, nil = off
    /// Seconds added to subtitle times (positive = later), for files that are out of sync.
    private(set) var delay: Double = 0
    private var timeObserver: Any?
    private var legible: AVPlayerItemLegibleOutput?
    private var lastSave = Date.distantPast
    /// The movie played to its end.
    var onFinished: (() -> Void)?

    init(player: AVPlayer, view: StereoView) {
        self.player = player
        self.view = view
        super.init()
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] t in
            self?.tick(t.seconds)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(ended(_:)), name: AVPlayerItem.didPlayToEndTimeNotification, object: nil)
    }

    /// A new movie starts: `original` is the file you opened, `item` what AVFoundation plays.
    func begin(original: URL, item: AVPlayerItem) {
        save()
        movie = original
        self.item = item
        delay = 0
        selected = nil
        view.subtitle = nil
        sources = SubtitleTrack.files(for: original).compactMap { f in
            SubtitleTrack.load(f.url, name: f.name).map { (f.name, Source.file($0)) }
        }
        let out = AVPlayerItemLegibleOutput()
        out.suppressesPlayerRendering = true          // we draw them ourselves, once per eye
        out.setDelegate(self, queue: .main)
        item.add(out)
        legible = out
        Task { @MainActor [weak self] in
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible), let self, self.item === item else { return }
            for o in group.options where !o.hasMediaCharacteristic(.containsOnlyForcedSubtitles) {
                self.sources.append((o.displayName + " (from the movie)", .embedded(o, group)))
            }
            self.autoSelect()
        }
        autoSelect()
    }

    /// Subtitles on by default when there are any, preferring the language you picked last time.
    private func autoSelect() {
        guard selected == nil || sources.indices.contains(selected!) == false else { return }
        guard Settings.subtitlesOn, !sources.isEmpty else { select(nil); return }
        let preferred = UserDefaults.standard.string(forKey: "subtitleLanguage") ?? ""
        let i = sources.firstIndex { !preferred.isEmpty && $0.name.hasPrefix(preferred) } ?? 0
        select(i)
    }

    private func select(_ i: Int?) {
        selected = i
        view.subtitle = nil
        if let item {
            for case let (_, .embedded(_, group)) in sources { item.select(nil, in: group); break }
            if let i, case let .embedded(option, group) = sources[i].source { item.select(option, in: group) }
        }
    }

    /// T: off → each track → off. Returns the message to show.
    func cycle() -> String {
        guard !sources.isEmpty else { return "No subtitles for this movie\nPut an .srt file with the same name next to it" }
        let next: Int? = selected.map { $0 + 1 < sources.count ? $0 + 1 : nil } ?? 0
        select(next)
        Settings.subtitlesOn = next != nil
        if let next {
            UserDefaults.standard.set(sources[next].name.components(separatedBy: " (").first, forKey: "subtitleLanguage")
            return "Subtitles: \(sources[next].name)   (\(next + 1) of \(sources.count) · T to change)"
        }
        return "Subtitles off   (T to turn on)"
    }

    /// Z / X: subtitles earlier / later.
    func shift(by seconds: Double) -> String {
        delay += seconds
        tick(player.currentTime().seconds)
        return String(format: "Subtitle delay %+.1f s   (Z earlier · X later)", delay)
    }

    var hasSubtitles: Bool { !sources.isEmpty }

    private func tick(_ t: Double) {
        if let i = selected, sources.indices.contains(i), case let .file(track) = sources[i].source {
            view.subtitle = track.text(at: t - delay)
        }
        if Date().timeIntervalSince(lastSave) > 5, player.timeControlStatus == .playing { save() }
    }

    /// Remember where this movie is (called every few seconds, on pause and when leaving it).
    func save() {
        guard let movie, let item, item === player.currentItem else { return }
        lastSave = Date()
        PlaybackMemory.save(movie, seconds: player.currentTime().seconds, duration: item.duration.seconds)
    }

    @objc private func ended(_ note: Notification) {
        guard let movie, (note.object as? AVPlayerItem) === item else { return }
        PlaybackMemory.forget(movie)
        onFinished?()
    }

    // The movie's own text subtitles (MP4/MOV tracks).
    func legibleOutput(_ output: AVPlayerItemLegibleOutput, didOutputAttributedStrings strings: [NSAttributedString],
                       nativeSampleBuffers nativeSamples: [Any], forItemTime itemTime: CMTime) {
        guard let i = selected, sources.indices.contains(i), case .embedded = sources[i].source else { return }
        let text = strings.map(\.string).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        view.subtitle = text.isEmpty ? nil : text
    }
}
