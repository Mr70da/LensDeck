import AppKit

/// First-run checklist. Each step checks itself live (every second) and has a button that helps fix it.
final class SetupGuideController: NSWindowController {
    struct Check {
        let title: String
        let detail: String
        let ok: () -> Bool
        let optional: Bool
        let actionTitle: String?
        let action: (() -> Void)?
    }

    private var rows: [(check: Check, icon: NSImageView, button: NSButton?)] = []
    private var timer: Timer?
    private var targets: [ClosureTarget] = []
    var onDone: (() -> Void)?

    init(glassesOnUSB: @escaping () -> Bool, glassesScreen: @escaping () -> NSScreen?) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 520), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "Set Up LensDeck"
        w.isReleasedWhenClosed = false
        super.init(window: w)

        let checks = [
            Check(title: "Plug the glasses into the Mac", detail: "Use the glasses' USB-C cable straight into the Mac (or a hub that passes video). This also gives head tracking and the automatic 2D/3D switch.",
                  ok: glassesOnUSB, optional: false, actionTitle: nil, action: nil),
            Check(title: "Use the glasses as an extended display", detail: "System Settings › Displays: the glasses should be their own display, not a mirror of the Mac's screen.",
                  ok: { glassesScreen().map { CGDisplayMirrorsDisplay($0.displayID) == kCGNullDirectDisplay } ?? false },
                  optional: false, actionTitle: "Open Displays",
                  action: { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!) }),
            Check(title: "Allow Screen Recording (for Virtual Desktop)", detail: "Turn on LensDeck in Privacy & Security › Screen & System Audio Recording, then reopen the app. Only needed for the Virtual Desktop.",
                  ok: { CGPreflightScreenCaptureAccess() }, optional: true, actionTitle: "Open Privacy Settings",
                  action: {
                      CGRequestScreenCaptureAccess()
                      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                  }),
            Check(title: "Install yt-dlp (for YouTube)", detail: "In Terminal: \(Tools.installCommand)   — needs Homebrew (brew.sh).",
                  ok: { Tools.ytDlp != nil }, optional: true, actionTitle: "Copy Command", action: { Self.copyInstall() }),
            Check(title: "Install ffmpeg (for MKV, AVI, WebM…)", detail: "Same command installs both. MP4 and MOV movies play without it.",
                  ok: { Tools.ffmpeg != nil }, optional: true, actionTitle: "Copy Command", action: { Self.copyInstall() }),
        ]

        let title = NSTextField(labelWithString: "Welcome to LensDeck")
        title.font = .systemFont(ofSize: 24, weight: .bold)
        let intro = NSTextField(wrappingLabelWithString: "3D movies, 180°/360° video, VR websites and floating work screens on your RayNeo glasses. A few checks and you're ready — they update by themselves.")
        intro.textColor = .secondaryLabelColor
        intro.preferredMaxLayoutWidth = 560

        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 16
        for c in checks {
            let icon = NSImageView()
            icon.symbolConfiguration = .init(pointSize: 22, weight: .regular)
            icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
            let t = NSTextField(labelWithString: c.title + (c.optional ? "  (optional)" : ""))
            t.font = .systemFont(ofSize: 14, weight: .semibold)
            let d = NSTextField(wrappingLabelWithString: c.detail)
            d.textColor = .secondaryLabelColor
            d.font = .systemFont(ofSize: 12)
            d.preferredMaxLayoutWidth = 380
            let text = NSStackView(views: [t, d])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 3
            var button: NSButton?
            if let at = c.actionTitle, let a = c.action {
                let tgt = ClosureTarget { _ in a() }
                targets.append(tgt)
                let b = NSButton(title: at, target: tgt, action: #selector(ClosureTarget.fire(_:)))
                b.controlSize = .small
                button = b
            }
            let row = NSStackView(views: [icon, text] + (button.map { [NSView(), $0] } ?? []))
            row.alignment = .top
            row.spacing = 12
            row.widthAnchor.constraint(equalToConstant: 536).isActive = true
            list.addArrangedSubview(row)
            rows.append((c, icon, button))
        }

        let doneTarget = ClosureTarget { [weak self] _ in self?.finish() }
        targets.append(doneTarget)
        let done = NSButton(title: "Start Using LensDeck", target: doneTarget, action: #selector(ClosureTarget.fire(_:)))
        done.keyEquivalent = "\r"
        done.bezelStyle = .rounded
        let foot = NSTextField(wrappingLabelWithString: "You can open this again from Help › Setup Guide.")
        foot.textColor = .tertiaryLabelColor
        let bottom = NSStackView(views: [foot, NSView(), done])
        bottom.widthAnchor.constraint(equalToConstant: 536).isActive = true

        let root = NSStackView(views: [title, intro, list, bottom])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 18
        root.edgeInsets = NSEdgeInsets(top: 24, left: 28, bottom: 22, right: 28)
        w.contentView = root
        w.setContentSize(root.fittingSize)
        w.center()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    private static func copyInstall() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Tools.installCommand, forType: .string)
    }

    private func refresh() {
        for r in rows {
            let ok = r.check.ok()
            r.icon.image = NSImage(systemSymbolName: ok ? "checkmark.circle.fill" : r.check.optional ? "circle.dashed" : "exclamationmark.circle.fill",
                                   accessibilityDescription: ok ? "done" : "to do")
            r.icon.contentTintColor = ok ? .systemGreen : r.check.optional ? .secondaryLabelColor : .systemOrange
            r.button?.isHidden = ok
        }
    }

    func show() {
        refresh()
        timer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if let w = window {
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                self?.timer?.invalidate()
            }
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finish() {
        Settings.setupDone = true
        timer?.invalidate()
        close()
        onDone?()
    }
}
