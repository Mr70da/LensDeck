import AppKit
import CoreImage

/// "Use your phone as a controller": QR code, address, the steps, and whether a phone is connected.
final class PhoneControllerWindow: NSWindowController {
    private let qr = NSImageView()
    private let address = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let dot = NSView()

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 520), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Phone Controller"
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        super.init(window: w)

        let title = NSTextField(labelWithString: "Use your phone as a controller")
        title.font = .systemFont(ofSize: 22, weight: .bold)
        let sub = NSTextField(wrappingLabelWithString: "Hold it like a remote and point: the gyroscope aims like a Meta Quest controller. "
                                                      + "Works in VR websites, YouTube in VR, movies and the Virtual Desktop.")
        sub.textColor = .secondaryLabelColor
        sub.preferredMaxLayoutWidth = 500

        qr.imageScaling = .scaleProportionallyUpOrDown
        qr.wantsLayer = true
        qr.layer?.backgroundColor = NSColor.white.cgColor
        qr.layer?.cornerRadius = 12
        qr.widthAnchor.constraint(equalToConstant: 190).isActive = true
        qr.heightAnchor.constraint(equalToConstant: 190).isActive = true

        address.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        address.isSelectable = true
        let steps = NSTextField(wrappingLabelWithString: """
        1.  Phone on the same Wi-Fi as this Mac.
        2.  Scan the code with the phone's camera.
        3.  The browser warns the connection isn't private: the certificate is LensDeck's own. \
        Tap Advanced → Proceed (Android) or Show Details → visit this website (iPhone). Only once.
        4.  Tap Start, allow motion access, point the top of the phone at the screen and tap ◎ Recenter.
        """)
        steps.preferredMaxLayoutWidth = 300
        steps.font = .systemFont(ofSize: 13)

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        dot.widthAnchor.constraint(equalToConstant: 10).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 10).isActive = true
        status.font = .systemFont(ofSize: 14, weight: .semibold)

        let map = NSTextField(wrappingLabelWithString: """
        VR websites: trigger, grip, A, B and thumbstick like the right Touch controller · hold trigger or grip to hold them · vibration on Android.
        YouTube in VR: point at the control bar, trigger clicks · A play/pause · B layout · stick ← → 10 s.
        Movies: trigger or A play/pause · stick ← → 10 s, ↑ ↓ volume · B subtitles · grip recenter · menu home.
        Mac and Virtual Desktop: an air mouse · trigger = left button, grip = right button, hold to drag or fire in games · stick scrolls · ◎ or stick click centers the pointer.
        Touchpad · ⌨ tab: the phone is the Mac's touchpad and keyboard — enough to use it with the lid closed.
        """)
        map.font = .systemFont(ofSize: 12)
        map.textColor = .secondaryLabelColor
        map.preferredMaxLayoutWidth = 500

        let right = NSStackView(views: [steps, address])
        right.orientation = .vertical
        right.alignment = .leading
        right.spacing = 14
        let mid = NSStackView(views: [qr, right])
        mid.alignment = .top
        mid.spacing = 22
        let st = NSStackView(views: [dot, status])
        st.spacing = 8
        let all = NSStackView(views: [title, sub, mid, st, map])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 16
        all.edgeInsets = NSEdgeInsets(top: 24, left: 28, bottom: 24, right: 28)
        all.translatesAutoresizingMaskIntoConstraints = false
        let v = NSView()
        v.addSubview(all)
        NSLayoutConstraint.activate([
            all.topAnchor.constraint(equalTo: v.topAnchor), all.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            all.leadingAnchor.constraint(equalTo: v.leadingAnchor), all.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            v.widthAnchor.constraint(equalToConstant: 580),
        ])
        w.contentView = v
        w.setContentSize(v.fittingSize)
        w.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    func update(url: String?, phone: String?, error: String?) {
        address.stringValue = url ?? "No network — connect this Mac to Wi-Fi"
        qr.image = url.flatMap(Self.qrImage)
        if let error {
            status.stringValue = error
            dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        } else if let phone {
            status.stringValue = "Connected: \(phone)"
            dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        } else {
            status.stringValue = "Waiting for your phone…"
            dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        }
    }

    static func qrImage(_ text: String) -> NSImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage")
        f.setValue("M", forKey: "inputCorrectionLevel")
        guard let img = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(img, from: img.extent) else { return nil }
        // A white margin (the "quiet zone") so phone cameras find the code.
        let m: CGFloat = 32, size = NSSize(width: CGFloat(cg.width) + 2 * m, height: CGFloat(cg.height) + 2 * m)
        let ns = NSImage(size: size)
        ns.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)).draw(in: NSRect(x: m, y: m, width: CGFloat(cg.width), height: CGFloat(cg.height)))
        ns.unlockFocus()
        return ns
    }
}
