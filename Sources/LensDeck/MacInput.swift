import AppKit
import ApplicationServices

/// Drives the Mac's pointer and keyboard for the phone: moves, held buttons (drag, double-click), scrolling,
/// typed text in any language and keys with ⌘ ⌥ ⌃ ⇧. Other apps need Accessibility permission; without it,
/// clicks still work in LensDeck's own windows (`ownWindow`) and `needAccess` is called once.
final class MacInput {
    var ownWindow: (CGEventType, CGPoint, Int64) -> Bool = { _, _, _ in false }
    var needAccess: () -> Void = {}

    private(set) var left = false, right = false
    private var carry = CGPoint.zero
    private var lastClick: (at: Date, p: CGPoint, count: Int64) = (.distantPast, .zero, 0)
    private var switcherRelease: DispatchWorkItem?

    var trusted: Bool { AXIsProcessTrusted() }
    var location: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    // MARK: Pointer

    /// Moves the pointer by d pixels (fractions add up). Games that hide the pointer read the movement itself.
    func move(by d: CGPoint) {
        let d = CGPoint(x: d.x + carry.x, y: d.y + carry.y)
        let step = CGPoint(x: d.x.rounded(.towardZero), y: d.y.rounded(.towardZero))
        carry = CGPoint(x: d.x - step.x, y: d.y - step.y)
        guard step != .zero else { return }
        let p = clamp(CGPoint(x: location.x + step.x, y: location.y + step.y))
        let type: CGEventType = left ? .leftMouseDragged : right ? .rightMouseDragged : .mouseMoved
        if trusted {
            post(type, right && !left ? .right : .left, at: p, delta: step)
        } else {
            CGWarpMouseCursorPosition(p)
            CGAssociateMouseAndMouseCursorPosition(1)
            if type != .mouseMoved { _ = ownWindow(type, p, lastClick.count) }
        }
    }

    /// The pointer to the middle of the screen it's on.
    func center() {
        carry = .zero
        let cur = location
        let screen = NSScreen.screens.first { CGDisplayBounds($0.displayID).contains(cur) } ?? NSScreen.main
        guard let screen else { return }
        let b = CGDisplayBounds(screen.displayID)
        let c = CGPoint(x: b.midX, y: b.midY)
        if trusted {
            post(left ? .leftMouseDragged : right ? .rightMouseDragged : .mouseMoved, right && !left ? .right : .left, at: c)
        } else {
            CGWarpMouseCursorPosition(c)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }

    /// Press or let go of a mouse button (held for as long as `down` stays true: drag, hold to fire).
    func button(_ b: CGMouseButton, down: Bool) {
        if b == .left { guard left != down else { return }; left = down } else { guard right != down else { return }; right = down }
        let p = location
        let type: CGEventType = b == .left ? (down ? .leftMouseDown : .leftMouseUp) : (down ? .rightMouseDown : .rightMouseUp)
        var clicks = lastClick.count
        if down {
            // Presses close together in time and place are a double-click, three a triple-click.
            let l = lastClick
            clicks = Date().timeIntervalSince(l.at) < NSEvent.doubleClickInterval && hypot(p.x - l.p.x, p.y - l.p.y) < 8 ? min(l.count + 1, 3) : 1
            lastClick = (Date(), p, clicks)
        }
        if trusted { post(type, b, at: p, clicks: clicks); return }
        if ownWindow(type, p, clicks) { return }
        if down { needAccess() }
    }

    /// A whole click (press and release).
    func click(_ b: CGMouseButton = .left) {
        button(b, down: true)
        button(b, down: false)
    }

    func scroll(dx: Double, dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        guard trusted else { needAccess(); return }
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0)?
            .post(tap: .cghidEventTap)
    }

