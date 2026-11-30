import AppKit
import AVFoundation

/// The start screen: the four main things to do as big cards, glasses controls, recent movies with
/// thumbnails and a footer with volume, settings and help. Shown at launch, when nothing is playing,
/// and from File › Home (⇧⌘H). Drop a movie anywhere on it to play it.
final class HomeView: NSView {
    enum Action {
        case openMovie, youTube, browser, virtualDesktop
        case glasses3D, fullScreen, nextScreen, screenSize
        case volumeDown, volumeUp, settings, shortcuts, setupGuide, quit, phone, windowsPC
        case recent(URL)
    }

    struct Status {
        var glassesOnUSB = false
        var glassesScreen = false
        var glassesIn3D = false
        var headTracking = false
        var volume: Float = 1
        var phone: String?
        var screenSize: Double = 1
    }

    var onAction: ((Action) -> Void)?

    private let scroll = NSScrollView()
    private let content = NSStackView()
    private var thumbnails: [URL: NSImage] = [:]
    private var lastRecent: [URL] = []
    private var lastStatus = Status()
    private var dropHighlight = false { didSet { needsDisplay = true } }

    static let background = NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.10, alpha: 1)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Self.background.cgColor
        appearance = NSAppearance(named: .darkAqua)

        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = 22
        content.edgeInsets = NSEdgeInsets(top: 34, left: 24, bottom: 28, right: 24)
        content.translatesAutoresizingMaskIntoConstraints = false
        let doc = CenteringView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(content)
        scroll.documentView = doc
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.frame = bounds
        scroll.autoresizingMask = [.width, .height]
        addSubview(scroll)
        NSLayoutConstraint.activate([
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            doc.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            content.centerXAnchor.constraint(equalTo: doc.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: doc.centerYAnchor).with(priority: .defaultLow),
            content.topAnchor.constraint(greaterThanOrEqualTo: doc.topAnchor),
            content.bottomAnchor.constraint(lessThanOrEqualTo: doc.bottomAnchor),
        ])
        registerForDraggedTypes([.fileURL])
        reload(recent: [], status: Status())
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    /// Rebuilds the screen (recent movies and status change).
    func reload(recent: [URL], status: Status) {
        lastRecent = recent
        lastStatus = status
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }

        content.addArrangedSubview(header(status))

        let main = row([
            Card("film", "Open Movie", "3D, 360° and iPhone spatial videos", .openMovie, accent: .systemBlue),
            Card("play.rectangle.fill", "YouTube", "Watch in VR: 360°, VR180, 3D", .youTube, accent: .systemRed),
            Card("globe", "Web Browser", "Any site, VR websites (WebXR)", .browser, accent: .systemTeal),
            Card("display.2", "Virtual Desktop", "Work on floating screens", .virtualDesktop, accent: .systemPurple),
        ], spacing: 18)
        content.addArrangedSubview(main)

        let glasses = Pill(status.glassesIn3D ? "Glasses: 3D" : "Glasses: 2D", "eyeglasses", .glasses3D)
        glasses.highlighted = status.glassesIn3D
        content.addArrangedSubview(section("Glasses", row([
            glasses,
            Pill(status.screenSize >= 0.995 ? "2D Size: 100%" : "2D Size: \(Int((status.screenSize * 100).rounded()))%",
                 "rectangle.inset.filled", .screenSize),
            Pill("Full Screen", "arrow.up.left.and.arrow.down.right", .fullScreen),
            Pill("Next Screen", "rectangle.on.rectangle", .nextScreen),
            Pill(status.phone.map { "Phone: \($0)" } ?? "Phone Controller", "iphone.gen3.radiowaves.left.and.right", .phone),
            Pill("Windows PC", "pc", .windowsPC),
        ], spacing: 10)))

        if !recent.isEmpty {
            let cards = recent.prefix(5).map { url -> RecentCard in
                let c = RecentCard(url: url, action: .recent(url))
                c.image = thumbnails[url]
                if thumbnails[url] == nil { loadThumbnail(url) }
                return c
            }
            let started = recent.prefix(5).contains { PlaybackMemory.progress($0) != nil }
            content.addArrangedSubview(section(started ? "Continue Watching" : "Recent", row(cards, spacing: 12)))
        } else {
            let hint = NSTextField(labelWithString: "Drop a movie here to play it")
            hint.font = .systemFont(ofSize: 14, weight: .medium)
            hint.textColor = NSColor.white.withAlphaComponent(0.35)
            content.addArrangedSubview(hint)
        }

        content.addArrangedSubview(footer(status))
        wireActions(in: content)
    }

    // MARK: Pieces

    private func header(_ s: Status) -> NSView {
        let icon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
        let title = NSTextField(labelWithString: "LensDeck")
        title.font = .systemFont(ofSize: 34, weight: .bold)
        title.textColor = .white
        let sub = NSTextField(labelWithString: "3D movies, 180° / 360° video, VR websites and work screens on your glasses")
        sub.font = .systemFont(ofSize: 14)
        sub.textColor = NSColor.white.withAlphaComponent(0.55)
        let texts = NSStackView(views: [title, sub])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2
        let top = NSStackView(views: [icon, texts])
        top.spacing = 14

        let glasses: Chip = !s.glassesOnUSB && !s.glassesScreen ? Chip("Glasses not connected", .systemOrange)
            : !s.glassesOnUSB ? Chip("Glasses: display only (no USB)", .systemYellow)
            : !s.glassesScreen ? Chip("Glasses on USB · no picture yet", .systemYellow)
            : Chip(s.glassesIn3D ? "Glasses connected · 3D" : "Glasses connected · 2D", .systemGreen)
        let chips = row([
            glasses,
            Chip(s.headTracking ? "Head tracking on" : "Head tracking off", s.headTracking ? .systemGreen : .systemGray),
            Chip("Volume \(Int((s.volume * 100).rounded()))%", s.volume > 1 ? .systemOrange : .systemGray),
        ], spacing: 8)
        let col = NSStackView(views: [top, chips])
        col.orientation = .vertical
        col.spacing = 14
        return col
    }

    private func footer(_ s: Status) -> NSView {
        let vol = NSTextField(labelWithString: "\(Int((s.volume * 100).rounded()))%")
        vol.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        vol.textColor = .white
        vol.alignment = .center
        vol.widthAnchor.constraint(equalToConstant: 46).isActive = true
        let volume = row([Pill("", "speaker.wave.1.fill", .volumeDown, compact: true), vol,
                          Pill("", "speaker.wave.3.fill", .volumeUp, compact: true)], spacing: 4)
        volume.toolTip = "Volume (⌘↑ / ⌘↓, up to 200%)"
        return row([
            volume, separator(),
            Pill("Settings", "gearshape", .settings), Pill("Shortcuts", "keyboard", .shortcuts),
            Pill("Setup Guide", "checklist", .setupGuide), separator(),
            Pill("Quit", "power", .quit),
        ], spacing: 10)
    }

    private func separator() -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        v.widthAnchor.constraint(equalToConstant: 1).isActive = true
        v.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return v
    }

    private func section(_ title: String, _ body: NSView) -> NSView {
        let l = NSTextField(labelWithString: title.uppercased())
        l.font = .systemFont(ofSize: 11, weight: .bold)
        l.textColor = NSColor.white.withAlphaComponent(0.45)
        let s = NSStackView(views: [l, body])
        s.orientation = .vertical
        s.alignment = .centerX
        s.spacing = 8
        return s
    }

    private func row(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let r = NSStackView(views: views)
        r.orientation = .horizontal
        r.spacing = spacing
        r.alignment = .centerY
        return r
    }

    private func wireActions(in v: NSView) {
        if let b = v as? HomeButton { b.onClick = { [weak self] in self?.onAction?(b.action) } }
        v.subviews.forEach { wireActions(in: $0) }
    }

    private func loadThumbnail(_ url: URL) {
        let playable = Remuxer.needsRemux(url) ? Remuxer.cached(url) : url
        guard let file = playable else { return }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 480, height: 270)
        gen.generateCGImagesAsynchronously(forTimes: [NSValue(time: CMTime(seconds: 30, preferredTimescale: 600))]) { [weak self] _, img, _, _, _ in
            guard let img else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                self.thumbnails[url] = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
                self.reload(recent: self.lastRecent, status: self.lastStatus)
            }
        }
    }

    // MARK: Drop a movie

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard movieURL(sender) != nil else { return [] }
        dropHighlight = true
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { dropHighlight = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropHighlight = false
        guard let url = movieURL(sender) else { return false }
        onAction?(.recent(url))
        return true
    }
    private func movieURL(_ info: NSDraggingInfo) -> URL? {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard dropHighlight else { return }
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 12, dy: 12), xRadius: 20, yRadius: 20)
        p.lineWidth = 3
        p.setLineDash([12, 8], count: 2, phase: 0)
        NSColor.systemBlue.setStroke()
        p.stroke()
    }
}

