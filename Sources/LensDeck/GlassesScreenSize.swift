import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// A smaller (or moved) 2D screen on the glasses when you use them as a plain extended display, with nothing
/// playing in LensDeck. The glasses' own picture always fills the whole view, so LensDeck puts a stand-in screen
/// in their place (a virtual display macOS treats as the glasses: same size, same spot in the arrangement, the
/// windows that were there), and shows it on the glasses at the size you choose, with black around it.
/// Size 100% turns it off and the glasses are a normal display again.
/// In Mirror mode (the Mac's screen copied onto the glasses) it works the same way: the mirror is undone while
/// it's on, the stand-in takes the glasses' place and the Mac's own screen mirrors the stand-in instead.
final class GlassesScreenSize {
    /// The glasses' real screen (nil when they aren't connected).
    var glassesScreen: () -> NSScreen? = { nil }
    /// LensDeck is using the glasses for something else (Virtual Desktop, a movie, a VR website).
    var isBlocked: () -> Bool = { false }

    private var display: VirtualDisplay?
    private var capture: DisplayCapture?
    private var window: GlassesOutputWindow?
    private let view = ResizedScreenView()
    private var glassesID: CGDirectDisplayID = 0
    private var monitors: [Any] = []
    private var hotKeys = HotKeys()
    private var armed = false
    private var starting = false

