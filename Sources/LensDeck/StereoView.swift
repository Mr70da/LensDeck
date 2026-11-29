import AppKit
import AVFoundation

/// Shows one AVPlayer twice (left eye / right eye). Each eye crops the right half of the
/// source frame, so the glasses in 3D mode (3840x1080) get a proper full-SBS picture
/// no matter how the file was packed. No re-encoding, no Metal: the GPU does the scaling.
final class StereoView: NSView {
    let player: AVPlayer

    var mode: StereoMode = .halfSBS { didSet { relayout() } }
    var swapEyes = false { didSet { relayout() } }
    var videoSize: CGSize = .zero { didSet { relayout() } }
    /// Horizontal shift of each eye in screen pixels. Positive pushes the picture farther away
    /// (left eye moves left, right eye right); negative brings it closer.
    var depthShift: CGFloat = 0 { didSet { relayout() } }
    /// Mouse-placed picture: offset from center (points, per eye) and size (1 = fit the eye).
    /// Both eyes move together, so the 3D depth doesn't change.
    var panOffset: CGPoint = .zero { didSet { relayout() } }
    var zoom: CGFloat = 1 { didSet { relayout() } }

    /// 360/180 playback: VRView underneath draws the video; this view only keeps the HUD and progress bar.
    var vrActive = false { didSet { relayout() } }

    var onOpenURL: ((URL) -> Void)?
    var onClick: (() -> Void)?
    /// Mouse drag in points (dx right, dy up); used to look around in 360 videos.
    var onDrag: ((CGFloat, CGFloat) -> Void)?
    /// Scroll wheel / trackpad pinch: positive = bigger.
    var onZoom: ((CGFloat) -> Void)?
    var onDoubleClick: (() -> Void)?
    private var dragged = false

    /// True when the screen is ~32:9, i.e. the glasses are in 3D mode.
    var isStereoScreen: Bool { bounds.width / max(bounds.height, 1) >= 3.0 }

    private let eyes = [CALayer(), CALayer()]
    private let clips = [CALayer(), CALayer()]
    private let videoLayers: [AVPlayerLayer]
    private let huds = [CATextLayer(), CATextLayer()]
    private var hudHide: DispatchWorkItem?
    private let subs = [CATextLayer(), CATextLayer()]    // subtitles, one per eye
    private let lists = [CATextLayer(), CATextLayer()]   // playlist panel, one per eye
    /// Current subtitle line(s), nil = none.
    var subtitle: String? { didSet { if subtitle != oldValue { updateSubtitle() } } }
    /// Subtitle size, 1 = normal (about 5% of the picture's height).
    var subtitleScale: CGFloat = 1 { didSet { relayout() } }
    /// How far in front of the picture the subtitles float, in pixels of disparity per eye.
    static let subtitlePop: CGFloat = 4
    private let bars = [CALayer(), CALayer()]       // progress track, one per eye
    private let barFills = [CALayer(), CALayer()]
    private var barFraction: CGFloat = 0
    private var barHide: DispatchWorkItem?

