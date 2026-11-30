import AppKit
import Carbon.HIToolbox

/// Virtual desktop on the glasses: 1–3 extra screens that macOS treats as real monitors, floating in
/// front of you. Work on them with the Mac's keyboard and trackpad as usual; the controls (a small bar
/// at the top of screen 1, and ⌃⌥ shortcuts that work in any app) recenter, move the screens closer
/// or farther, pin a screen to your view and choose which head movements turn the view.
final class Workspace {
    let view: WorkspaceView
    private(set) var displays: [VirtualDisplay] = []
    private var captures: [DisplayCapture] = []
    private var controls: WorkspaceControls?
    private var hotKeys = HotKeys()
    private var gazeTimer: Timer?
    private var gazeTarget: Int?
    private var gazeSince = Date()
    private var screenObserver: Any?
    /// Glasses' display, kept out of the way in the arrangement.
    var glassesDisplay: () -> CGDirectDisplayID? = { nil }
    var onExit: (() -> Void)?
    var onError: ((String) -> Void)?

    /// Number of screens (1…3), remembered.
    private(set) var screenCount: Int = {
        let n = UserDefaults.standard.integer(forKey: "workspaceScreens")
        return n == 0 ? 2 : min(max(n, 1), 3)
    }()

    /// Mouse jumps to the screen you look at (when it's on another virtual screen).
    var mouseFollowsGaze: Bool = UserDefaults.standard.object(forKey: "workspaceMouseFollows") as? Bool ?? true {
        didSet { UserDefaults.standard.set(mouseFollowsGaze, forKey: "workspaceMouseFollows"); controls?.refresh() }
    }

    init(headTracker: HeadTracker) {
        view = WorkspaceView(frame: .zero)
        view.headTracker = headTracker
    }

    // MARK: Start / stop