    var isOn: Bool { display != nil }
    /// The stand-in screen's display (so the rest of the app doesn't mistake it for the glasses).
    var displayID: CGDirectDisplayID? { display?.displayID }

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.refit() }
    }

    /// Call whenever something changes (screens, settings, what LensDeck is doing): turns it on or off as needed.
    func sync() {
        // While it's on, the glasses count as connected as long as they're plugged in (screens come and go for a
        // moment while it rearranges them, which mustn't turn it off again).
        let present = isOn || starting ? CGDisplayIsOnline(glassesID) != 0 || starting
                                       : glassesScreen() != nil || Self.mirroredGlasses() != nil
        let free = present && !isBlocked()
        // ⌃⌥ shortcuts while the glasses are connected and LensDeck isn't using them (the Virtual Desktop has its own).
        if free != armed {
            armed = free
            if free { registerHotKeys() } else { hotKeys.unregisterAll() }
        }
        // Safety stop: the glasses went away right after the stand-in screen appeared (the Mac couldn't drive both).
        if isOn, !starting, CGDisplayIsOnline(glassesID) == 0, Date().timeIntervalSince(startedAt) < 8 {
            stop()
            suspendedAt = Settings.glassesScreenSize
            NSLog("LensDeck: glasses dropped right after the 2D size screen started — not trying again until the size changes")
            explainSuspended()
            return
        }
        if let s = suspendedAt, s != Settings.glassesScreenSize { suspendedAt = nil }
        let want = free && Settings.glassesScreenSize < 0.995 && suspendedAt == nil
        if want, !isOn, !starting { start() }
        else if !want, isOn { stop() }
        else if isOn { layoutChanged() }
    }

    // MARK: Size and position

    private func setSize(_ v: Double) {
        Settings.glassesScreenSize = v
        sync()
        flash(Settings.glassesScreenSize >= 0.995 ? "Screen size 100% — normal glasses screen"
                                                  : "Screen size \(Int((Settings.glassesScreenSize * 100).rounded()))%")
        NotificationCenter.default.post(name: Form.refresh, object: nil)
    }
    func smaller() { setSize(Settings.glassesScreenSize - 0.05) }
    func bigger() { setSize(Settings.glassesScreenSize + 0.05) }

    /// Moves the picture within the black space around it (-1…1 each way).
    func move(dx: Double, dy: Double) {
        guard isOn else { flash("Make the screen smaller first (⌃⌥,)"); return }
        Settings.glassesScreenOffsetX += dx
        Settings.glassesScreenOffsetY += dy
        layoutChanged()
    }
    func centerPicture() {
        Settings.glassesScreenOffsetX = 0
        Settings.glassesScreenOffsetY = 0
        layoutChanged()
        flash("Centered")
    }

    private func flash(_ text: String) {
        if isOn { view.flash(text) }
    }

    private func registerHotKeys() {
        let mods = UInt32(controlKey | optionKey)
        hotKeys.register(kVK_ANSI_Comma, mods) { [weak self] in self?.smaller() }
        hotKeys.register(kVK_ANSI_Period, mods) { [weak self] in self?.bigger() }
        hotKeys.register(kVK_LeftArrow, mods) { [weak self] in self?.move(dx: -0.1, dy: 0) }
        hotKeys.register(kVK_RightArrow, mods) { [weak self] in self?.move(dx: 0.1, dy: 0) }
        hotKeys.register(kVK_UpArrow, mods) { [weak self] in self?.move(dx: 0, dy: -0.1) }
        hotKeys.register(kVK_DownArrow, mods) { [weak self] in self?.move(dx: 0, dy: 0.1) }
        hotKeys.register(kVK_ANSI_0, mods) { [weak self] in self?.centerPicture() }
    }

    // MARK: On / off

    /// The glasses when they mirror the Mac's screen (or the Mac's screen mirrors them): an external display in a
    /// mirror set. Returns the glasses and the Mac's built-in screen.
    static func mirroredGlasses() -> (glasses: CGDirectDisplayID, mac: CGDirectDisplayID)? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        let all = Array(ids.prefix(Int(n)))
        guard let mac = all.first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return nil }
        let ext = all.first { $0 != mac && CGDisplayIsBuiltin($0) == 0 && CGDisplayVendorNumber($0) != 0x5342
            && (CGDisplayMirrorsDisplay($0) == mac || CGDisplayMirrorsDisplay(mac) == $0) }
        return ext.map { ($0, mac) }
    }

    /// The built-in screen that mirrored the glasses (it mirrors the stand-in while this is on).
    private var mirrorMac: CGDirectDisplayID?

    private func start() {
        // Mirror mode: undo the mirror first (for as long as LensDeck runs), then go on as with Extend.
        if glassesScreen() == nil || CGDisplayIsInMirrorSet(glassesScreen()!.displayID) != 0, let m = Self.mirroredGlasses() {
            starting = true
            glassesID = m.glasses
            mirrorMac = m.mac
            var cfg: CGDisplayConfigRef?
            guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { starting = false; return }
            CGConfigureDisplayMirrorOfDisplay(cfg, m.mac, kCGNullDirectDisplay)
            CGConfigureDisplayMirrorOfDisplay(cfg, m.glasses, kCGNullDirectDisplay)
            CGCompleteDisplayConfiguration(cfg, .forAppOnly)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self else { return }
                self.starting = false
                guard let g = NSScreen.screens.first(where: { $0.displayID == m.glasses }) else {
                    NSLog("LensDeck: glasses didn't show up after undoing the mirror")
                    CGRestorePermanentDisplayConfiguration()
                    self.mirrorMac = nil
                    return
                }
                self.start(on: g)
            }
            return
        }
        guard let g = glassesScreen() else { return }
        mirrorMac = nil
        start(on: g)
    }

    /// Size at which it stopped itself (it waits until you pick another size).
    private var suspendedAt: Double?
    private var startedAt = Date.distantPast

    private func explainSuspended() {
        let a = NSAlert()
        a.messageText = "The smaller 2D screen doesn't work with this setup"
        a.informativeText = "When LensDeck added the screen it needs, macOS disconnected the glasses — this Mac can drive only so many "
            + "screens at once. LensDeck stopped so your Mac doesn't keep flickering. Try it in Mirror mode (System Settings › Displays) "
            + "or with the lid closed, then pick the size again."
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Use 100%")
        if a.runModal() == .alertSecondButtonReturn {
            Settings.glassesScreenSize = 1
            suspendedAt = nil
            NotificationCenter.default.post(name: Form.refresh, object: nil)
        }
    }

    private func start(on g: NSScreen) {
        startedAt = Date()
        guard DisplayCapture.hasPermission || DisplayCapture.requestPermission() else {
            NSLog("LensDeck: screen size needs Screen Recording permission")
            Settings.glassesScreenSize = 1
            NotificationCenter.default.post(name: Form.refresh, object: nil)
            let a = NSAlert()
            a.messageText = "Allow Screen Recording to resize the glasses' screen"
            a.informativeText = "LensDeck shows the glasses' screen smaller by drawing it itself. Turn on LensDeck in System Settings › "
                + "Privacy & Security › Screen & System Audio Recording, reopen LensDeck, and choose the size again."
            a.runModal()
            return
        }
        // The glasses' own size, sharp (HiDPI) — and no bigger, or this Mac may drop the glasses (see VirtualDisplay).
        guard let d = VirtualDisplay(index: 3, name: "Glasses Screen", maxPixels: CGSize(width: 3840, height: 2160)) else { NSLog("LensDeck: no virtual display"); return }
        starting = true
        glassesID = g.displayID
        display = d
        let c = DisplayCapture(displayID: d.displayID)
        c.onFrame = { [weak self] pb in
            guard let s = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() else { return }
            DispatchQueue.main.async { self?.view.show(s) }
        }
        c.onError = { [weak self] in self?.view.flash($0, duration: 6) }
        capture = c
        let before = CGDisplayBounds(g.displayID)
        let points = g.frame.size.width / max(g.frame.size.height, 1) >= 3
            ? CGSize(width: g.frame.width / 2, height: g.frame.height) : g.frame.size   // in 3D each eye is half
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.display === d else { return }
            d.setResolution(width: Int(points.width), height: Int(points.height)) {
                guard self.display === d else { return }
                DisplayArrangement.standIn(d.displayID, for: self.glassesID, mirroredBy: self.mirrorMac)
                let out = GlassesOutputWindow(content: self.view, screen: g)
                out.orderFrontRegardless()
                self.window = out
                self.refit()
                c.start(size: self.view.pictureSize)
                self.watchPointer()
                self.starting = false
                // Once the screens have settled: bring the glasses' windows (and the pointer) to the stand-in screen.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    guard self.display === d else { return }
                    let to = CGDisplayBounds(d.displayID)
                    let moved = WindowMover.move(from: before, to: to)
                    if moved == nil { self.view.flash("Windows that were on the glasses: allow LensDeck in Accessibility to bring them along", duration: 5) }
                    if let p = CGEvent(source: nil)?.location, CGDisplayBounds(self.glassesID).contains(p) || before.contains(p) {
                        CGWarpMouseCursorPosition(CGPoint(x: to.midX, y: to.midY))
                    }
                    self.view.flash("Screen size \(Int((Settings.glassesScreenSize * 100).rounded()))%  ·  ⌃⌥, ⌃⌥. size  ·  ⌃⌥ arrows move", duration: 3)
                }
            }
        }
    }

    /// Back to the normal glasses screen: your display arrangement, the windows back on the glasses.
    func stop(immediately: Bool = false) {
        guard let d = display else { return }
        display = nil
        starting = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        capture?.stop()
        capture = nil
        window?.orderOut(nil)
        window = nil
        view.clear()
        let glasses = glassesID
        let mac = mirrorMac
        mirrorMac = nil
        if immediately { withExtendedLifetime(d) {}; return }   // quitting: macOS moves the windows itself
        CGRestorePermanentDisplayConfiguration()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if mac == nil, CGDisplayIsActive(glasses) != 0 { WindowMover.move(from: CGDisplayBounds(d.displayID), to: CGDisplayBounds(glasses)) }
            // Let the windows land before the stand-in screen goes away.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                withExtendedLifetime(d) {}
                // Mirror mode: the Mac's screen mirrors the glasses again, as before.
                guard let mac else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    guard CGDisplayIsOnline(glasses) != 0, CGDisplayMirrorsDisplay(mac) != glasses, CGDisplayMirrorsDisplay(glasses) != mac else { return }
                    var cfg: CGDisplayConfigRef?
                    guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { return }
                    CGConfigureDisplayOrigin(cfg, glasses, 0, 0)
                    CGConfigureDisplayMirrorOfDisplay(cfg, mac, glasses)
                    CGCompleteDisplayConfiguration(cfg, .forAppOnly)
                }
            }
        }
    }

    private func layoutChanged() {
        view.scale = CGFloat(Settings.glassesScreenSize)
        view.offset = CGPoint(x: Settings.glassesScreenOffsetX, y: Settings.glassesScreenOffsetY)
        capture?.resize(view.pictureSize)
    }

    /// The glasses moved in the arrangement or switched 2D/3D: keep covering them.
    private func refit() {
        guard let window, let g = NSScreen.screens.first(where: { $0.displayID == glassesID }) else { return }
        window.setFrame(g.frame, display: true)
        view.backingScale = g.backingScaleFactor
        layoutChanged()
    }

    /// The pointer stays off the glasses' real screen (it's hidden behind the picture): it goes to the stand-in.
    private func watchPointer() {
        let handler: (NSEvent) -> Void = { [weak self] _ in self?.keepPointerOff() }
        let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: handler) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { handler($0); return $0 }) { monitors.append(m) }
    }

    private func keepPointerOff() {
        guard let d = display, let p = CGEvent(source: nil)?.location, CGDisplayBounds(glassesID).contains(p) else { return }
        let to = CGDisplayBounds(d.displayID)
        CGWarpMouseCursorPosition(CGPoint(x: min(max(p.x, to.minX), to.maxX - 1), y: min(max(p.y, to.minY), to.maxY - 1)))
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}

