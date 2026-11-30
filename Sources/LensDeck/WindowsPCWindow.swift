import AppKit
import ApplicationServices

/// "Windows PC": two ways to have a Windows computer next to your Mac's screens in the Virtual Desktop.
/// 1. See it (nothing to install): the PC's browser shares its screen to LensDeck; it shows as one more screen.
/// 2. Control it (Remote Desktop): Microsoft's Windows App on the Mac, its window put on a Virtual Desktop screen.
final class WindowsPCWindow: NSWindowController {
    var onStartVirtualDesktop: (() -> Void)?
    /// The Virtual Desktop's screens (to put the Windows App on one); empty when it isn't running.
    var virtualScreens: () -> [NSScreen] = { [] }

    private let address = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let preview = NSView()
    private let startButton = NSButton(title: "Start Virtual Desktop", target: nil, action: nil)
    private let appButton = NSButton(title: "", target: nil, action: nil)
    private let moveButton = NSButton(title: "Put Windows App on a Virtual Desktop Screen", target: nil, action: nil)
    private var timer: Timer?
    private weak var stream: PCStream?
    private var lastCount = 0, lastTime = Date()

    static let windowsAppID = "com.microsoft.rdc.macos"
    static let windowsAppStore = URL(string: "macappstore://apps.apple.com/app/id1295203466")!

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 640), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Windows PC"
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        super.init(window: w)

        func heading(_ t: String) -> NSTextField {
            let l = NSTextField(labelWithString: t)
            l.font = .systemFont(ofSize: 17, weight: .bold)
            return l
        }
        func body(_ t: String, size: CGFloat = 13, dim: Bool = false) -> NSTextField {
            let l = NSTextField(wrappingLabelWithString: t)
            l.font = .systemFont(ofSize: size)
            if dim { l.textColor = .secondaryLabelColor }
            l.preferredMaxLayoutWidth = 560
            return l
        }

        let title = NSTextField(labelWithString: "Your Windows PC next to your Mac")
        title.font = .systemFont(ofSize: 22, weight: .bold)
        let sub = body("In the Virtual Desktop on the glasses, your Windows 11 screen floats beside your Mac's screens.", dim: true)

        // 1. See it
        let steps1 = body("""
        1.  The PC on the same Wi-Fi or network as this Mac.
        2.  On the PC, open this address in Microsoft Edge or Google Chrome:
        """)
        address.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        address.isSelectable = true
        let copy = NSButton(title: "Copy", target: self, action: #selector(copyAddress))
        copy.bezelStyle = .rounded
        let addrRow = NSStackView(views: [address, copy])
        addrRow.spacing = 10
        let steps1b = body("""
        3.  The browser warns the connection isn't private (the certificate is LensDeck's own): Advanced → Continue. Only once.
        4.  Click Share screen and pick a screen. It shows the picture only — use the PC's own keyboard and mouse.
        """)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        dot.widthAnchor.constraint(equalToConstant: 10).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 10).isActive = true
        status.font = .systemFont(ofSize: 14, weight: .semibold)
        let st = NSStackView(views: [dot, status])
        st.spacing = 8
        preview.wantsLayer = true
        preview.layer?.backgroundColor = NSColor(white: 0.08, alpha: 1).cgColor
        preview.layer?.cornerRadius = 8
        preview.layer?.masksToBounds = true
        preview.layer?.contentsGravity = .resizeAspect
        preview.widthAnchor.constraint(equalToConstant: 288).isActive = true
        preview.heightAnchor.constraint(equalToConstant: 162).isActive = true
        startButton.target = self
        startButton.action = #selector(startVD)
        startButton.bezelStyle = .rounded
        let right1 = NSStackView(views: [st, startButton])
        right1.orientation = .vertical
        right1.alignment = .leading
        right1.spacing = 12
        let row1 = NSStackView(views: [preview, right1])
        row1.alignment = .top
        row1.spacing = 18

        // 2. Control it
        let steps2 = body("""
        Needs Windows 11 Pro (Home can't be controlled this way).
        1.  On the PC: Settings › System › Remote Desktop → On. Note the PC's name shown there.
        2.  On this Mac: Microsoft's free Windows App → Add PC → the PC's name, then sign in with your Windows account.
        3.  Start the Virtual Desktop, then put the Windows App window on one of its screens and make it full screen.
        """)
        appButton.target = self
        appButton.action = #selector(openWindowsApp)
        appButton.bezelStyle = .rounded
        moveButton.target = self
        moveButton.action = #selector(moveWindowsApp)
        moveButton.bezelStyle = .rounded
        let row2 = NSStackView(views: [appButton, moveButton])
        row2.spacing = 10

        func separator() -> NSBox { let b = NSBox(); b.boxType = .separator; return b }
        let all = NSStackView(views: [title, sub, separator(),
                                      heading("See its screen — nothing to install"), steps1, addrRow, steps1b, row1, separator(),
                                      heading("Control it from this Mac — Remote Desktop"), steps2, row2])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 12
        all.setCustomSpacing(18, after: sub)
        all.edgeInsets = NSEdgeInsets(top: 24, left: 28, bottom: 24, right: 28)
        all.translatesAutoresizingMaskIntoConstraints = false
        let v = NSView()
        v.addSubview(all)
        NSLayoutConstraint.activate([
            all.topAnchor.constraint(equalTo: v.topAnchor), all.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            all.leadingAnchor.constraint(equalTo: v.leadingAnchor), all.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            v.widthAnchor.constraint(equalToConstant: 640),
        ])
        for s in [all.arrangedSubviews.compactMap { $0 as? NSBox }].joined() {
            s.widthAnchor.constraint(equalTo: all.widthAnchor, constant: -56).isActive = true
        }
        w.contentView = v
        w.setContentSize(v.fittingSize)
        w.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        refreshButtons()
        timer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func update(url: String?, pc: String?, stream: PCStream, workspaceRunning: Bool) {
        self.stream = stream
        address.stringValue = url ?? "No network — connect this Mac to Wi-Fi"
        startButton.isHidden = workspaceRunning
        if pc == nil {
            status.stringValue = "Waiting for your PC…"
            dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            preview.layer?.contents = nil
        }
        refreshButtons()
        tick()
    }

    private func tick() {
        guard let window, window.isVisible else { timer?.invalidate(); timer = nil; return }
        guard let stream else { return }
        let now = Date(), n = stream.decoded
        let fps = Double(n - lastCount) / max(now.timeIntervalSince(lastTime), 0.1)
        lastCount = n; lastTime = now
        if let pb = stream.latestPixelBuffer, let surface = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() {
            preview.layer?.contents = surface
            let s = stream.frameSize
            status.stringValue = "Showing your PC · \(Int(s.width))×\(Int(s.height)) · \(Int(fps.rounded())) fps"
            dot.layer?.backgroundColor = (fps > 0 ? NSColor.systemGreen : NSColor.systemOrange).cgColor
        } else if status.stringValue != "Waiting for your PC…" || n > 0 {
            status.stringValue = "PC connected — waiting for its picture…"
            dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        }
        refreshButtons()
    }

    private func refreshButtons() {
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.windowsAppID) != nil
        appButton.title = installed ? "Open Windows App" : "Get Windows App (free)"
        moveButton.isEnabled = installed && !virtualScreens().isEmpty
        moveButton.toolTip = virtualScreens().isEmpty ? "Start the Virtual Desktop first" : nil
    }

    @objc private func copyAddress() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(address.stringValue, forType: .string)
    }

    @objc private func startVD() { onStartVirtualDesktop?() }

    @objc private func openWindowsApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.windowsAppID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(Self.windowsAppStore)
        }
    }

    /// Moves the Windows App's front window onto the last Virtual Desktop screen and fills it.
    @objc private func moveWindowsApp() {
        guard let screen = virtualScreens().last else { return }
        guard AXIsProcessTrusted() else {
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            return
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.windowsAppID).first else {
            openWindowsApp()
            return
        }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], !windows.isEmpty else {
            alert("Open the connection to your PC in Windows App first.")
            return
        }
        // The session window is the biggest one (not the list of PCs).
        func area(_ w: AXUIElement) -> CGFloat {
            var v: CFTypeRef?, s = CGSize.zero
            if AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &v) == .success, let v { AXValueGetValue(v as! AXValue, .cgSize, &s) }
            return s.width * s.height
        }
        let win = windows.max { area($0) < area($1) }!
        // AppKit's visible frame (bottom-left origin) → the accessibility API's top-left origin.
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let vf = screen.visibleFrame
        var origin = CGPoint(x: vf.minX, y: primary - vf.maxY)
        var size = vf.size
        if let p = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, p) }
        if let s = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, s) }
        app.activate()
    }

    private func alert(_ text: String) {
        let a = NSAlert()
        a.messageText = text
        a.beginSheetModal(for: window!)
    }
}
