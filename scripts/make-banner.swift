// Draws docs/banner.png (1280×640): the README header and the GitHub social preview.
// Run: swift scripts/make-banner.swift   (after make-icon.swift)
import AppKit

let W: CGFloat = 1280, H: CGFloat = 640
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let cg = NSGraphicsContext.current!.cgContext
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(calibratedRed: r, green: g, blue: b, alpha: a) }

NSGradient(colors: [c(0.05, 0.06, 0.13), c(0.13, 0.09, 0.30), c(0.05, 0.06, 0.13)], atLocations: [0, 0.55, 1], colorSpace: .deviceRGB)!
    .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -20)
for (x, y, r, col) in [(260.0, 330.0, 420.0, CGColor(red: 0.3, green: 0.85, blue: 1, alpha: 0.22)),
                       (1050.0, 520.0, 380.0, CGColor(red: 0.6, green: 0.35, blue: 1, alpha: 0.22))] {
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [col, col.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
    cg.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
}
// faint grid, like a holographic floor
c(1, 1, 1, 0.035).setStroke()
for i in stride(from: 0.0, through: Double(W), by: 40) { let p = NSBezierPath(); p.move(to: NSPoint(x: i, y: 0)); p.line(to: NSPoint(x: i, y: Double(H))); p.lineWidth = 1; p.stroke() }
for i in stride(from: 0.0, through: Double(H), by: 40) { let p = NSBezierPath(); p.move(to: NSPoint(x: 0, y: i)); p.line(to: NSPoint(x: Double(W), y: i)); p.lineWidth = 1; p.stroke() }

let icon = NSImage(contentsOfFile: "Resources/AppIcon.png")!
icon.draw(in: NSRect(x: 70, y: 150, width: 340, height: 340))

func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ x: CGFloat, _ y: CGFloat) -> CGFloat {
    let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
    (s as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: a)
    return (s as NSString).size(withAttributes: a).width
}
let x0: CGFloat = 450
_ = text("LensDeck", 108, .heavy, .white, x0, 380)
_ = text("Your Mac, on your glasses.", 44, .semibold, c(0.55, 0.88, 1), x0, 318)
_ = text("3D movies · 180° & 360° video · YouTube in VR", 27, .medium, c(1, 1, 1, 0.82), x0, 258)
_ = text("VR websites · floating work screens", 27, .medium, c(1, 1, 1, 0.82), x0, 222)

var cx = x0
for (label, col) in [("Free & open source", c(0.3, 0.85, 0.55)), ("Native macOS app", c(0.45, 0.65, 1)), ("RayNeo AR glasses", c(0.75, 0.5, 1))] {
    let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor.white]
    let w = (label as NSString).size(withAttributes: a).width + 40
    let r = NSRect(x: cx, y: 140, width: w, height: 46)
    let p = NSBezierPath(roundedRect: r, xRadius: 23, yRadius: 23)
    col.withAlphaComponent(0.22).setFill(); p.fill(); col.withAlphaComponent(0.8).setStroke(); p.lineWidth = 2; p.stroke()
    (label as NSString).draw(at: NSPoint(x: cx + 20, y: 151), withAttributes: a)
    cx += w + 14
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "docs/banner.png"))
print("Wrote docs/banner.png")