// MARK: - The picture on the glasses

/// The stand-in screen's picture at a size and spot, black around it; in 3D, the same picture for each eye.
final class ResizedScreenView: NSView {
    private let pictures = [CALayer(), CALayer()]
    private let label = NSTextField(labelWithString: "")
    private var labelHide: DispatchWorkItem?
    var scale: CGFloat = 0.8 { didSet { needsLayout = true } }
    var offset = CGPoint.zero { didSet { needsLayout = true } }
    var backingScale: CGFloat = 1 { didSet { needsLayout = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        for p in pictures {
            p.contentsGravity = .resize
            p.minificationFilter = .linear
            p.magnificationFilter = .linear
            p.backgroundColor = NSColor(white: 0.06, alpha: 1).cgColor
            layer?.addSublayer(p)
        }
        label.font = .systemFont(ofSize: 20, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.wantsLayer = true
        label.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        label.layer?.cornerRadius = 10
        label.isHidden = true
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    private var isStereo: Bool { bounds.width / max(bounds.height, 1) >= 3 }

    /// Size in pixels of the picture for one eye: the capture is made at exactly this size, so it's sharp.
    var pictureSize: CGSize {
        let area = isStereo ? CGRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height) : bounds
        let r = ScreenFit.pictureRect(in: area.isEmpty ? CGRect(x: 0, y: 0, width: 1920, height: 1080) : area, scale: scale, offset: offset)
        return CGSize(width: r.width * backingScale, height: r.height * backingScale)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let n = isStereo ? 2 : 1, w = bounds.width / CGFloat(n)
        for (i, p) in pictures.enumerated() {
            p.isHidden = i >= n
            p.frame = ScreenFit.pictureRect(in: CGRect(x: CGFloat(i) * w, y: 0, width: w, height: bounds.height), scale: scale, offset: offset)
        }
        CATransaction.commit()
        layoutLabel()
    }

    func show(_ surface: IOSurface) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for p in pictures where !p.isHidden { p.contents = surface }
        CATransaction.commit()
    }

    func clear() { pictures.forEach { $0.contents = nil } }

    func flash(_ text: String, duration: TimeInterval = 1.6) {
        label.stringValue = "  \(text)  "
        label.isHidden = false
        layoutLabel()
        labelHide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.label.isHidden = true }
        labelHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: w)
    }

    private func layoutLabel() {
        // In 3D only the left half shows it, so the message is readable in 2D-style glasses viewing too.
        let area = isStereo ? CGRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height) : bounds
        let s = label.intrinsicContentSize
        label.frame = CGRect(x: area.midX - (s.width + 16) / 2, y: area.minY + 60, width: s.width + 16, height: s.height + 12)
    }
}