    func start() {
        for _ in 0..<screenCount { addDisplay(arrange: false) }
        guard !displays.isEmpty else {
            onError?("macOS didn't create the virtual screens.")
            return
        }
        // New screens show up after a moment; then lay them out, start the pictures and the controls.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            self.arrange()
            self.showControls()
            self.moveMouse(to: 0)
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.screensChanged() }
        registerHotKeys()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.gazeTick() }
        RunLoop.main.add(t, forMode: .common)
        gazeTimer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.view.recenter() }
    }

    func stop() {
        gazeTimer?.invalidate()
        gazeTimer = nil
        hotKeys.unregisterAll()
        if let o = screenObserver { NotificationCenter.default.removeObserver(o) }
        screenObserver = nil
        controls?.close()
        controls = nil
        captures.forEach { $0.stop() }
        captures = []
        view.removeAll()
        displays = []   // releasing them removes the screens; their windows move back to the Mac's screen
    }

    /// Another computer's screen (a Windows PC sharing from its browser) as one more floating screen,
    /// after the Mac's; nil removes it.
    private var extra: PanelSource?
    func setExtraScreen(_ source: PanelSource?) {
        if let old = extra, old !== source { view.remove(old) }
        if let source, extra !== source { view.add(source, extra: true) }
        extra = source
        if source != nil { view.flash("Windows PC screen added", duration: 2) }
    }

    private func addDisplay(arrange: Bool = true) {
        let index = displays.count
        let res = savedResolution(index)
        // Only as big as its size: a screen with room to spare starts huge, and on Macs that drive one external
        // display that makes macOS drop the glasses.
        guard index < 3, let d = VirtualDisplay(index: index, maxPixels: VirtualDisplay.maxPixels(width: res.w, height: res.h)) else { return }
        displays.append(d)
        let c = DisplayCapture(displayID: d.displayID)
        c.onError = { [weak self] in self?.onError?($0) }
        captures.append(c)
        view.add(c)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            d.setResolution(width: res.w, height: res.h) {
                c.start(size: d.pixelSize)
                if arrange { self.arrange() }
            }
        }
    }

    // MARK: Screen shape (resolution), remembered per screen

    private func savedResolution(_ i: Int) -> (w: Int, h: Int) {
        let all = UserDefaults.standard.stringArray(forKey: "workspaceResolutions") ?? []
        guard all.indices.contains(i) else { return (1920, 1080) }
        let p = all[i].split(separator: "x").compactMap { Int($0) }
        return p.count == 2 ? (p[0], p[1]) : (1920, 1080)
    }

    /// Gives screen `index` (nil = all screens) a new size in points, e.g. 2560×1080 for ultrawide.
    func setResolution(_ index: Int?, width: Int, height: Int) {
        var all = UserDefaults.standard.stringArray(forKey: "workspaceResolutions") ?? []
        let targets = index.map { [$0] } ?? Array(displays.indices)
        for i in targets where displays.indices.contains(i) {
            while all.count <= i { all.append("1920x1080") }
            all[i] = "\(width)x\(height)"
            resize(i, width: width, height: height)
        }
        UserDefaults.standard.set(all, forKey: "workspaceResolutions")
        let which = index.map { "Screen \($0 + 1)" } ?? "All screens"
        view.flash("\(which): \(width)×\(height)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.arrange() }
    }

    /// Screen `i` to a new size; a screen without room for it is made again, bigger (same place, same spot in
    /// the arrangement; macOS moves its windows to the new one).
    private func resize(_ i: Int, width: Int, height: Int) {
        guard displays.indices.contains(i) else { return }
        let d = displays[i], c = captures[i]
        if d.fits(width: width, height: height) {
            d.setResolution(width: width, height: height) { c.resize(d.pixelSize) }
            return
        }
        c.stop()
        view.remove(c)
        displays.remove(at: i)   // the old screen goes away first (the new one has the same name)
        captures.remove(at: i)
        guard let nd = VirtualDisplay(index: i, maxPixels: VirtualDisplay.maxPixels(width: width, height: height)) else { return }
        let nc = DisplayCapture(displayID: nd.displayID)
        nc.onError = { [weak self] in self?.onError?($0) }
        displays.insert(nd, at: i)
        captures.insert(nc, at: i)
        view.add(nc, at: i)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            nd.setResolution(width: width, height: height) {
                nc.start(size: nd.pixelSize)
                self?.arrange()
            }
        }
    }

    func resolution(of i: Int) -> CGSize { displays.indices.contains(i) ? displays[i].size : .zero }

    // MARK: Size, head speed, steadiness

    func bigger() { view.panelScale *= 1.1; view.flash("Screen size \(Int((view.panelScale * 100).rounded()))%"); controls?.refresh() }
    func smaller() { view.panelScale /= 1.1; view.flash("Screen size \(Int((view.panelScale * 100).rounded()))%"); controls?.refresh() }
    func setPanelScale(_ v: CGFloat) { view.panelScale = v }

    func faster() { setHeadSpeed(view.headSpeed + 0.1) }
    func slower() { setHeadSpeed(view.headSpeed - 0.1) }
    func setHeadSpeed(_ v: Float, flash: Bool = true) {
        view.headSpeed = v
        if flash { view.flash(String(format: "Head speed %.1f×%@", view.headSpeed, view.headSpeed == 1 ? " (screens stay put)" : "")) }
        controls?.refresh()
    }

    func setSteadiness(_ s: WorkspaceView.Steadiness) {
        view.steadiness = s
        view.flash(s.title)
        controls?.refresh()
    }
    func setStopAtEdges(_ on: Bool) {
        view.stopAtEdges = on
        view.flash(on ? "Stops at the outer screens' edges" : "Turn freely (past the screens)")
        controls?.refresh()
    }

    /// Settings window changed something: take it over live.
    func reloadSettings() {
        view.reloadSettings()
        mouseFollowsGaze = Settings.mouseFollows
        if Settings.screens != screenCount { setScreenCount(Settings.screens) }
        controls?.refresh()
    }

    func cycleSteadiness() {
        let all = WorkspaceView.Steadiness.allCases
        setSteadiness(all[(view.steadiness.rawValue + 1) % all.count])
    }

    func setScreenCount(_ n: Int) {
        let n = min(max(n, 1), 3)
        screenCount = n
        UserDefaults.standard.set(n, forKey: "workspaceScreens")
        while displays.count < n { addDisplay() }
        while displays.count > n {
            let c = captures.removeLast()
            c.stop()
            view.remove(c)
            displays.removeLast()
        }
        controls?.refresh()
        view.flash("\(n) screen\(n == 1 ? "" : "s")")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.arrange() }
    }

    private func arrange() {
        DisplayArrangement.apply(virtual: displays, glasses: glassesDisplay())
        controls?.place(on: displays.first?.screen)
    }

    private func screensChanged() {
        // A screen got another size in System Settings: capture at the new size.
        for (d, c) in zip(displays, captures) { c.resize(d.pixelSize) }
        controls?.place(on: displays.first?.screen)
    }

    // MARK: Actions

    func recenter() { view.recenter(); view.flash("Recentered") }

    func closer() { view.distance /= 1.12; view.flash(String(format: "Distance %.1f m", view.distance)) }
    func farther() { view.distance *= 1.12; view.flash(String(format: "Distance %.1f m", view.distance)) }

    func togglePin() { view.flash(view.togglePinGazed(), duration: 2); controls?.refresh() }

    /// Double head-turn (or ⌃⌥← / ⌃⌥→): the next screen on that side comes in front of you.
    func switchScreen(toRight: Bool) {
        view.flash(view.switchScreen(toRight: toRight))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.mouseToGaze() }
    }

    func toggleCurved() {
        Settings.curved.toggle()
        view.curved = Settings.curved
        view.flash(Settings.curved ? "Curved screens" : "Flat screens")
        controls?.refresh()
    }

    // MARK: Layouts

    /// Puts a saved layout in place: screens, their shapes, distance, size and head tracking.
    func apply(_ l: WorkspaceLayout) {
        UserDefaults.standard.set(l.resolutions, forKey: "workspaceResolutions")
        if l.screens != screenCount { setScreenCount(l.screens) }
        for (i, r) in l.resolutions.enumerated() where i < displays.count {
            let p = r.split(separator: "x").compactMap { Int($0) }
            if p.count == 2, resolution(of: i) != CGSize(width: p[0], height: p[1]) {
                resize(i, width: p[0], height: p[1])
            }
        }
        view.distance = l.distance
        view.panelScale = CGFloat(l.size)
        view.follow = HeadFollow(rawValue: l.follow) ?? .both
        view.headSpeed = l.headSpeed
        view.steadiness = WorkspaceView.Steadiness(rawValue: l.steadiness) ?? .medium
        view.stopAtEdges = l.stopAtEdges
        Settings.curved = l.curved
        view.curved = l.curved
        UserDefaults.standard.set(l.name, forKey: "workspaceLayout")
        view.recenter()
        view.flash("Layout: \(l.name)", duration: 2)
        controls?.refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.arrange() }
    }

    /// The setup as it is now, under a name.
    func currentLayout(named name: String) -> WorkspaceLayout {
        WorkspaceLayout(name: name, screens: screenCount,
                        resolutions: displays.indices.map { let r = resolution(of: $0); return "\(Int(r.width))x\(Int(r.height))" },
                        distance: view.distance, size: Double(view.panelScale), follow: view.follow.rawValue,
                        headSpeed: view.headSpeed, steadiness: view.steadiness.rawValue, curved: view.curved,
                        stopAtEdges: view.stopAtEdges)
    }

    func setFollow(_ f: HeadFollow) {
        view.follow = f
        if f != .both { view.recenter() }
        view.flash(f.title)
        controls?.refresh()
    }

    func cycleFollow() {
        let all = HeadFollow.allCases
        setFollow(all[(all.firstIndex(of: view.follow)! + 1) % all.count])
    }

    func toggleMouseFollows() {
        mouseFollowsGaze.toggle()
        view.flash(mouseFollowsGaze ? "Mouse follows your eyes" : "Mouse stays put")
    }

    /// Mouse to the screen you're looking at (⌃⌥M).
    func mouseToGaze() { if let g = view.gazedIndex { moveMouse(to: g) } }

    // MARK: Mouse follows gaze

    private func gazeTick() {
        guard mouseFollowsGaze, displays.count > 1, let g = view.gazedIndex else { return }
        if g != gazeTarget { gazeTarget = g; gazeSince = Date(); return }
        // Look at a screen for a moment (and not while dragging) before the pointer jumps there.
        guard Date().timeIntervalSince(gazeSince) > 0.35, NSEvent.pressedMouseButtons == 0,
              let on = displayUnderMouse(), on != g, displays.indices.contains(on) else { return }
        moveMouse(to: g, from: on)
    }

    private func displayUnderMouse() -> Int? {
        guard let p = CGEvent(source: nil)?.location else { return nil }
        return displays.firstIndex { CGDisplayBounds($0.displayID).contains(p) }
    }

    /// Same relative spot on the other screen (so a pointer near the top stays near the top).
    private func moveMouse(to index: Int, from: Int? = nil) {
        guard displays.indices.contains(index) else { return }
        let to = CGDisplayBounds(displays[index].displayID)
        var fx: CGFloat = 0.5, fy: CGFloat = 0.5
        if let from, displays.indices.contains(from), let p = CGEvent(source: nil)?.location {
            let b = CGDisplayBounds(displays[from].displayID)
            fx = (p.x - b.minX) / b.width
            fy = (p.y - b.minY) / b.height
        }
        CGWarpMouseCursorPosition(CGPoint(x: to.minX + to.width * fx, y: to.minY + to.height * fy))
        CGAssociateMouseAndMouseCursorPosition(1)   // no pause in mouse movement after the jump
    }

    // MARK: Controls

    private func showControls() {
        let c = WorkspaceControls(workspace: self)
        controls = c
        c.place(on: displays.first?.screen)
    }

    /// ⌃⌥ shortcuts, working whichever app is in front.
    private func registerHotKeys() {
        let mods = UInt32(controlKey | optionKey)
        hotKeys.register(kVK_ANSI_R, mods) { [weak self] in self?.recenter() }
        hotKeys.register(kVK_ANSI_Equal, mods) { [weak self] in self?.closer() }
        hotKeys.register(kVK_ANSI_Minus, mods) { [weak self] in self?.farther() }
        hotKeys.register(kVK_UpArrow, mods) { [weak self] in self?.closer() }
        hotKeys.register(kVK_DownArrow, mods) { [weak self] in self?.farther() }
        hotKeys.register(kVK_ANSI_P, mods) { [weak self] in self?.togglePin() }
        hotKeys.register(kVK_ANSI_T, mods) { [weak self] in self?.cycleFollow() }
        hotKeys.register(kVK_ANSI_M, mods) { [weak self] in self?.mouseToGaze() }
        hotKeys.register(kVK_ANSI_G, mods) { [weak self] in self?.toggleMouseFollows() }
        hotKeys.register(kVK_ANSI_Q, mods) { [weak self] in self?.onExit?() }
        hotKeys.register(kVK_ANSI_RightBracket, mods) { [weak self] in self?.faster() }
        hotKeys.register(kVK_ANSI_LeftBracket, mods) { [weak self] in self?.slower() }
        hotKeys.register(kVK_ANSI_Period, mods) { [weak self] in self?.bigger() }
        hotKeys.register(kVK_ANSI_Comma, mods) { [weak self] in self?.smaller() }
        hotKeys.register(kVK_ANSI_S, mods) { [weak self] in self?.cycleSteadiness() }
        hotKeys.register(kVK_ANSI_C, mods) { [weak self] in self?.toggleCurved() }
        hotKeys.register(kVK_LeftArrow, mods) { [weak self] in self?.switchScreen(toRight: false) }
        hotKeys.register(kVK_RightArrow, mods) { [weak self] in self?.switchScreen(toRight: true) }
    }

    static let shortcutsText = """
    ⌃⌥R  recenter (straight ahead = where you look)
    ⌃⌥=  / ⌃⌥↑  closer        ⌃⌥−  / ⌃⌥↓  farther
    ⌃⌥P  pin / unpin the screen you look at
    ⌃⌥T  head tracking: look around → left/right only → up/down only → fixed
    ⌃⌥]  / ⌃⌥[  head speed faster / slower (switch screens with smaller head turns)
    ⌃⌥.  / ⌃⌥,  screens bigger / smaller        ⌃⌥S  steadiness
    ⌃⌥M  mouse to the screen you look at     ⌃⌥G  mouse follows your eyes on/off
    ⌃⌥←  / ⌃⌥→  (or a quick double head-turn) bring the next screen in front
    ⌃⌥C  curved / flat screens
    ⌃⌥Q  leave the virtual desktop
    """
}