    func releaseAll() {
        button(.left, down: false)
        button(.right, down: false)
        if switcherRelease != nil { endSwitcher() }
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        let bounds = NSScreen.screens.reduce(CGRect.null) { $0.union(CGDisplayBounds($1.displayID)) }
        guard !bounds.isNull else { return p }
        return CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX - 1), y: min(max(p.y, bounds.minY), bounds.maxY - 1))
    }

    private func post(_ type: CGEventType, _ b: CGMouseButton, at p: CGPoint, delta: CGPoint = .zero, clicks: Int64 = 1) {
        guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: b) else { return }
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.x))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.y))
        if type != .mouseMoved { e.setIntegerValueField(.mouseEventClickState, value: clicks) }
        e.post(tap: .cghidEventTap)
    }

    // MARK: Keyboard

    /// Types text as if from a keyboard, in any language or emoji (independent of the Mac's keyboard layout).
    func type(_ text: String) {
        guard trusted else { needAccess(); return }
        for ch in text {
            if ch == "\n" || ch == "\r" { key("enter"); continue }
            if ch == "\t" { key("tab"); continue }
            let units = Array(String(ch).utf16)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                e.post(tap: .cghidEventTap)
            }
        }
    }

    /// Presses a key by name ("enter", "left", "f5", "a", "space"…) with modifiers ("cmd", "opt", "ctrl", "shift").
    /// Media keys ("volumeup", "volumedown", "mute", "playpause", "next", "previous", "brightnessup/down") too.
    @discardableResult
    func key(_ name: String, mods: [String] = []) -> Bool {
        let name = name.lowercased()
        if let m = Self.mediaKeys[name] { guard trusted else { needAccess(); return false }; media(m); return true }
        guard let code = Self.keyCodes[name] else { return false }
        guard trusted else { needAccess(); return false }
        let table: [String: (CGKeyCode, CGEventFlags)] = ["cmd": (55, .maskCommand), "opt": (58, .maskAlternate), "alt": (58, .maskAlternate),
                                                          "ctrl": (59, .maskControl), "shift": (56, .maskShift)]
        let modifiers = mods.compactMap { table[$0] }
        // Modifier keys go down first and come up last, like real fingers, so every app sees the shortcut.
        var flags: CGEventFlags = []
        for (c, f) in modifiers { flags.insert(f); keyEvent(c, down: true, flags: flags) }
        var keyFlags = flags
        if [123, 124, 125, 126, 115, 116, 119, 121].contains(code) { keyFlags.insert(.maskSecondaryFn) }   // arrows & co. are "fn" keys
        keyEvent(code, down: true, flags: keyFlags)
        keyEvent(code, down: false, flags: keyFlags)
        for (c, f) in modifiers.reversed() { flags.remove(f); keyEvent(c, down: false, flags: flags) }
        return true
    }

    /// Volume, play/pause, next, brightness: the Mac's special keys (sent like the ones on its own keyboard).
    private func media(_ key: Int32) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((key << 16) | ((down ? 0xa : 0xb) << 8))
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                               context: nil, subtype: 8, data1: data1, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
    static let mediaKeys: [String: Int32] = ["volumeup": 0, "volumedown": 1, "brightnessup": 2, "brightnessdown": 3, "mute": 7,
                                             "playpause": 16, "next": 17, "previous": 18]

    /// A three-finger trackpad gesture from the phone: "left" / "right" (switch spaces and full-screen apps, like
    /// ⌃← / ⌃→), "up" (Mission Control), "down" (this app's windows), "tap" (its next window, ⌘`).
    /// Mission Control and App Exposé are opened directly, so they work even with their shortcuts turned off.
    func gesture(_ d: String) {
        switch d {
        case "up": openMissionControl(appWindows: false)
        case "down": openMissionControl(appWindows: true)
        case "left", "right": key(d, mods: ["ctrl"])
        case "tap": key("`", mods: ["cmd"])
        default: break
        }
    }

    private func openMissionControl(appWindows: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
        if appWindows { p.arguments = ["2"] }
        if (try? p.run()) == nil { key(appWindows ? "down" : "up", mods: ["ctrl"]) }
    }

    /// ⌘⇥ that keeps ⌘ held while you tap again within a second, like flicking through the app switcher.
    func appSwitcher(backwards: Bool = false) {
        guard trusted else { needAccess(); return }
        if switcherRelease == nil { keyEvent(55, down: true, flags: .maskCommand) }
        switcherRelease?.cancel()
        var f: CGEventFlags = .maskCommand
        if backwards { f.insert(.maskShift); keyEvent(56, down: true, flags: f) }
        keyEvent(48, down: true, flags: f)
        keyEvent(48, down: false, flags: f)
        if backwards { keyEvent(56, down: false, flags: .maskCommand) }
        let w = DispatchWorkItem { [weak self] in self?.endSwitcher() }
        switcherRelease = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: w)
    }

    private func endSwitcher() {
        switcherRelease?.cancel()
        switcherRelease = nil
        keyEvent(55, down: false, flags: [])
    }

    private func keyEvent(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
        guard let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return }
        e.flags = flags
        e.post(tap: .cghidEventTap)
    }

    /// Mac virtual key codes (US layout positions; shortcuts like ⌘C use these).
    static let keyCodes: [String: CGKeyCode] = {
        var k: [String: CGKeyCode] = [
            "enter": 36, "return": 36, "tab": 48, "space": 49, "backspace": 51, "delete": 117, "escape": 53, "esc": 53,
            "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
            "f11": 103, "f12": 111,
            "-": 27, "=": 24, "[": 33, "]": 30, "\\": 42, ";": 41, "'": 39, ",": 43, ".": 47, "/": 44, "`": 50,
        ]
        let letters: [Character: CGKeyCode] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
            "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40,
            "n": 45, "m": 46, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29]
        for (c, v) in letters { k[String(c)] = v }
        return k
    }()
}