// MARK: - Controls

/// Base for everything clickable on the home screen: hover and press highlight, keyboard accessible.
class HomeButton: NSView {
    let action: HomeView.Action
    var onClick: (() -> Void)?
    var highlighted = false { didSet { updateColor() } }
    private var hovering = false { didSet { updateColor() } }
    private var pressed = false { didSet { updateColor() } }
    var baseAlpha: CGFloat { 0.07 }
    var accent: NSColor = .systemBlue

    init(action: HomeView.Action, title: String) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        toolTip = title.isEmpty ? nil : title
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func updateColor() {
        let a = pressed ? baseAlpha + 0.18 : hovering ? baseAlpha + 0.09 : baseAlpha
        layer?.backgroundColor = highlighted ? accent.withAlphaComponent(pressed ? 0.8 : hovering ? 0.7 : 0.55).cgColor
            : NSColor.white.withAlphaComponent(a).cgColor
        layer?.borderColor = hovering ? accent.withAlphaComponent(0.6).cgColor : NSColor.white.withAlphaComponent(0.06).cgColor
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { onClick?() }
    }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}

/// Big card: colored symbol, title, one-line description.
private final class Card: HomeButton {
    init(_ symbol: String, _ title: String, _ subtitle: String, _ action: HomeView.Action, accent: NSColor) {
        super.init(action: action, title: title)
        self.accent = accent
        layer?.cornerRadius = 20
        layer?.borderWidth = 1
        let badge = NSView()
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 16
        badge.layer?.backgroundColor = accent.withAlphaComponent(0.22).cgColor
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 30, weight: .medium))
        image.contentTintColor = accent
        image.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(image)
        let t = NSTextField(labelWithString: title)
        t.font = .systemFont(ofSize: 18, weight: .semibold)
        t.textColor = .white
        let s = NSTextField(wrappingLabelWithString: subtitle)
        s.font = .systemFont(ofSize: 12.5)
        s.textColor = NSColor.white.withAlphaComponent(0.55)
        s.preferredMaxLayoutWidth = 168
        let stack = NSStackView(views: [badge, t, s])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(14, after: badge)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 200), heightAnchor.constraint(equalToConstant: 176),
            badge.widthAnchor.constraint(equalToConstant: 56), badge.heightAnchor.constraint(equalToConstant: 56),
            image.centerXAnchor.constraint(equalTo: badge.centerXAnchor), image.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
        ])
        updateColor()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }
}