// MARK: - Layouts

/// A named Virtual Desktop setup ("Coding", "Movie night", or your own).
struct WorkspaceLayout: Codable, Equatable {
    var name: String
    var screens: Int
    var resolutions: [String]          // "2560x1440" per screen
    var distance: Float
    var size: Double
    var follow: Int
    var headSpeed: Float
    var steadiness: Int
    var curved: Bool
    var stopAtEdges: Bool

    static let builtIn: [WorkspaceLayout] = [
        WorkspaceLayout(name: "Coding", screens: 3, resolutions: ["2560x1440", "1920x1080", "1920x1080"], distance: 4.5,
                        size: 1.0, follow: HeadFollow.horizontal.rawValue, headSpeed: 1.0, steadiness: 1, curved: true, stopAtEdges: true),
        WorkspaceLayout(name: "Movie night", screens: 1, resolutions: ["1920x1080"], distance: 7,
                        size: 1.8, follow: HeadFollow.both.rawValue, headSpeed: 1.0, steadiness: 2, curved: true, stopAtEdges: false),
        WorkspaceLayout(name: "Ultrawide focus", screens: 1, resolutions: ["3440x1440"], distance: 4.5,
                        size: 1.15, follow: HeadFollow.horizontal.rawValue, headSpeed: 1.0, steadiness: 1, curved: true, stopAtEdges: true),
        WorkspaceLayout(name: "Laptop + 2", screens: 2, resolutions: ["1920x1080", "1920x1080"], distance: 5,
                        size: 1.0, follow: HeadFollow.horizontal.rawValue, headSpeed: 1.3, steadiness: 1, curved: false, stopAtEdges: true),
    ]

