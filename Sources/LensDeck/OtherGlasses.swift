import Foundation
import IOKit
import IOKit.hid
import simd

/// Which glasses are feeding head tracking right now (shown in Settings › Glasses).
enum GlassesRegistry {
    private static let lock = NSLock()
    private static var _name: String?
    static var rayNeoPresent = false
    static var connectedName: String? {
        get { lock.lock(); defer { lock.unlock() }; return _name }
        set { lock.lock(); _name = newValue; lock.unlock() }
    }
}

/// Head tracking for other display glasses — EXPERIMENTAL, written from public protocol documentation
/// and not yet tested on the hardware:
/// - XREAL / Nreal Air, Air 2, Air 2 Pro, Air 2 Ultra (VID 0x3318): IMU interface, 0xAA packets with CRC-32.
///   Protocol from github.com/badicsalex/ar-drivers-rs (MIT), src/nreal_air.rs.
/// - VITURE Pro 2 (VID 0x35CA, PID 0x1301): raw IMU stream, protocol V2 from github.com/elasticjava/viture-v2 (MIT).
/// - Rokid Air / Max (VID 0x04D2, PID 0x162F / 0x162D): combined sensor report (type 17), from ar-drivers-rs src/rokid.rs —
///   only if macOS exposes the sensor as a HID device.
/// Samples are converted to LensDeck's axes (x right, y up, -z forward; m/s² and rad/s) and fed to HeadTracker.
/// Units and the direction of gravity are checked on the first samples, so a wrong sign can't break tracking;
/// if turning goes the wrong way, Settings › Glasses › Reverse fixes it.
final class OtherGlassesSensor {
    typealias Feed = (SIMD3<Double>, SIMD3<Double>, Double) -> Void
    private let feed: Feed
    private var thread: Thread?

    private enum Kind { case xreal, viture, rokid }
    private struct Dev {
        let kind: Kind
        let name: String
        var lastStamp: UInt64 = 0
        var lastTime = Date()
        var checks = 0
        var gravitySum = SIMD3<Double>()
        var accScale = 1.0          // decided from the first samples: g -> m/s², and which way is up
    }
    private var devices: [IOHIDDevice: Dev] = [:]

    init(feed: @escaping Feed) { self.feed = feed }

    func start() {
        guard thread == nil else { return }
        let t = Thread { [weak self] in self?.run() }
        t.name = "OtherGlasses"
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
    }

