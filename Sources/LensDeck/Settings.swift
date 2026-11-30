import AppKit

/// App info shown in About and the Help menu.
enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }
    /// Set this to the project's GitHub page to get "LensDeck on GitHub" and "Report a Problem" in the Help menu.
    static let repoURL: URL? = URL(string: "https://github.com/Mr70da/LensDeck")
}

/// Every setting, stored in UserDefaults. Changing one posts `Settings.changed`; the running app applies it.
enum Settings {
    static let changed = Notification.Name("SBSSettingsChanged")
    private static var d: UserDefaults { .standard }

    static func notify() { NotificationCenter.default.post(name: changed, object: nil) }

    static var volume: Float {
        get { d.object(forKey: "volume") as? Float ?? 1 }
        set { d.set(min(max(newValue, 0), 2), forKey: "volume") }
    }
    /// Switch the glasses to 3D by themselves when a 3D or 360° movie starts.
    static var autoGlasses3D: Bool {
        get { d.object(forKey: "autoGlasses3D") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoGlasses3D") }
    }
    static var depthSteps: Int {
        get { Int((d.double(forKey: "depthShift") / 3).rounded()) }
        set { d.set(Double(min(max(newValue, -20), 20) * 3), forKey: "depthShift") }
    }
    static var swapEyes: Bool {
        get { d.bool(forKey: "swapEyes") }
        set { d.set(newValue, forKey: "swapEyes") }
    }
    static var vrFieldOfView: Double {
        get { d.object(forKey: "vrFieldOfView") as? Double ?? 50 }
        set { d.set(min(max(newValue, 30), 100), forKey: "vrFieldOfView") }
    }
    static var ipd: Double {
        get { let v = d.double(forKey: "webxrIPD"); return v == 0 ? 64 : v }
        set { d.set(min(max(newValue.rounded(), 50), 80), forKey: "webxrIPD") }
    }
    static var setupDone: Bool {
        get { d.bool(forKey: "setupDone") }
        set { d.set(newValue, forKey: "setupDone") }
    }

    // Virtual desktop (read live by WorkspaceView / Workspace)
    static var screens: Int {
        get { let n = d.integer(forKey: "workspaceScreens"); return n == 0 ? 2 : n }
        set { d.set(min(max(newValue, 1), 3), forKey: "workspaceScreens") }
    }
    static var follow: Int {
        get { d.integer(forKey: "workspaceFollow") }
        set { d.set(newValue, forKey: "workspaceFollow") }
    }
    static var headSpeed: Float {
        get { let v = d.float(forKey: "workspaceHeadSpeed"); return v == 0 ? 1 : v }
        set { d.set(min(max(newValue, 0.3), 3), forKey: "workspaceHeadSpeed") }
    }
    static var steadiness: Int {
        get { d.object(forKey: "workspaceSteady") as? Int ?? 1 }
        set { d.set(newValue, forKey: "workspaceSteady") }
    }
    static var stopAtEdges: Bool {
        get { d.object(forKey: "workspaceStopAtEdges") as? Bool ?? true }
        set { d.set(newValue, forKey: "workspaceStopAtEdges") }
    }
    static var mouseFollows: Bool {
        get { d.object(forKey: "workspaceMouseFollows") as? Bool ?? true }
        set { d.set(newValue, forKey: "workspaceMouseFollows") }
    }
    static var distance: Float {
        get { let v = d.float(forKey: "workspaceDistance"); return v == 0 ? 5 : v }
        set { d.set(min(max(newValue, 1.5), 10), forKey: "workspaceDistance") }
    }
    static var screenSize: Double {
        get { let v = d.double(forKey: "workspaceScale"); return v == 0 ? 1 : v }
        set { d.set(min(max(newValue, 0.4), 2.5), forKey: "workspaceScale") }
    }

    // Movies
    static var subtitlesOn: Bool {
        get { d.object(forKey: "subtitlesOn") as? Bool ?? true }
        set { d.set(newValue, forKey: "subtitlesOn") }
    }
    static var subtitleSize: Double {
        get { let v = d.double(forKey: "subtitleSize"); return v == 0 ? 1 : v }
        set { d.set(min(max(newValue, 0.5), 2), forKey: "subtitleSize") }
    }
    /// Continue movies where you stopped.
    static var resume: Bool {
        get { d.object(forKey: "resume") as? Bool ?? true }
        set { d.set(newValue, forKey: "resume") }
    }
    /// At the end of a movie, play the next one in its folder (episodes).
    static var autoPlayNext: Bool {
        get { d.object(forKey: "autoPlayNext") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoPlayNext") }
    }
    /// Movies (and YouTube's cinema screen) in a dark cinema room instead of floating in black.
    static var theater: Bool {
        get { d.bool(forKey: "theater") }
        set { d.set(newValue, forKey: "theater") }
    }

    // Head gestures
    static var nodToPause: Bool {
        get { d.object(forKey: "nodToPause") as? Bool ?? true }
        set { d.set(newValue, forKey: "nodToPause") }
    }
    static var turnToSwitch: Bool {
        get { d.object(forKey: "turnToSwitch") as? Bool ?? true }
        set { d.set(newValue, forKey: "turnToSwitch") }
    }

    // Phone controller
    /// Keep the phone controller server running (started once you've used it), so the phone reconnects by itself.
    static var phoneController: Bool {
        get { d.bool(forKey: "phoneController") }
        set { d.set(newValue, forKey: "phoneController") }
    }
    /// Air-mouse speed (pixels per radian of phone turn).
    static var phonePointerSpeed: Double {
        get { let v = d.double(forKey: "phonePointerSpeed"); return v == 0 ? 1600 : v }
        set { d.set(min(max(newValue, 500), 4000), forKey: "phonePointerSpeed") }
    }

    // Virtual desktop shape
    static var curved: Bool {
        get { d.object(forKey: "workspaceCurved") as? Bool ?? true }
        set { d.set(newValue, forKey: "workspaceCurved") }
    }

    // Other glasses (experimental head tracking)
    /// KeepAwake.Mode: 0 off, 1 while the glasses or the phone are connected, 2 always while LensDeck is open.
    static var keepAwake: Int {
        get { d.object(forKey: "keepAwake") as? Int ?? 1 }
        set { d.set(newValue, forKey: "keepAwake") }
    }
    /// Phone touchpad speed (pointer pixels per finger pixel, before acceleration).
    static var touchpadSpeed: Double {
        get { d.object(forKey: "touchpadSpeed") as? Double ?? 1.6 }
        set { d.set(newValue, forKey: "touchpadSpeed") }
    }
    /// Size of the glasses' 2D screen in plain Extend use (0.5…1; 1 = the glasses' normal full picture).
    static var glassesScreenSize: Double {
        get { d.object(forKey: "glassesScreenSize") == nil ? 1 : d.double(forKey: "glassesScreenSize") }
        set { d.set(min(max((newValue * 100).rounded() / 100, 0.5), 1), forKey: "glassesScreenSize") }
    }
    /// Where the smaller screen sits in the black space around it (-1…1; 0 = centered; y + = lower).
    static var glassesScreenOffsetX: Double {
        get { d.double(forKey: "glassesScreenOffsetX") }
        set { d.set(min(max(newValue, -1), 1), forKey: "glassesScreenOffsetX") }
    }
    static var glassesScreenOffsetY: Double {
        get { d.double(forKey: "glassesScreenOffsetY") }
        set { d.set(min(max(newValue, -1), 1), forKey: "glassesScreenOffsetY") }
    }
    /// Check GitHub for a new LensDeck once a day and offer to install it.
    static var autoUpdate: Bool {
        get { d.object(forKey: "autoUpdate") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoUpdate") }
    }
    static var otherGlasses: Bool {
        get { d.object(forKey: "otherGlasses") as? Bool ?? true }
        set { d.set(newValue, forKey: "otherGlasses") }
    }
    /// If turning your head moves the picture the wrong way on non-RayNeo glasses.
    static var invertYaw: Bool {
        get { d.bool(forKey: "invertYaw") }
        set { d.set(newValue, forKey: "invertYaw") }
    }
    static var invertPitch: Bool {
        get { d.bool(forKey: "invertPitch") }
        set { d.set(newValue, forKey: "invertPitch") }
    }

    /// Back to defaults (keeps favorites, recent movies and the learned gyro calibration).
    static func reset() {
        for k in ["volume", "autoGlasses3D", "depthShift", "swapEyes", "vrFieldOfView", "webxrIPD",
                  "workspaceScreens", "workspaceFollow", "workspaceHeadSpeed", "workspaceSteady", "workspaceStopAtEdges",
                  "workspaceMouseFollows", "workspaceDistance", "workspaceScale", "workspaceResolutions",
                  "subtitlesOn", "subtitleSize", "resume", "autoPlayNext", "theater", "nodToPause", "turnToSwitch",
                  "workspaceCurved", "otherGlasses", "invertYaw", "invertPitch",
                  "glassesScreenSize", "glassesScreenOffsetX", "glassesScreenOffsetY"] {
            d.removeObject(forKey: k)
        }
        notify()
    }
}

// MARK: - Settings window (⌘,)

/// Native preferences window with a tab per area. Every control writes its setting immediately.
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()
    var onShowSetup: (() -> Void)?
    private var forms: [Form] = []   // keep the controls' targets alive

    private init() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        let w = NSWindow(contentViewController: tabs)
        w.title = "Settings"
        w.styleMask = [.titled, .closable]
        w.toolbarStyle = .preference
        super.init(window: w)
        func tab(_ title: String, _ symbol: String, _ build: (Form) -> Void) {
            let form = Form()
            forms.append(form)
            build(form)
            let vc = NSViewController()
            vc.view = form.finish()
            vc.title = title
            vc.preferredContentSize = vc.view.fittingSize   // each tab sizes the window to fit
            let item = NSTabViewItem(viewController: vc)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        tab("General", "gearshape") { f in
            f.slider("Volume", 0...200, { Double(Settings.volume * 100) }, { Settings.volume = Float($0 / 100) },
                     format: { "\(Int($0))%" + ($0 > 100 ? " boost" : "") })
            f.check("Switch the glasses to 3D by themselves", "When a 3D, 180° or 360° movie starts, and back to 2D on the home screen and when you quit.",
                    { Settings.autoGlasses3D }, { Settings.autoGlasses3D = $0 })
            f.segments("Keep the Mac awake", KeepAwake.Mode.allCases.map(\.title), { Settings.keepAwake }, { Settings.keepAwake = $0 })
            f.info("Closed lid", { KeepAwake.closedLidStatus })
            f.check("Closed lid on battery", "On battery macOS sleeps when the lid closes. This turns that off (asks for your password); "
                    + "LensDeck then puts the Mac to sleep itself when the lid is closed and the glasses are unplugged or the battery is low. "
                    + "Keep LensDeck open while it's on.",
                    { KeepAwake.batteryLidMode }, { on in
                        if let error = KeepAwake.setBatteryLidMode(on) {
                            let a = NSAlert(); a.messageText = "Couldn't change it"; a.informativeText = error; a.runModal()
                        }
                        NotificationCenter.default.post(name: Form.refresh, object: nil)
                    })
            f.check("Open LensDeck at login", "So the phone controller is ready after the Mac restarts.",
                    { KeepAwake.opensAtLogin }, { KeepAwake.opensAtLogin = $0 })
            f.note("No sleep, screen saver or lock while it's on, so the glasses stay lit and the phone can always reach the Mac. "
                   + "Plugged in with the glasses connected, you can close the lid and use the phone as mouse and keyboard.")
            f.check("Check for updates automatically", "Once a day LensDeck looks for a new version on GitHub and offers to install it.",
                    { Settings.autoUpdate }, { Settings.autoUpdate = $0 })
            f.info("Version", { AppInfo.version })
            f.buttons([("Check for Updates Now", { Updater.shared.check(userInitiated: true) })])
            f.buttons([("Setup Guide…", { [weak self] in self?.onShowSetup?() }),
                       ("Reset All Settings…", { SettingsWindowController.confirmReset() })])
        }
        tab("Movies", "film") { f in
            f.slider("3D depth", -20...20, { Double(Settings.depthSteps) }, { Settings.depthSteps = Int($0.rounded()) },
                     format: { $0 == 0 ? "normal" : $0 < 0 ? "closer \(Int($0))" : "farther +\(Int($0))" }, step: 1)
            f.check("Swap eyes", "For movies whose depth looks inside-out (right eye first).", { Settings.swapEyes }, { Settings.swapEyes = $0 })
            f.check("Continue where I stopped", "Movies start again from where you left them.", { Settings.resume }, { Settings.resume = $0 })
            f.check("Play the next episode", "At the end of a movie, play the next one in the same folder.",
                    { Settings.autoPlayNext }, { Settings.autoPlayNext = $0 })
            f.check("Theater mode", "Show movies on a big screen inside a dark cinema room (C while playing).",
                    { Settings.theater }, { Settings.theater = $0 })
            f.check("Show subtitles", "From .srt files next to the movie or inside it. T changes the track, Z / X fix their timing.",
                    { Settings.subtitlesOn }, { Settings.subtitlesOn = $0 })
            f.slider("Subtitle size", 50...200, { Settings.subtitleSize * 100 }, { Settings.subtitleSize = $0 / 100 },
                     format: { "\(Int($0))%" }, step: 10)
            f.note("While a movie plays: M format · [ ] depth · S swap eyes · T subtitles · L playlist · N / P next / previous.")
        }
        tab("VR & WebXR", "visionpro") { f in
            f.slider("360° field of view", 30...100, { Settings.vrFieldOfView }, { Settings.vrFieldOfView = $0 },
                     format: { "\(Int($0))°" }, step: 1)
            f.slider("Eye distance (IPD)", 50...80, { Settings.ipd }, { Settings.ipd = $0 }, format: { "\(Int($0)) mm" }, step: 1)
            f.note("Eye distance is used by VR websites. Measure yours with a ruler in a mirror, or use 64 mm.")
        }
        tab("Virtual Desktop", "display.2") { f in
            f.segments("Screens", ["1", "2", "3"], { Settings.screens - 1 }, { Settings.screens = $0 + 1 })
            f.segments("Head tracking", HeadFollow.allCases.map(\.title), { Settings.follow }, { Settings.follow = $0 })
            f.slider("Head speed", 0.3...3, { Double(Settings.headSpeed) }, { Settings.headSpeed = Float($0) },
                     format: { String(format: "%.1f×", $0) + ($0 > 0.95 && $0 < 1.05 ? " (screens stay put)" : "") }, step: 0.1)
            f.segments("Steadiness", WorkspaceView.Steadiness.allCases.map(\.title), { Settings.steadiness }, { Settings.steadiness = $0 })
            f.slider("Distance", 1.5...10, { Double(Settings.distance) }, { Settings.distance = Float($0) },
                     format: { String(format: "%.1f m", $0) }, step: 0.1)
            f.slider("Screen size", 40...250, { Settings.screenSize * 100 }, { Settings.screenSize = $0 / 100 },
                     format: { "\(Int($0))%" }, step: 5)
            f.check("Stop at screen edges", "Turning past the outer screens stops at their edge instead of showing black.",
                    { Settings.stopAtEdges }, { Settings.stopAtEdges = $0 })
            f.check("Mouse follows your eyes", "Look at another screen and the pointer jumps there.",
                    { Settings.mouseFollows }, { Settings.mouseFollows = $0 })
            f.check("Curved screens", "Screens bend around you like a curved monitor, so the edges stay sharp.",
                    { Settings.curved }, { Settings.curved = $0 })
        }
        tab("Glasses", "eyeglasses") { f in
            f.slider("2D screen size", 50...100, { Settings.glassesScreenSize * 100 }, { Settings.glassesScreenSize = $0 / 100 },
                     format: { $0 >= 99.5 ? "100% (normal)" : "\(Int($0))%" }, step: 5)
            f.note("Using the glasses as an extended display, with nothing playing in LensDeck: a smaller screen "
                   + "with black around it. ⌃⌥, / ⌃⌥. smaller / bigger · ⌃⌥ arrows move it · ⌃⌥0 centers it.")
            f.check("Nod to pause", "A quick nod (down and up) pauses or plays a movie.", { Settings.nodToPause }, { Settings.nodToPause = $0 })
            f.check("Double head-turn to switch screens", "In the Virtual Desktop, turn your head quickly twice to one side to bring the next screen in front of you.",
                    { Settings.turnToSwitch }, { Settings.turnToSwitch = $0 })
            f.check("XREAL, VITURE and Rokid (experimental)", "Head tracking for other glasses. XREAL Air also switches to 3D by itself.",
                    { Settings.otherGlasses }, { Settings.otherGlasses = $0 })
            f.check("Reverse left / right", "If turning your head moves the picture the wrong way.", { Settings.invertYaw }, { Settings.invertYaw = $0 })
            f.check("Reverse up / down", "If looking up moves the picture the wrong way.", { Settings.invertPitch }, { Settings.invertPitch = $0 })
            f.slider("Phone touchpad speed", 0.5...4, { Settings.touchpadSpeed }, { Settings.touchpadSpeed = $0 },
                     format: { $0 < 1.2 ? "slow" : $0 < 2.4 ? "normal" : "fast" }, step: 0.1)
            f.slider("Phone pointer speed", 500...4000, { Settings.phonePointerSpeed }, { Settings.phonePointerSpeed = $0 },
                     format: { $0 < 1200 ? "slow" : $0 < 2200 ? "normal" : "fast" }, step: 100)
            f.info("Head tracking", { GlassesRegistry.connectedName.map { "✅  \($0)" } ?? "No supported glasses on USB" })
        }
        tab("Tools", "wrench.and.screwdriver") { f in
            f.status("yt-dlp", { Tools.ytDlp }, need: "for YouTube videos")
            f.status("ffmpeg", { Tools.ffmpeg }, need: "for MKV, AVI, WebM and other formats")
            f.copyable("Install both with Homebrew:", Tools.installCommand)
            f.buttons([("Get Homebrew", { NSWorkspace.shared.open(URL(string: "https://brew.sh")!) })])
        }
        w.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func show() {
        window?.contentViewController?.view.subviews.forEach { $0.needsDisplay = true }
        NotificationCenter.default.post(name: Form.refresh, object: nil)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func confirmReset() {
        let a = NSAlert()
        a.messageText = "Reset all settings?"
        a.informativeText = "Volume, depth, VR and Virtual Desktop settings go back to their defaults. Favorites and recent movies are kept."
        a.addButton(withTitle: "Reset")
        a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn {
            Settings.reset()
            NotificationCenter.default.post(name: Form.refresh, object: nil)
        }
    }
}

/// A two-column form (label · control) that keeps its controls in sync with the settings.
final class Form {
    static let refresh = Notification.Name("SBSSettingsFormRefresh")
    private let grid = NSGridView()
    private var refreshers: [() -> Void] = []
    private var observer: Any?
    private var actions: [ClosureTarget] = []

    init() {
        grid.columnSpacing = 14
        grid.rowSpacing = 14
        observer = NotificationCenter.default.addObserver(forName: Form.refresh, object: nil, queue: .main) { [weak self] _ in
            self?.refreshers.forEach { $0() }
        }
    }

    func finish() -> NSView {
        if grid.numberOfColumns > 0 {
            grid.column(at: 0).xPlacement = .trailing
            grid.rowAlignment = .firstBaseline
        }
        let v = NSView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: v.topAnchor, constant: 24),
            grid.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 28),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -28),
            grid.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -24),
            v.widthAnchor.constraint(greaterThanOrEqualToConstant: 560),
        ])
        return v
    }

    private func target(_ f: @escaping (Any?) -> Void) -> ClosureTarget {
        let t = ClosureTarget(f)
        actions.append(t)
        return t
    }

    private func changed() { Settings.notify() }

    private func label(_ t: String) -> NSTextField {
        let l = NSTextField(labelWithString: t + ":")
        l.alignment = .right
        return l
    }

    func slider(_ title: String, _ range: ClosedRange<Double>, _ get: @escaping () -> Double, _ set: @escaping (Double) -> Void,
                format: @escaping (Double) -> String, step: Double = 1) {
        let s = NSSlider(value: get(), minValue: range.lowerBound, maxValue: range.upperBound, target: nil, action: nil)
        s.widthAnchor.constraint(equalToConstant: 260).isActive = true
        let value = NSTextField(labelWithString: format(get()))
        value.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        value.textColor = .secondaryLabelColor
        let t = target { [weak self] _ in
            let v = (s.doubleValue / step).rounded() * step
            set(v)
            value.stringValue = format(v)
            self?.changed()
        }
        s.target = t; s.action = #selector(ClosureTarget.fire(_:))
        s.isContinuous = true
        refreshers.append { s.doubleValue = get(); value.stringValue = format(get()) }
        let row = NSStackView(views: [s, value])
        row.spacing = 10
        grid.addRow(with: [label(title), row])
    }

    func check(_ title: String, _ help: String, _ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = get() ? .on : .off
        let t = target { [weak self] _ in set(b.state == .on); self?.changed() }
        b.target = t; b.action = #selector(ClosureTarget.fire(_:))
        refreshers.append { b.state = get() ? .on : .off }
        let h = NSTextField(wrappingLabelWithString: help)
        h.textColor = .secondaryLabelColor
        h.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        h.preferredMaxLayoutWidth = 380
        let col = NSStackView(views: [b, h])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 2
        grid.addRow(with: [NSGridCell.emptyContentView, col])
    }

    func segments(_ title: String, _ labels: [String], _ get: @escaping () -> Int, _ set: @escaping (Int) -> Void) {
        let c = NSSegmentedControl(labels: labels, trackingMode: .selectOne, target: nil, action: nil)
        c.selectedSegment = get()
        let t = target { [weak self] _ in set(c.selectedSegment); self?.changed() }
        c.target = t; c.action = #selector(ClosureTarget.fire(_:))
        refreshers.append { c.selectedSegment = get() }
        grid.addRow(with: [label(title), c])
    }

    func buttons(_ items: [(String, () -> Void)]) {
        let views: [NSView] = items.map { title, f in
            let b = NSButton(title: title, target: nil, action: nil)
            let t = target { _ in f() }
            b.target = t; b.action = #selector(ClosureTarget.fire(_:))
            return b
        }
        let row = NSStackView(views: views)
        row.spacing = 10
        grid.addRow(with: [NSGridCell.emptyContentView, row])
    }

    func note(_ text: String) {
        let l = NSTextField(wrappingLabelWithString: text)
        l.textColor = .secondaryLabelColor
        l.preferredMaxLayoutWidth = 400
        grid.addRow(with: [NSGridCell.emptyContentView, l])
    }

    func info(_ name: String, _ text: @escaping () -> String) {
        let l = NSTextField(labelWithString: text())
        refreshers.append { l.stringValue = text() }
        grid.addRow(with: [label(name), l])
    }

    func status(_ name: String, _ path: @escaping () -> String?, need: String) {
        let l = NSTextField(labelWithString: "")
        let update = {
            if let p = path() {
                l.stringValue = "✅  Found: \(p)"
                l.textColor = .labelColor
            } else {
                l.stringValue = "⚠️  Not installed — needed \(need)"
                l.textColor = .systemOrange
            }
        }
        update()
        refreshers.append(update)
        grid.addRow(with: [label(name), l])
    }

    func copyable(_ title: String, _ text: String) {
        let field = NSTextField(labelWithString: text)
        field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        field.isSelectable = true
        let copy = NSButton(title: "Copy", target: nil, action: nil)
        let t = target { _ in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copy.title = "Copied"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copy.title = "Copy" }
        }
        copy.target = t; copy.action = #selector(ClosureTarget.fire(_:))
        let row = NSStackView(views: [field, copy])
        row.spacing = 10
        let intro = NSTextField(labelWithString: title)
        intro.textColor = .secondaryLabelColor
        let col = NSStackView(views: [intro, row])
        col.orientation = .vertical
        col.alignment = .leading
        grid.addRow(with: [NSGridCell.emptyContentView, col])
    }
}

/// Target/action with a closure (AppKit controls want an object and a selector).
final class ClosureTarget: NSObject {
    private let f: (Any?) -> Void
    init(_ f: @escaping (Any?) -> Void) { self.f = f }
    @objc func fire(_ sender: Any?) { f(sender) }
}
