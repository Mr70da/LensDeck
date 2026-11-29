import AppKit

/// Every keyboard shortcut in one searchable window (Help › Keyboard Shortcuts, ⌘/).
enum Shortcuts {
    static let groups: [(title: String, items: [(String, String)])] = [
        ("Anywhere in the app", [
            ("⌘O", "Open a movie"), ("⇧⌘H", "Home screen"), ("⌘B", "Web browser / YouTube"),
            ("⇧⌘D", "Virtual Desktop"), ("⌘,", "Settings"), ("⌃⌘F", "Full screen"),
            ("⌘↑ / ⌘↓", "Volume up / down (up to 200%)"), ("⌥⌘↓", "Mute"), ("⌘/", "This window"),
        ]),
        ("Playing a movie", [
            ("Space or click", "Play / pause"), ("← / →", "Back / forward 10 seconds"), ("↓ / ↑", "Back / forward 1 minute"),
            ("M", "Change format: Half SBS, Full SBS, Half TB, Full TB, 2D"), ("S", "Swap eyes"),
            ("[ / ]", "3D depth closer / farther"), ("\\", "Depth back to normal"),
            ("N / P", "Next / previous movie in the folder"), ("L", "Playlist of the folder"),
            ("T", "Subtitles: next track / off"), ("Z / X", "Subtitles earlier / later"),
            ("C", "Theater mode (cinema room) · spatial video: window / theater"), ("⌫", "Start from the beginning (after continuing)"),
            ("Nod", "Play / pause (Settings › Glasses)"),
            ("Drag · scroll", "Move · zoom the picture"), ("0 or double-click", "Picture back to normal"),
            ("3", "Glasses 2D / 3D"), ("F", "Full screen"), ("D", "Move to the next screen"),
            ("O", "Open another movie"), ("B", "Browse YouTube"), ("H", "Help on screen"),
            ("Esc ×3 or Q ×3", "Quit"),
        ]),
        ("180° and 360° video", [
            ("V", "Change layout: 360° 2D, 360° 3D, 180° 3D, YouTube 360°, off"), ("R", "Recenter"),
            ("− / =", "Wider / narrower view"), ("Drag", "Turn the view by hand"),
        ]),
        ("Web browser", [
            ("⌘L", "Address bar"), ("⌘R", "Reload"), ("⌘[ / ⌘]", "Back / forward"), ("⌘D", "Add / remove favorite"),
            ("⌘F · ⌘G", "Find in page · next match"), ("⌘= / ⌘− / ⌘0", "Page zoom"),
            ("⌘Return", "Watch this YouTube video in VR now (streams)"),
            ("⌥⌘Return", "Download it in the best quality (up to 8K) and play it"), ("⌘W", "Close the browser"),
        ]),
        ("YouTube in VR", [
            ("Move the mouse", "Control bar: seek, quality, speed, layout, zoom, recenter, exit"),
            ("Drag · double-click", "Look around · reset the view"), ("Q", "Quality menu"), ("C", "Theater mode (cinema screen)"),
            ("Nod", "Play / pause"),
            ("Space or K · click", "Play / pause"), ("← / → or J / L", "Back / forward 10 seconds"),
            ("↓ / ↑", "Back / forward 1 minute"), ("V", "Layout: 360°, 360° 3D, YouTube 360°, 180°, 180° 3D, cinema screen 2D / 3D"),
            ("N", "Next video"), ("Scroll or = / −", "Zoom"), ("R", "Recenter"), ("Esc", "Back to the page"),
        ]),
        ("Phone controller (⇧⌘P)", [
            ("Point", "Aim the VR hand / YouTube VR pointer / the Mac's pointer"), ("Trigger", "Select · click · play/pause"),
            ("Grip", "Squeeze · right-click · recenter"), ("A · B", "VR buttons · play/pause · subtitles / layout"),
            ("Thumbstick", "VR stick · seek 10 s · volume · scroll"), ("◎", "Recenter"), ("☰", "Leave VR / home"),
        ]),
        ("VR websites (WebXR)", [
            ("Mouse", "Aim the hand controller"), ("Click · right-click", "Trigger · grip"), ("Tab", "Switch hand"),
            ("W A S D · arrows", "Thumbsticks"), ("Space / Shift", "A / B buttons"), ("Scroll or = / −", "Zoom"),
            ("[ / ]", "Eye distance (IPD)"), ("R", "Recenter"), ("Esc", "Leave VR"),
        ]),
        ("Virtual Desktop — work in any app", [
            ("⌃⌥R", "Recenter"), ("⌃⌥= / ⌃⌥−", "Screens closer / farther"), ("⌃⌥. / ⌃⌥,", "Screens bigger / smaller"),
            ("⌃⌥] / ⌃⌥[", "Head speed faster / slower"), ("⌃⌥S", "Steadiness"),
            ("⌃⌥P", "Pin the screen you look at to your view"),
            ("⌃⌥T", "Head tracking: look around → left/right only → up/down only → fixed"),
            ("⌃⌥M", "Mouse to the screen you look at"), ("⌃⌥G", "Mouse follows your eyes on / off"),
            ("⌃⌥← / ⌃⌥→", "Bring the next screen in front"), ("Double head-turn", "Same, by turning your head quickly twice"),
            ("⌃⌥C", "Curved / flat screens"), ("Layouts menu", "Coding, Movie night, Ultrawide… or save your own"),
            ("⌃⌥Q", "Leave the Virtual Desktop"),
        ]),
    ]
}

final class ShortcutsWindowController: NSWindowController, NSSearchFieldDelegate {
    static let shared = ShortcutsWindowController()
    private let search = NSSearchField()
    private let list = NSStackView()

    private init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 620),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Keyboard Shortcuts"
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 480, height: 300)
        super.init(window: w)
        search.placeholderString = "Search shortcuts"
        search.delegate = self
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 4
        list.edgeInsets = NSEdgeInsets(top: 6, left: 20, bottom: 20, right: 20)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        list.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(list)
        scroll.documentView = doc
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: doc.topAnchor), list.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: doc.trailingAnchor), list.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        let root = NSStackView(views: [search, scroll])
        root.orientation = .vertical
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 0, right: 16)
        w.contentView = root
        fill("")
        w.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func controlTextDidChange(_ obj: Notification) { fill(search.stringValue) }

    private func fill(_ query: String) {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let q = query.lowercased()
        for g in Shortcuts.groups {
            let items = q.isEmpty ? g.items : g.items.filter { $0.0.lowercased().contains(q) || $0.1.lowercased().contains(q) || g.title.lowercased().contains(q) }
            guard !items.isEmpty else { continue }
            let h = NSTextField(labelWithString: g.title)
            h.font = .systemFont(ofSize: 15, weight: .bold)
            list.addArrangedSubview(h)
            list.setCustomSpacing(8, after: h)
            for (key, what) in items {
                let k = NSTextField(labelWithString: key)
                k.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
                k.widthAnchor.constraint(equalToConstant: 150).isActive = true
                let w = NSTextField(wrappingLabelWithString: what)
                w.textColor = .secondaryLabelColor
                let row = NSStackView(views: [k, w])
                row.alignment = .firstBaseline
                list.addArrangedSubview(row)
            }
            if let last = list.arrangedSubviews.last { list.setCustomSpacing(18, after: last) }
        }
    }

    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(search)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private final class FlippedView: NSView { override var isFlipped: Bool { true } }