    private static let key = "workspaceLayouts"
    static var saved: [WorkspaceLayout] {
        get { (UserDefaults.standard.data(forKey: key)).flatMap { try? JSONDecoder().decode([WorkspaceLayout].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }
    static func save(_ l: WorkspaceLayout) {
        var all = saved.filter { $0.name != l.name }
        all.append(l)
        saved = all
    }
    static func delete(_ name: String) { saved = saved.filter { $0.name != name } }
}

// MARK: - Global hot keys (Carbon: no Accessibility permission needed)

final class HotKeys {
    private var refs: [EventHotKeyRef] = []
    private var ids: [UInt32] = []
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var handlerInstalled = false

    func register(_ keyCode: Int, _ modifiers: UInt32, _ action: @escaping () -> Void) {
        Self.installHandler()
        let id = Self.nextID
        Self.nextID += 1
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x53425350), id: id)   // "SBSP"
        guard RegisterEventHotKey(UInt32(keyCode), modifiers, hkID, GetEventDispatcherTarget(), 0, &ref) == noErr,
              let ref else { return }
        refs.append(ref)
        ids.append(id)
        Self.actions[id] = action
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        ids.forEach { Self.actions[$0] = nil }   // only this set's keys: another set may be registered too
        ids = []
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeys.actions[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

// MARK: - Control bar (top of screen 1)

/// A small floating bar at the top of the first virtual screen, so every option is a click away
/// while you work. It never steals the keyboard from the app you're typing in.
final class WorkspaceControls: NSPanel {
    private weak var workspace: Workspace?
    private let follow = NSSegmentedControl()
    private let pin = IconButton("pin", "Pin / unpin the screen you look at (⌃⌥P)", target: nil, action: nil)
    private let mouse = IconButton("cursorarrow.rays", "Mouse follows your eyes (⌃⌥G)", target: nil, action: nil)
    private let count = NSTextField(labelWithString: "")
    private let curvedButton = IconButton("pano", "Curved / flat screens (⌃⌥C)", target: nil, action: nil)
    private let layouts = NSPopUpButton(frame: .zero, pullsDown: true)
    // Settings rows (gear button)
    private let settings = NSStackView()
    private let speedSlider = NSSlider(value: 1, minValue: 0.3, maxValue: 3, target: nil, action: nil)
    private let speedLabel = NSTextField(labelWithString: "")
    private let steady = NSSegmentedControl()
    private let edges = NSButton(checkboxWithTitle: "Stop at screen edges", target: nil, action: nil)
    private let sizeSlider = NSSlider(value: 1, minValue: 0.4, maxValue: 2.5, target: nil, action: nil)
    private let sizeLabel = NSTextField(labelWithString: "")
    private let target = NSSegmentedControl()
    private let presets = NSPopUpButton()
    private let widthField = NSTextField()
    private let heightField = NSTextField()
    private var root: NSStackView!

    init(workspace: Workspace) {
        self.workspace = workspace
        super.init(contentRect: NSRect(x: 0, y: 0, width: 760, height: 50),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Workspace Controls"
        level = .floating
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        appearance = NSAppearance(named: .darkAqua)

        let bg = NSVisualEffectView()
        bg.material = .hudWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 14
        bg.layer?.masksToBounds = true
        contentView = bg

        func button(_ symbol: String, _ tip: String, _ action: Selector) -> IconButton {
            IconButton(symbol, tip, target: self, action: action)
        }
        let title = NSTextField(labelWithString: "Virtual Desktop")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = NSColor.white.withAlphaComponent(0.7)

        follow.segmentCount = HeadFollow.allCases.count
        for f in HeadFollow.allCases {
            follow.setImage(NSImage(systemSymbolName: f.symbol, accessibilityDescription: f.title), forSegment: f.rawValue)
            follow.setToolTip("\(f.title) (⌃⌥T)", forSegment: f.rawValue)
            follow.setWidth(40, forSegment: f.rawValue)
        }
        follow.trackingMode = .selectOne
        follow.target = self
        follow.action = #selector(followChanged)

        pin.target = self; pin.action = #selector(pinTapped)
        curvedButton.target = self; curvedButton.action = #selector(curvedTapped)
        layouts.bezelStyle = .recessed
        layouts.controlSize = .small
        layouts.toolTip = "Saved layouts: screens, shapes, distance and head tracking in one click"
        rebuildLayoutsMenu()
        mouse.target = self; mouse.action = #selector(mouseTapped)
        count.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        count.textColor = .white

        let help = button("questionmark.circle", "Shortcuts", #selector(helpTapped))
        let gear = button("slider.horizontal.3", "Size, head speed and steadiness", #selector(gearTapped))
        let exit = button("xmark.circle.fill", "Leave the virtual desktop (⌃⌥Q)", #selector(exitTapped))
        exit.accent = .systemRed

        let stack = NSStackView(views: [
            title,
            button("scope", "Recenter (⌃⌥R)", #selector(recenterTapped)),
            button("minus.magnifyingglass", "Farther (⌃⌥−)", #selector(fartherTapped)),
            button("plus.magnifyingglass", "Closer (⌃⌥=)", #selector(closerTapped)),
            pin, curvedButton, follow, mouse,
            button("minus.rectangle", "One screen less", #selector(lessTapped)), count,
            button("plus.rectangle", "One more screen", #selector(moreTapped)),
            layouts, gear, help, exit,
        ])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 10)
        buildSettings()
        root = NSStackView(views: [stack, settings])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 0
        root.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            root.topAnchor.constraint(equalTo: bg.topAnchor),
            root.bottomAnchor.constraint(equalTo: bg.bottomAnchor),
        ])
        setContentSize(root.fittingSize)
        refresh()
    }

    private func label(_ t: String) -> NSTextField {
        let l = NSTextField(labelWithString: t)
        l.font = .systemFont(ofSize: 12, weight: .semibold)
        l.textColor = NSColor.white.withAlphaComponent(0.6)
        return l
    }

    private func buildSettings() {
        speedSlider.target = self; speedSlider.action = #selector(speedChanged)
        speedSlider.widthAnchor.constraint(equalToConstant: 150).isActive = true
        speedSlider.toolTip = "1× = screens stay put in the room. Higher = smaller head turns switch screens (⌃⌥[ ⌃⌥])"
        speedLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        speedLabel.textColor = .white
        steady.segmentCount = 3
        for s in WorkspaceView.Steadiness.allCases {
            steady.setLabel(s.title, forSegment: s.rawValue)
        }
        steady.trackingMode = .selectOne
        steady.target = self; steady.action = #selector(steadyChanged)
        steady.toolTip = "How much tiny head movements are filtered out (⌃⌥S)"
        edges.target = self; edges.action = #selector(edgesChanged)
        edges.toolTip = "Turning past the left or right screen stops at its edge, so you never see empty black"
        edges.contentTintColor = .white
        let row1 = NSStackView(views: [label("Head speed"), label("slow"), speedSlider, label("fast"), speedLabel,
                                       NSView(), edges, label("Steadiness"), steady])
        row1.spacing = 8

        sizeSlider.target = self; sizeSlider.action = #selector(sizeChanged)
        sizeSlider.widthAnchor.constraint(equalToConstant: 130).isActive = true
        sizeSlider.toolTip = "How big the screens look (⌃⌥, ⌃⌥.)"
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        sizeLabel.textColor = .white
        target.segmentCount = 4
        for (i, t) in ["1", "2", "3", "All"].enumerated() { target.setLabel(t, forSegment: i) }
        target.trackingMode = .selectOne
        target.selectedSegment = 3
        target.target = self; target.action = #selector(targetChanged)
        target.toolTip = "Which screen the shape applies to"
        presets.addItem(withTitle: "Shape…")
        for p in VirtualDisplay.presets { presets.addItem(withTitle: p.name) }
        presets.target = self; presets.action = #selector(presetChosen)
        for f in [widthField, heightField] {
            f.placeholderString = f === widthField ? "width" : "height"
            f.alignment = .center
            f.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            f.widthAnchor.constraint(equalToConstant: 56).isActive = true
            f.target = self; f.action = #selector(applyCustom)
        }
        let apply = NSButton(title: "Apply", target: self, action: #selector(applyCustom))
        apply.bezelStyle = .rounded
        apply.controlSize = .small
        let row2 = NSStackView(views: [label("Size"), sizeSlider, sizeLabel, NSView(), label("Shape of screen"), target,
                                       presets, widthField, label("×"), heightField, apply])
        row2.spacing = 8

        settings.setViews([row1, row2], in: .top)
        settings.orientation = .vertical
        settings.alignment = .leading
        settings.spacing = 8
        settings.edgeInsets = NSEdgeInsets(top: 2, left: 14, bottom: 12, right: 14)
        for r in [row1, row2] { r.widthAnchor.constraint(equalTo: settings.widthAnchor, constant: -28).isActive = true }
        settings.isHidden = !UserDefaults.standard.bool(forKey: "workspaceSettingsOpen")
    }

    @objc private func gearTapped() {
        settings.isHidden.toggle()
        UserDefaults.standard.set(!settings.isHidden, forKey: "workspaceSettingsOpen")
        let top = frame.maxY, mid = frame.midX
        setContentSize(root.fittingSize)
        setFrameOrigin(NSPoint(x: mid - frame.width / 2, y: top - frame.height))
        refresh()
    }

    @objc private func speedChanged() { workspace?.setHeadSpeed(Float(speedSlider.doubleValue), flash: false); speedLabel.stringValue = String(format: "%.1f×", speedSlider.doubleValue) }
    @objc private func edgesChanged() { workspace?.setStopAtEdges(edges.state == .on) }
    @objc private func steadyChanged() { workspace?.setSteadiness(WorkspaceView.Steadiness(rawValue: steady.selectedSegment) ?? .medium) }
    @objc private func sizeChanged() { workspace?.setPanelScale(CGFloat(sizeSlider.doubleValue)); refreshSize() }
    @objc private func targetChanged() { refreshShape() }

    private var targetIndex: Int? { target.selectedSegment == 3 ? nil : target.selectedSegment }

    @objc private func presetChosen() {
        let i = presets.indexOfSelectedItem - 1
        presets.selectItem(at: 0)
        guard VirtualDisplay.presets.indices.contains(i) else { return }
        let p = VirtualDisplay.presets[i]
        workspace?.setResolution(targetIndex, width: p.w, height: p.h)
        widthField.integerValue = p.w
        heightField.integerValue = p.h
    }

    @objc private func applyCustom() {
        let w = widthField.integerValue, h = heightField.integerValue
        guard w >= 640, h >= 480 else { workspace?.view.flash("Width at least 640, height at least 480"); return }
        workspace?.setResolution(targetIndex, width: min(w, 3840), height: min(h, 2160))
    }

    private func refreshSize() {
        guard let w = workspace else { return }
        sizeLabel.stringValue = "\(Int((w.view.panelScale * 100).rounded()))%"
    }

    private func refreshShape() {
        guard let w = workspace else { return }
        let s = w.resolution(of: targetIndex ?? 0)
        if s.width > 0 { widthField.integerValue = Int(s.width); heightField.integerValue = Int(s.height) }
        for i in 0..<3 { target.setEnabled(i < w.screenCount, forSegment: i) }
        if let t = targetIndex, t >= w.screenCount { target.selectedSegment = 3 }
    }

    // Borderless panels can't take the keyboard by default; the width/height fields need it.
    override var canBecomeKey: Bool { true }

    func refresh() {
        guard let w = workspace else { return }
        speedSlider.doubleValue = Double(w.view.headSpeed)
        speedLabel.stringValue = String(format: "%.1f×", w.view.headSpeed)
        steady.selectedSegment = w.view.steadiness.rawValue
        edges.state = w.view.stopAtEdges ? .on : .off
        sizeSlider.doubleValue = Double(w.view.panelScale)
        refreshSize()
        refreshShape()
        follow.selectedSegment = w.view.follow.rawValue
        pin.accent = w.view.anyPinned ? .systemOrange : nil
        curvedButton.accent = w.view.curved ? .systemBlue : nil
        mouse.accent = w.mouseFollowsGaze ? .systemBlue : nil
        count.stringValue = "\(w.screenCount)"
    }

    /// Top middle of the screen, just under the menu bar.
    func place(on screen: NSScreen?) {
        guard let screen else { return }
        let v = screen.visibleFrame
        setFrameOrigin(NSPoint(x: v.midX - frame.width / 2, y: v.maxY - frame.height - 8))
        orderFrontRegardless()
    }

    private func rebuildLayoutsMenu() {
        let m = NSMenu()
        m.addItem(withTitle: "Layouts", action: nil, keyEquivalent: "")       // pull-down title
        let current = UserDefaults.standard.string(forKey: "workspaceLayout")
        func add(_ l: WorkspaceLayout) {
            let i = NSMenuItem(title: l.name, action: #selector(layoutChosen(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = try? JSONEncoder().encode(l)
            i.state = l.name == current ? .on : .off
            m.addItem(i)
        }
        WorkspaceLayout.builtIn.forEach(add)
        let saved = WorkspaceLayout.saved
        if !saved.isEmpty { m.addItem(.separator()); saved.forEach(add) }
        m.addItem(.separator())
        let save = NSMenuItem(title: "Save Current Layout…", action: #selector(saveLayout), keyEquivalent: "")
        save.target = self
        m.addItem(save)
        if !saved.isEmpty {
            let del = NSMenuItem(title: "Delete Saved Layout", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for l in saved {
                let i = NSMenuItem(title: l.name, action: #selector(deleteLayout(_:)), keyEquivalent: "")
                i.target = self
                i.representedObject = l.name
                sub.addItem(i)
            }
            del.submenu = sub
            m.addItem(del)
        }
        layouts.menu = m
    }

    @objc private func layoutChosen(_ item: NSMenuItem) {
        guard let data = item.representedObject as? Data, let l = try? JSONDecoder().decode(WorkspaceLayout.self, from: data) else { return }
        workspace?.apply(l)
        rebuildLayoutsMenu()
    }

    @objc private func saveLayout() {
        guard let w = workspace else { return }
        let a = NSAlert()
        a.messageText = "Save this layout"
        a.informativeText = "Saves the number of screens, their shapes, distance, size and head tracking."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Name, e.g. Writing"
        a.accessoryView = field
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        WorkspaceLayout.save(w.currentLayout(named: name))
        UserDefaults.standard.set(name, forKey: "workspaceLayout")
        w.view.flash("Saved layout “\(name)”")
        rebuildLayoutsMenu()
    }

    @objc private func deleteLayout(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String else { return }
        WorkspaceLayout.delete(name)
        workspace?.view.flash("Deleted layout “\(name)”")
        rebuildLayoutsMenu()
    }

    @objc private func curvedTapped() { workspace?.toggleCurved() }

    @objc private func recenterTapped() { workspace?.recenter() }
    @objc private func closerTapped() { workspace?.closer() }
    @objc private func fartherTapped() { workspace?.farther() }
    @objc private func pinTapped() { workspace?.togglePin() }
    @objc private func mouseTapped() { workspace?.toggleMouseFollows() }
    @objc private func followChanged() { workspace?.setFollow(HeadFollow(rawValue: follow.selectedSegment) ?? .both) }
    @objc private func lessTapped() { guard let w = workspace else { return }; w.setScreenCount(w.screenCount - 1) }
    @objc private func moreTapped() { guard let w = workspace else { return }; w.setScreenCount(w.screenCount + 1) }
    @objc private func exitTapped() { workspace?.onExit?() }

    @objc private func helpTapped() { workspace?.view.flash(Workspace.shortcutsText, duration: 8) }
}
