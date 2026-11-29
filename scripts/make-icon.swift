// Draws the LensDeck icon and writes Resources/AppIcon.icns (+ AppIcon.png).  Run: swift scripts/make-icon.swift
// Sleek glasses, with a "deck" of three floating screens fanned out above them, on a deep indigo-to-violet
// rounded square.
import AppKit

func draw(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let cg = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px) / 1024
    func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(calibratedRed: r, green: g, blue: b, alpha: a) }

    // macOS icon grid: 824×824 rounded square centred in 1024, with a soft drop shadow.
    let box = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: box, xRadius: 185 * s, yRadius: 185 * s)
    NSGraphicsContext.current?.saveGraphicsState()
    let sh = NSShadow(); sh.shadowColor = c(0, 0, 0, 0.35); sh.shadowBlurRadius = 24 * s; sh.shadowOffset = NSSize(width: 0, height: -10 * s); sh.set()
    c(0.1, 0.1, 0.2).setFill(); shape.fill()
    NSGraphicsContext.current?.restoreGraphicsState()
    NSGradient(colors: [c(0.36, 0.20, 0.78), c(0.13, 0.12, 0.38), c(0.04, 0.05, 0.14)],
               atLocations: [0, 0.55, 1], colorSpace: .deviceRGB)!.draw(in: shape, angle: -90)
    NSGraphicsContext.current?.saveGraphicsState()
    shape.addClip()
    // Cyan glow where the screens float.
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [CGColor(red: 0.25, green: 0.85, blue: 1, alpha: 0.45), CGColor(red: 0.25, green: 0.85, blue: 1, alpha: 0)] as CFArray,
                          locations: [0, 1])!
    cg.drawRadialGradient(glow, startCenter: CGPoint(x: 512 * s, y: 640 * s), startRadius: 0,
                          endCenter: CGPoint(x: 512 * s, y: 640 * s), endRadius: 380 * s, options: [])

    // The deck: three screens on an arc, the middle one in front.
    func screen(_ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat, _ angle: CGFloat, _ alpha: CGFloat, _ hue: NSColor) {
        cg.saveGState()
        cg.translateBy(x: cx * s, y: cy * s); cg.rotate(by: angle * .pi / 180)
        let r = NSRect(x: -w / 2 * s, y: -h / 2 * s, width: w * s, height: h * s)
        let p = NSBezierPath(roundedRect: r, xRadius: 22 * s, yRadius: 22 * s)
        NSGradient(colors: [hue.withAlphaComponent(alpha), c(0.10, 0.14, 0.32, alpha)])!.draw(in: p, angle: -90)
        c(1, 1, 1, 0.85 * alpha).setStroke(); p.lineWidth = 10 * s; p.stroke()
        // a little "content": a title bar line and two text lines
        c(1, 1, 1, 0.55 * alpha).setFill()
        for (yy, ww) in [(0.28, 0.62), (0.02, 0.48), (-0.2, 0.55)] {
            NSBezierPath(roundedRect: NSRect(x: r.minX + 0.12 * r.width, y: CGFloat(yy) * r.height - 7 * s, width: CGFloat(ww) * r.width, height: 14 * s), xRadius: 7 * s, yRadius: 7 * s).fill()
        }
        cg.restoreGState()
    }
    screen(300, 640, 230, 160, 14, 0.75, c(0.55, 0.35, 1.0))
    screen(724, 640, 230, 160, -14, 0.75, c(0.55, 0.35, 1.0))
    screen(512, 690, 290, 196, 0, 1.0, c(0.15, 0.80, 1.0))

    // Glasses: bold white frame, lenses with a cyan-to-violet tint and a reflection.
    let lensW: CGFloat = 270, lensH: CGFloat = 175, ly: CGFloat = 300
    let lenses = [NSRect(x: 212 * s, y: ly * s, width: lensW * s, height: lensH * s),
                  NSRect(x: 542 * s, y: ly * s, width: lensW * s, height: lensH * s)]
    for r in lenses {
        let p = NSBezierPath(roundedRect: r, xRadius: 70 * s, yRadius: 70 * s)
        NSGradient(colors: [c(0.25, 0.85, 1.0, 0.95), c(0.45, 0.30, 0.95, 0.95)])!.draw(in: p, angle: -60)
        NSGraphicsContext.current?.saveGraphicsState(); p.addClip()
        let shine = NSBezierPath()
        shine.move(to: NSPoint(x: r.minX + 0.18 * r.width, y: r.maxY)); shine.line(to: NSPoint(x: r.minX + 0.42 * r.width, y: r.maxY))
        shine.line(to: NSPoint(x: r.minX + 0.12 * r.width, y: r.minY)); shine.line(to: NSPoint(x: r.minX - 0.12 * r.width, y: r.minY)); shine.close()
        c(1, 1, 1, 0.28).setFill(); shine.fill()
        NSGraphicsContext.current?.restoreGraphicsState()
        c(1, 1, 1).setStroke(); p.lineWidth = 34 * s; p.stroke()
    }
    c(1, 1, 1).setStroke()
    let bridge = NSBezierPath()
    bridge.move(to: NSPoint(x: 482 * s, y: 430 * s)); bridge.line(to: NSPoint(x: 542 * s, y: 430 * s))
    bridge.lineWidth = 34 * s; bridge.lineCapStyle = .round; bridge.stroke()
    for (x0, x1) in [(212.0, 168.0), (812.0, 856.0)] {
        let t = NSBezierPath()
        t.move(to: NSPoint(x: x0 * s, y: 440 * s)); t.line(to: NSPoint(x: x1 * s, y: 470 * s))
        t.lineWidth = 34 * s; t.lineCapStyle = .round; t.stroke()
    }
    NSGraphicsContext.current?.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! draw(base * scale).representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
try! draw(1024).representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("Resources/AppIcon.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