    private func run() {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(m, [
            [kIOHIDVendorIDKey: 0x3318],
            [kIOHIDVendorIDKey: 0x35CA, kIOHIDProductIDKey: 0x1301],
            [kIOHIDVendorIDKey: 0x04D2, kIOHIDProductIDKey: 0x162F],
            [kIOHIDVendorIDKey: 0x04D2, kIOHIDProductIDKey: 0x162D],
        ] as CFArray)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, { ctx, _, _, dev in
            Unmanaged<OtherGlassesSensor>.fromOpaque(ctx!).takeUnretainedValue().attach(dev)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(m, { ctx, _, _, dev in
            let me = Unmanaged<OtherGlassesSensor>.fromOpaque(ctx!).takeUnretainedValue()
            me.devices.removeValue(forKey: dev)
            if me.devices.isEmpty, !GlassesRegistry.rayNeoPresent { GlassesRegistry.connectedName = nil }
        }, ctx)
        IOHIDManagerRegisterInputReportCallback(m, { ctx, _, sender, _, _, report, len in
            guard let sender else { return }
            let dev = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            Unmanaged<OtherGlassesSensor>.fromOpaque(ctx!).takeUnretainedValue().handle(dev, report, len)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        CFRunLoopRun()
    }

    static func intProperty(_ dev: IOHIDDevice, _ key: String) -> Int {
        (IOHIDDeviceGetProperty(dev, key as CFString) as? NSNumber)?.intValue ?? -1
    }

    /// USB interface number of a HID device (from the IOUSBHostInterface above it).
    static func interfaceNumber(_ dev: IOHIDDevice) -> Int {
        let service = IOHIDDeviceGetService(dev)
        let v = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "bInterfaceNumber" as CFString, kCFAllocatorDefault,
                                                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
        return (v as? NSNumber)?.intValue ?? -1
    }

    private func attach(_ dev: IOHIDDevice) {
        let vid = Self.intProperty(dev, kIOHIDVendorIDKey), pid = Self.intProperty(dev, kIOHIDProductIDKey)
        let iface = Self.interfaceNumber(dev)
        switch vid {
        case 0x3318:
            let imuIface = pid == 0x0426 ? 2 : 3            // Air 2 Ultra uses interface 2
            guard iface == imuIface || iface == -1 else { return }
            devices[dev] = Dev(kind: .xreal, name: Self.xrealName(pid))
            send(dev, XrealPacket.imu(command: 0x19, data: [1]))   // start the IMU stream
        case 0x35CA:
            devices[dev] = Dev(kind: .viture, name: "VITURE Pro 2")
            // MsgID 0x0301, payload [stream = 2 (raw gyro + accel), rate = 4 (500 Hz)]
            send(dev, Self.viturePacket(msg: 0x0301, payload: [2, 4]))
        case 0x04D2:
            devices[dev] = Dev(kind: .rokid, name: "Rokid")          // streams by itself, no command needed
        default:
            return
        }
        GlassesRegistry.connectedName = devices[dev]!.name + " (experimental)"
    }

    static func xrealName(_ pid: Int) -> String {
        switch pid {
        case 0x0424: return "XREAL Air"
        case 0x0428: return "XREAL Air 2"
        case 0x0432: return "XREAL Air 2 Pro"
        case 0x0426: return "XREAL Air 2 Ultra"
        default: return "XREAL"
        }
    }

    private func send(_ dev: IOHIDDevice, _ bytes: [UInt8]) {
        var frame = bytes + [UInt8](repeating: 0, count: max(0, 64 - bytes.count))
        IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, &frame, frame.count)
    }

    static func viturePacket(msg: UInt16, payload: [UInt8]) -> [UInt8] {
        let sum = payload.reduce(0) { ($0 + Int($1)) & 0xFFFF }
        var p: [UInt8] = [0x10, 0x00, UInt8(msg & 0xFF), UInt8(msg >> 8)]
        p.append(UInt8(payload.count & 0xFF)); p.append(UInt8(payload.count >> 8))
        p.append(UInt8(sum & 0xFF)); p.append(UInt8(sum >> 8))
        p.append(contentsOf: payload)
        return p
    }

    private func handle(_ dev: IOHIDDevice, _ r: UnsafeMutablePointer<UInt8>, _ len: CFIndex) {
        guard var d = devices[dev] else { return }
        let raw = UnsafeRawPointer(r)
        func u16(_ o: Int) -> Double { Double(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self).littleEndian) }
        func u32(_ o: Int) -> Double { Double(raw.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian) }
        func u64(_ o: Int) -> UInt64 { raw.loadUnaligned(fromByteOffset: o, as: UInt64.self).littleEndian }
        func f32(_ o: Int) -> Double { Double(Float32(bitPattern: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian)) }
        func i24(_ o: Int) -> Double {
            var v = Int32(r[o]) | Int32(r[o + 1]) << 8 | Int32(r[o + 2]) << 16
            if v & 0x800000 != 0 { v -= 0x1000000 }
            return Double(v)
        }

        var acc = SIMD3<Double>(), gyro = SIMD3<Double>(), dt = 0.0
        switch d.kind {
        case .xreal:
            guard len >= 42, r[0] == 0x01, r[1] == 0x02 else { return }
            let gScale = u16(12) / max(u32(14), 1), aScale = u16(27) / max(u32(29), 1)
            let g = SIMD3(i24(18), i24(21), i24(24)) * gScale * (.pi / 180)   // deg/s -> rad/s
            let a = SIMD3(i24(33), i24(36), i24(39)) * aScale                 // g
            gyro = SIMD3(-g.x, g.z, g.y)
            acc = SIMD3(-a.x, a.z, a.y)
            let stamp = u64(4)                                                // nanoseconds
            dt = d.lastStamp == 0 || stamp <= d.lastStamp ? 0.001 : Double(stamp - d.lastStamp) / 1e9
            d.lastStamp = stamp
        case .viture:
            guard len >= 8 + 34, r[0] == 0x10, r[1] == 0x00, u16(2) == 0x7309 else { return }
            let p = 8
            let g = SIMD3(f32(p + 10), f32(p + 14), f32(p + 18))              // rad/s
            let a = SIMD3(f32(p + 22), f32(p + 26), f32(p + 30))              // g
            gyro = SIMD3(g.z, -g.y, g.x)     // inferred from XRLinuxDriver's remap; Settings › Reverse fixes a wrong sign
            acc = SIMD3(a.z, -a.y, a.x)
            dt = Date().timeIntervalSince(d.lastTime)
            d.lastTime = Date()
        case .rokid:
            guard len >= 33, r[0] == 17 else { return }
            acc = SIMD3(f32(9), f32(13), f32(17))
            gyro = SIMD3(f32(21), f32(25), f32(29))
            let stamp = u64(1)
            dt = d.lastStamp == 0 || stamp <= d.lastStamp ? 0.001 : Double(stamp - d.lastStamp) / 1e9
            d.lastStamp = stamp
        }

        // First half-second: find out the units (g or m/s²) and which way gravity points, from the
        // average reading while the glasses are worn or lying flat. Up is +y in LensDeck's axes.
        if d.checks < 200 {
            d.checks += 1
            d.gravitySum += acc
            devices[dev] = d
            if d.checks == 200 {
                let mean = d.gravitySum / 200
                let unit = simd_length(mean) < 3 ? 9.81 : 1
                d.accScale = unit * (mean.y < 0 ? -1 : 1)
                devices[dev] = d
            }
            return
        }
        devices[dev] = d
        feed(acc * d.accScale, gyro, dt)
    }
}

/// XREAL Air packets. CRC-32 (IEEE) over [5 ..< 5 + length].
enum XrealPacket {
    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    static func crc32(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
    private static func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)] }

    /// IMU interface: AA crc32 len16 cmd data…   (len = data + 3)
    static func imu(command: UInt8, data: [UInt8]) -> [UInt8] {
        let len = UInt16(data.count + 3)
        var p: [UInt8] = [0xAA, 0, 0, 0, 0, UInt8(len & 0xFF), UInt8(len >> 8), command]
        p.append(contentsOf: data)
        let crc = crc32(p[5..<(5 + Int(len))])
        p.replaceSubrange(1..<5, with: le32(crc))
        return p
    }

    /// MCU interface: FD crc32 len16 reqid32 time32 cmd16 reserved[5] data…   (len = data + 17)
    static func mcu(command: UInt16, data: [UInt8]) -> [UInt8] {
        let len = UInt16(data.count + 17)
        var p: [UInt8] = [0xFD, 0, 0, 0, 0, UInt8(len & 0xFF), UInt8(len >> 8)]
        p.append(contentsOf: le32(0x1337))                                  // request id
        p.append(contentsOf: le32(0))                                       // timestamp
        p.append(UInt8(command & 0xFF))
        p.append(UInt8(command >> 8))
        p.append(contentsOf: [UInt8](repeating: 0, count: 5))               // reserved
        p.append(contentsOf: data)
        let crc = crc32(p[5..<(5 + Int(len))])
        p.replaceSubrange(1..<5, with: le32(crc))
        return p
    }
}

/// XREAL Air's 2D / 3D switch (MCU interface, command 0x08: 1 = 2D 1920×1080, 3 = side-by-side 3840×1080).
final class XrealDisplay {
    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

    init() {
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x3318] as CFDictionary)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private var mcu: IOHIDDevice? {
        guard Settings.otherGlasses else { return nil }
        let devs = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
        return devs.first { d in
            let pid = OtherGlassesSensor.intProperty(d, kIOHIDProductIDKey)
            return OtherGlassesSensor.interfaceNumber(d) == (pid == 0x0426 ? 0 : 4)
        }
    }

    var isConnected: Bool { mcu != nil }

    @discardableResult
    func setMode3D(_ on: Bool) -> Bool {
        guard let dev = mcu else { return false }
        var frame = XrealPacket.mcu(command: 0x08, data: [on ? 3 : 1])
        frame += [UInt8](repeating: 0, count: max(0, 64 - frame.count))
        return IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, &frame, frame.count) == kIOReturnSuccess
    }
}
