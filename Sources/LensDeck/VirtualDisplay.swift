import AppKit
import CVirtualDisplay

/// An extra screen that exists only in software: macOS treats it like a plugged-in monitor (windows,
/// Dock, menu bar, mouse), and the workspace shows its picture floating in front of you on the glasses.
/// The screen disappears when this object is released (or the app quits).
final class VirtualDisplay {
    let display: CGVirtualDisplay
    let index: Int
    /// The biggest picture it can have (see init).
    let maxPixels: CGSize

    /// Room for a HiDPI screen of `width`×`height` points and nothing bigger, so it starts at that size.
    static func maxPixels(width: Int, height: Int) -> CGSize {
        CGSize(width: min(max(width, 640) * 2, 7680), height: min(max(height, 480) * 2, 4320))
    }
    /// Can this screen be `width`×`height` points sharp (HiDPI), or does it need to be made again, bigger?
    func fits(width: Int, height: Int) -> Bool {
        CGFloat(width * 2) <= maxPixels.width && CGFloat(height * 2) <= maxPixels.height
    }
    var displayID: CGDirectDisplayID { display.displayID }

    /// Sizes offered in System Settings › Displays. HiDPI: each mode is drawn at twice the size and the
    /// workspace samples it down, so text stays sharp even when you bring the screen closer.
    static let modes: [(Int, Int)] = [(1920, 1080), (1600, 900), (2560, 1440), (1280, 720),
                                      (2560, 1080), (3440, 1440), (3840, 1080), (1920, 1200), (1080, 1920)]
    /// Shapes offered in the workspace's Size menu (width × height, as macOS lays out windows).
    static let presets: [(name: String, w: Int, h: Int)] = [
        ("Normal 16:9 — 1920×1080", 1920, 1080),
        ("Bigger text — 1600×900", 1600, 900),
        ("Large text — 1280×720", 1280, 720),
        ("More space — 2560×1440", 2560, 1440),
        ("Taller 16:10 — 1920×1200", 1920, 1200),
        ("Ultrawide 21:9 — 2560×1080", 2560, 1080),
        ("Ultrawide 21:9 — 3440×1440", 3440, 1440),
        ("Super-wide 32:9 — 3840×1080", 3840, 1080),
        ("Portrait — 1080×1920", 1080, 1920),
    ]
    private var extraModes: [(Int, Int)] = []

    /// `maxPixels`: the biggest picture it may have. Keep it small where you can: macOS starts a new screen at its
    /// biggest size, and on Macs that drive only one external display (MacBook Neo, MacBook Air) a too-big screen
    /// next to the glasses makes macOS drop the glasses.
    init?(index: Int, name: String? = nil, maxPixels: CGSize = CGSize(width: 7680, height: 4320)) {
        let d = CGVirtualDisplayDescriptor()
        d.queue = DispatchQueue.main
        d.name = name ?? "Glasses Screen \(index + 1)"
        d.maxPixelsWide = UInt32(maxPixels.width)
        d.maxPixelsHigh = UInt32(maxPixels.height)
        self.maxPixels = maxPixels
        d.sizeInMillimeters = CGSize(width: 600, height: 340)   // a 27" monitor: macOS picks sensible text sizes
        d.vendorID = 0x5342   // "SB"
        d.productID = 0x5600 + UInt32(index)
        d.serialNum = 0x5600 + UInt32(index)
        d.terminationHandler = { _, _ in }
        guard let display = CGVirtualDisplay(descriptor: d) else { return nil }
        self.display = display
        self.index = index
        guard applyModes() else { return nil }
    }

    @discardableResult private func applyModes() -> Bool {
        let all = extraModes + Self.modes
        let s = CGVirtualDisplaySettings()
        s.hiDPI = 1
        s.modes = all.map { CGVirtualDisplayMode(width: UInt($0.0 * 2), height: UInt($0.1 * 2), refreshRate: 60) }
            + all.map { CGVirtualDisplayMode(width: UInt($0.0), height: UInt($0.1), refreshRate: 60) }
        return display.apply(s)
    }

    /// Current size as macOS lays out windows (points).
    var size: CGSize { CGDisplayBounds(displayID).size }

    /// Any size: if it isn't on the list yet, the screen gets it as a new mode first.
    func setResolution(width: Int, height: Int, done: (() -> Void)? = nil) {
        let w = min(max(width, 640), 3840), h = min(max(height, 480), 2160)
        if !(extraModes + Self.modes).contains(where: { $0 == (w, h) }) {
            extraModes.append((w, h))
            applyModes()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.setSize(width: w, height: h); done?()
            }
        } else {
            setSize(width: w, height: h)
            done?()
        }
    }

    /// The screen as AppKit sees it (nil for a moment after creation).
    var screen: NSScreen? {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID }
    }

    /// Size in pixels of what macOS currently draws on it.
    var pixelSize: CGSize {
        guard let m = CGDisplayCopyDisplayMode(displayID) else { return CGSize(width: 3840, height: 2160) }
        return CGSize(width: m.pixelWidth, height: m.pixelHeight)
    }

    /// Picks the HiDPI mode that looks like `width`×`height` (default 1920×1080).
    func setSize(width: Int, height: Int) {
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let all = CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode] else { return }
        let best = all.first { $0.width == width && $0.height == height && $0.pixelWidth == width * 2 }
            ?? all.first { $0.width == width && $0.height == height }
        if let best { CGDisplaySetDisplayMode(displayID, best, nil) }
    }
}

enum DisplayArrangement {
    /// Lays the virtual screens out the way they float in front of you, so the mouse moves between them
    /// naturally: screen 1 above the Mac's screen, screen 2 to its right, screen 3 to its left.
    /// The glasses' own screen goes below the Mac's, out of the way.
    /// Only for as long as the app runs (macOS restores your arrangement when it quits).
    static func apply(virtual: [VirtualDisplay], glasses: CGDirectDisplayID?) {
        let main = CGMainDisplayID()
        let mb = CGDisplayBounds(main)
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { return }
        var placed: [CGRect] = []
        func size(_ id: CGDirectDisplayID) -> CGSize { CGDisplayBounds(id).size }
        if let first = virtual.first {
            let s = size(first.displayID)
            let r = CGRect(x: mb.midX - s.width / 2, y: mb.minY - s.height, width: s.width, height: s.height)
            CGConfigureDisplayOrigin(cfg, first.displayID, Int32(r.minX), Int32(r.minY))
            placed.append(r)
        }
        if virtual.count > 1, let center = placed.first {
            CGConfigureDisplayOrigin(cfg, virtual[1].displayID, Int32(center.maxX), Int32(center.minY))
        }
        if virtual.count > 2, let center = placed.first {
            let s = size(virtual[2].displayID)
            CGConfigureDisplayOrigin(cfg, virtual[2].displayID, Int32(center.minX - s.width), Int32(center.minY))
        }
        if let g = glasses, g != main {
            let s = size(g)
            CGConfigureDisplayOrigin(cfg, g, Int32(mb.midX - s.width / 2), Int32(mb.maxY))
        }
        CGCompleteDisplayConfiguration(cfg, .forAppOnly)
    }
}