// MARK: - Moving other apps' windows

enum WindowMover {
    /// Moves every normal window inside `from` to the same spot inside `to` (needs Accessibility permission).
    /// Returns the number moved, or nil without permission.
    @discardableResult
    static func move(from: CGRect, to: CGRect) -> Int? {
        guard AXIsProcessTrusted() else { return nil }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return 0 }
        var pids = Set<pid_t>()
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), from.contains(CGPoint(x: r.midX, y: r.midY)) else { continue }
            pids.insert(pid)
        }
        var moved = 0
        for pid in pids {
            let app = AXUIElementCreateApplication(pid)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
                  let windows = value as? [AXUIElement] else { continue }
            for w in windows {
                guard let p = point(w, kAXPositionAttribute), let s = size(w, kAXSizeAttribute),
                      from.contains(CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2)) else { continue }
                var np = CGPoint(x: to.minX + (p.x - from.minX), y: to.minY + (p.y - from.minY))
                np.x = min(max(np.x, to.minX), max(to.maxX - s.width, to.minX))
                np.y = min(max(np.y, to.minY), max(to.maxY - s.height, to.minY))
                if let v = AXValueCreate(.cgPoint, &np), AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, v) == .success {
                    moved += 1
                }
            }
        }
        return moved
    }

    private static func point(_ w: AXUIElement, _ attr: String) -> CGPoint? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, attr as CFString, &v) == .success, let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }
    private static func size(_ w: AXUIElement, _ attr: String) -> CGSize? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, attr as CFString, &v) == .success, let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }
}