/// Small rounded button: symbol and optional text.
private final class Pill: HomeButton {
    init(_ title: String, _ symbol: String, _ action: HomeView.Action, compact: Bool = false) {
        super.init(action: action, title: title)
        layer?.cornerRadius = 17
        layer?.borderWidth = 1
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image.contentTintColor = .white
        var views: [NSView] = [image]
        if !title.isEmpty {
            let t = NSTextField(labelWithString: title)
            t.font = .systemFont(ofSize: 13, weight: .medium)
            t.textColor = .white
            views.append(t)
        }
        let stack = NSStackView(views: views)
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: compact ? 10 : 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: compact ? -10 : -14),
        ])
        updateColor()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }
}

/// Recent movie: thumbnail (or a film symbol) and its name.
private final class RecentCard: HomeButton {
    private let imageView = NSImageView()
    var image: NSImage? {
        didSet {
            imageView.image = image ?? NSImage(systemSymbolName: "film", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 28, weight: .light))
            imageView.imageScaling = image == nil ? .scaleNone : .scaleProportionallyUpOrDown
        }
    }
    init(url: URL, action: HomeView.Action) {
        let name = url.deletingPathExtension().lastPathComponent
        super.init(action: action, title: name)
        toolTip = url.path
        layer?.cornerRadius = 14
        layer?.borderWidth = 1
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 10
        imageView.layer?.masksToBounds = true
        imageView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.4).cgColor
        imageView.contentTintColor = NSColor.white.withAlphaComponent(0.5)
        image = nil
        let t = NSTextField(labelWithString: name)
        t.font = .systemFont(ofSize: 12, weight: .medium)
        t.textColor = .white
        t.lineBreakMode = .byTruncatingMiddle
        for v in [imageView, t] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        // How far you got (the movie continues from there).
        if let p = PlaybackMemory.progress(url) {
            let track = NSView(), fill = NSView()
            track.wantsLayer = true; fill.wantsLayer = true
            track.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.25).cgColor
            track.layer?.cornerRadius = 2
            fill.layer?.backgroundColor = NSColor.systemRed.cgColor
            fill.layer?.cornerRadius = 2
            track.translatesAutoresizingMaskIntoConstraints = false
            fill.translatesAutoresizingMaskIntoConstraints = false
            imageView.addSubview(track)
            track.addSubview(fill)
            NSLayoutConstraint.activate([
                track.leadingAnchor.constraint(equalTo: imageView.leadingAnchor, constant: 6),
                track.trailingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: -6),
                track.bottomAnchor.constraint(equalTo: imageView.bottomAnchor, constant: -6),
                track.heightAnchor.constraint(equalToConstant: 4),
                fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
                fill.topAnchor.constraint(equalTo: track.topAnchor), fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
                fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: CGFloat(max(0.03, min(p, 1)))),
            ])
            toolTip = "\(url.path)\nContinue from \(Int(p * 100))%"
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 172), heightAnchor.constraint(equalToConstant: 134),
            imageView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            imageView.heightAnchor.constraint(equalToConstant: 88),
            t.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 8),
            t.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            t.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])
        updateColor()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }
}

/// Status chip: colored dot and text.
private final class Chip: NSView {
    init(_ text: String, _ color: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.backgroundColor = color.withAlphaComponent(0.14).cgColor
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.layer?.backgroundColor = color.cgColor
        let t = NSTextField(labelWithString: text)
        t.font = .systemFont(ofSize: 12, weight: .medium)
        t.textColor = NSColor.white.withAlphaComponent(0.85)
        let s = NSStackView(views: [dot, t])
        s.spacing = 7
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8), dot.heightAnchor.constraint(equalToConstant: 8),
            heightAnchor.constraint(equalToConstant: 24),
            s.centerYAnchor.constraint(equalTo: centerYAnchor),
            s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }
}

private final class CenteringView: NSView { override var isFlipped: Bool { true } }

private extension NSLayoutConstraint {
    func with(priority p: NSLayoutConstraint.Priority) -> NSLayoutConstraint { priority = p; return self }
}