    init(player: AVPlayer) {
        self.player = player
        self.videoLayers = [AVPlayerLayer(player: player), AVPlayerLayer(player: player)]
        super.init(frame: .zero)

        let root = CALayer()
        root.backgroundColor = NSColor.black.cgColor
        layer = root          // layer-hosting view: we own the layer tree
        wantsLayer = true

        for i in 0..<2 {
            let eye = eyes[i], clip = clips[i], video = videoLayers[i], hud = huds[i]
            eye.masksToBounds = true
            clip.masksToBounds = true
            video.videoGravity = .resize   // we compute the exact frame ourselves
            video.backgroundColor = NSColor.black.cgColor

            hud.font = NSFont.systemFont(ofSize: StereoView.hudFontSize)
            hud.fontSize = StereoView.hudFontSize
            hud.foregroundColor = NSColor.white.cgColor
            hud.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
            hud.cornerRadius = 10
            hud.alignmentMode = .center
            hud.isWrapped = true
            hud.isHidden = true

            let bar = bars[i], fill = barFills[i]
            bar.backgroundColor = NSColor.white.withAlphaComponent(0.25).cgColor
            bar.cornerRadius = 3
            bar.masksToBounds = true
            bar.isHidden = true
            fill.backgroundColor = NSColor.white.withAlphaComponent(0.9).cgColor
            bar.addSublayer(fill)

            let sub = subs[i]
            sub.alignmentMode = .center
            sub.isWrapped = true
            sub.isHidden = true
            sub.shadowColor = NSColor.black.cgColor     // a soft black outline keeps text readable on any picture
            sub.shadowOpacity = 1
            sub.shadowRadius = 3
            sub.shadowOffset = .zero

            let list = lists[i]
            list.isWrapped = true
            list.isHidden = true
            list.backgroundColor = NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.13, alpha: 0.92).cgColor
            list.cornerRadius = 16

            clip.addSublayer(video)
            eye.addSublayer(clip)
            eye.addSublayer(sub)
            eye.addSublayer(list)
            eye.addSublayer(bar)
            eye.addSublayer(hud)
            root.addSublayer(eye)
        }
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        relayout()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 1
        (huds + subs + lists).forEach { $0.contentsScale = scale }
    }

    func relayout() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let b = bounds
        guard b.width > 0, b.height > 0 else { return }
        layer?.backgroundColor = vrActive ? NSColor.clear.cgColor : NSColor.black.cgColor

        // Glasses in 3D mode -> two eyes side by side. Otherwise show only the left eye (2D preview).
        let eyeCount = isStereoScreen ? 2 : 1
        let eyeW = b.width / CGFloat(eyeCount)
        let aspect = mode.eyeAspect(for: videoSize)

        var w = eyeW, h = eyeW / aspect
        if h > b.height { h = b.height; w = h * aspect }
        w *= zoom; h *= zoom
        let fit = CGRect(x: (eyeW - w) / 2 + panOffset.x, y: (b.height - h) / 2 + panOffset.y, width: w, height: h)

        for i in 0..<2 {
            eyes[i].isHidden = i >= eyeCount
            clips[i].isHidden = vrActive
            eyes[i].frame = CGRect(x: CGFloat(i) * eyeW, y: 0, width: eyeW, height: b.height)
            // Depth: move the two eyes' pictures apart (farther) or together (closer). HUD and bar stay put.
            let shift = eyeCount == 2 ? (i == 0 ? -depthShift : depthShift) : 0
            clips[i].frame = fit.offsetBy(dx: shift, dy: 0)

            // 0 = left / top half of the source, 1 = right / bottom half
            let sourceView = ((i == 0) != swapEyes) ? 0 : 1
            let W = fit.width, H = fit.height
            switch mode {
            case .halfSBS, .fullSBS:
                videoLayers[i].frame = CGRect(x: sourceView == 0 ? 0 : -W, y: 0, width: 2 * W, height: H)
            case .halfTB, .fullTB:
                // Layer coordinates have y pointing up: y = -H shows the TOP half.
                videoLayers[i].frame = CGRect(x: 0, y: sourceView == 0 ? -H : 0, width: W, height: 2 * H)
            case .flat:
                videoLayers[i].frame = CGRect(x: 0, y: 0, width: W, height: H)
            }

            // Subtitles: bottom of the picture (of the eye in 360°), a little in front of it.
            let area = vrActive ? CGRect(x: eyeW * 0.15, y: b.height * 0.12, width: eyeW * 0.7, height: b.height * 0.7)
                                : clips[i].frame
            let fontSize = max(16, min(area.height, b.height) * 0.05 * subtitleScale)
            if let text = subtitle {
                subs[i].string = NSAttributedString(string: text, attributes: [
                    .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: NSColor.white,
                    .paragraphStyle: { let p = NSMutableParagraphStyle(); p.alignment = .center; p.baseWritingDirection = .natural; return p }(),
                ])
                let w = min(area.width * 0.9, eyeW - 20)
                let h = (text as NSString).boundingRect(with: NSSize(width: w, height: 2000), options: [.usesLineFragmentOrigin],
                                                        attributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold)]).height + 8
                let pop = eyeCount == 2 ? (i == 0 ? Self.subtitlePop : -Self.subtitlePop) : 0
                let y = max(area.minY + area.height * 0.05, 8)
                subs[i].frame = CGRect(x: area.midX - w / 2 + pop, y: y, width: w, height: ceil(h))
            }

            // Playlist panel, centered, same place in both eyes.
            let listW = min(eyeW * 0.6, 900), listH = min(b.height * 0.75, 640)
            lists[i].frame = CGRect(x: (eyeW - listW) / 2, y: (b.height - listH) / 2, width: listW, height: listH)

            let hudW = min(eyeW - 40, 1000)
            let hudH = StereoView.textHeight(huds[i].string as? String ?? "", width: hudW - 24) + 20
            huds[i].frame = CGRect(x: (eyeW - hudW) / 2, y: 64, width: hudW, height: hudH)

            // Same position in both eyes -> the bar sits at screen depth.
            let barW = min(eyeW * 0.6, 1100)
            bars[i].frame = CGRect(x: (eyeW - barW) / 2, y: 40, width: barW, height: 6)
            barFills[i].frame = CGRect(x: 0, y: 0, width: barW * barFraction, height: 6)
        }
    }

    private func updateSubtitle() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        subs.forEach { $0.isHidden = subtitle == nil }
        CATransaction.commit()
        relayout()
    }

    /// Shows (or with nil hides) the playlist panel in both eyes.
    func showList(_ text: NSAttributedString?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in lists { l.string = text; l.isHidden = text == nil }
        CATransaction.commit()
    }

    /// Show the timeline at `fraction` (0...1). `sticky` keeps it up (while paused); otherwise it fades after a moment.
    func showProgress(_ fraction: Double, sticky: Bool) {
        barFraction = CGFloat(fraction.isFinite ? min(max(fraction, 0), 1) : 0)
        bars.forEach { $0.isHidden = false }
        relayout()
        barHide?.cancel()
        barHide = nil
        guard !sticky else { return }
        let work = DispatchWorkItem { [weak self] in self?.hideProgress() }
        barHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    func hideProgress() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bars.forEach { $0.isHidden = true }
        CATransaction.commit()
    }

    static let hudFontSize: CGFloat = 24

    /// Height the HUD needs for `text` wrapped at `width`, so long help text isn't cut off.
    static func textHeight(_ text: String, width: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: hudFontSize)
        let r = (text as NSString).boundingRect(with: NSSize(width: max(width, 50), height: 10_000),
                                                options: [.usesLineFragmentOrigin], attributes: [.font: font])
        return ceil(r.height)
    }

    /// Show a message in both eyes at the same spot (so it sits at screen depth).
    func flash(_ text: String, duration: TimeInterval = 2.5) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for hud in huds {
            hud.string = text
            hud.isHidden = false
        }
        CATransaction.commit()
        relayout()

        hudHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.huds.forEach { $0.isHidden = true } }
        hudHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    // MARK: Mouse / drag and drop

    override func mouseDown(with event: NSEvent) { dragged = false }

    override func mouseDragged(with event: NSEvent) {
        dragged = true
        onDrag?(event.deltaX, -event.deltaY)
    }

    override func mouseUp(with event: NSEvent) {
        guard !dragged else { return }                        // the end of a drag, not a click
        if event.clickCount == 1 { onClick?() }
        if event.clickCount == 2 { onClick?(); onDoubleClick?() }   // undo the first click's play/pause
    }

    override func scrollWheel(with event: NSEvent) {
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        if dy != 0 { onZoom?(dy * 0.005) }
    }

    override func magnify(with event: NSEvent) { onZoom?(event.magnification) }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                         options: [.urlReadingFileURLsOnly: true]) as? [URL]
        guard let url = urls?.first else { return false }
        onOpenURL?(url)
        return true
    }
}