extension DisplayArrangement {
    /// The stand-in screen takes the glasses' place in the arrangement (so the pointer and windows go there as
    /// before, and it becomes the main screen if the glasses were); the glasses go to a corner, out of the way.
    /// Only for as long as the app runs (macOS restores your arrangement when it quits).
    static func standIn(_ v: CGDirectDisplayID, for glasses: CGDirectDisplayID, mirroredBy mac: CGDirectDisplayID? = nil) {
        let gb = CGDisplayBounds(glasses)
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        var all = gb
        for id in ids.prefix(Int(n)) where id != glasses && id != v && id != mac { all = all.union(CGDisplayBounds(id)) }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { return }
        if let mac {
            // Mirror mode: the stand-in is the main screen (menu bar, Dock, windows) as the glasses were, the Mac's
            // screen next to it until it mirrors the stand-in, the glasses diagonally out of the way.
            let vs = CGDisplayBounds(v).size, ms = CGDisplayBounds(mac).size
            CGConfigureDisplayOrigin(cfg, v, 0, 0)
            CGConfigureDisplayOrigin(cfg, mac, Int32(-ms.width), 0)
            CGConfigureDisplayOrigin(cfg, glasses, Int32(vs.width), Int32(vs.height))
        } else {
            CGConfigureDisplayOrigin(cfg, v, Int32(gb.minX), Int32(gb.minY))
            CGConfigureDisplayOrigin(cfg, glasses, Int32(all.maxX), Int32(all.maxY))
        }
        CGCompleteDisplayConfiguration(cfg, .forAppOnly)
        guard let mac else { return }
        // Then (separately, or macOS keeps the old main screen) the Mac's screen mirrors the stand-in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            var cfg2: CGDisplayConfigRef?
            guard CGBeginDisplayConfiguration(&cfg2) == .success, let cfg2 else { return }
            CGConfigureDisplayMirrorOfDisplay(cfg2, mac, v)
            CGCompleteDisplayConfiguration(cfg2, .forAppOnly)
        }
    }
}

