import Foundation
import IOKit.hid

/// Talks to the RayNeo Air 4 Pro over its vendor USB HID interface to switch 2D <-> 3D.
/// Protocol (host -> glasses, 64-byte output report): 0x66 <command> <value>.
/// 0x06 = side-by-side 3D (display becomes 3840x1080 @60), 0x07 = back to 2D.
/// Source: github.com/Fuut4/rayneo-pin (MIT), verified on an Air 4 Pro.
/// XREAL Air glasses are switched through XrealDisplay (experimental).
final class Glasses {
    private let xreal = XrealDisplay()
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

    init() {
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: 0x1BBB, kIOHIDProductIDKey: 0xAF50, kIOHIDPrimaryUsagePageKey: 0xFF00,
        ] as CFDictionary)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private var device: IOHIDDevice? {
        (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>)?.first
    }

    var isConnected: Bool { device != nil || xreal.isConnected }

    /// Returns false if the glasses aren't plugged in.
    @discardableResult
    func setMode3D(_ on: Bool) -> Bool {
        guard let device else { return xreal.setMode3D(on) }
        var frame = [UInt8](repeating: 0, count: 64)
        frame[0] = 0x66
        frame[1] = on ? 0x06 : 0x07
        return IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, frame, frame.count) == kIOReturnSuccess
    }
}
