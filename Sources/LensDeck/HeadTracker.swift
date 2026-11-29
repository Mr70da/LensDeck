import Foundation
import IOKit.hid
import simd

/// Head orientation from the RayNeo Air 4 Pro's motion sensor (500 Hz over USB HID).
/// Glasses -> host frames: 0x99 0x65 …, accel float[3] m/s² @4, gyro float[3] deg/s @16, tick uint32 @40 (100 µs).
/// Device axes: x right, y up, -z forward (same as SceneKit's camera).
/// Protocol from github.com/Fuut4/rayneo-pin (MIT). Fusion: Mahony-style complementary filter —
/// gyro integrates orientation, gravity corrects pitch/roll, yaw is gyro-only with rest-time bias tracking.
final class HeadTracker {
    private let lock = NSLock()
    private var q = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)   // device -> world
    private var heading = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    private var bias = SIMD3<Double>()
    private var initialized = false
    private var lastTick: UInt32 = 0
    private var calibSum = SIMD3<Double>(), calibSq = SIMD3<Double>(), calibN = 0, calibTime = 0.0
    private var calibrated = false
    private var lpGyro = SIMD3<Double>()       // ~1 s average: the "resting" reading
    private var fastGyro = SIMD3<Double>()     // ~50 ms average: removes sensor noise, keeps head motion
    private var stillTime = 0.0
    private var lastSave = Date.distantPast
    private static let biasKey = "gyroBias"
    /// Tests only: behave as if the glasses were never still at startup.
    static var skipStartupCalibration = false
    private var lastSample = Date.distantPast

    private var manager: IOHIDManager?
    private var thread: Thread?
    private var device: IOHIDDevice?

    init() {
        // Start from the bias learned last time: if the app starts while you're wearing the glasses,
        // there may never be a still moment to measure it, and an unremoved bias makes the view drift.
        if let b = UserDefaults.standard.array(forKey: Self.biasKey) as? [Double], b.count == 3 {
            bias = SIMD3(b[0], b[1], b[2])
        }
    }

    private func saveBias() {
        guard Date().timeIntervalSince(lastSave) > 5 else { return }
        lastSave = Date()
        UserDefaults.standard.set([bias.x, bias.y, bias.z], forKey: Self.biasKey)
    }

    /// True while samples are arriving (glasses plugged in and awake).
    var isActive: Bool { lock.lock(); defer { lock.unlock() }; return Date().timeIntervalSince(lastSample) < 0.5 }

    /// Head orientation relative to where you were looking at the last recenter().
    var orientation: simd_quatf {
        lock.lock(); defer { lock.unlock() }
        let r = heading * q
        return simd_quatf(ix: Float(r.imag.x), iy: Float(r.imag.y), iz: Float(r.imag.z), r: Float(r.real))
    }

    /// Make wherever you're looking "straight ahead", left/right and up/down
    /// (so it also works lying down or with the glasses tilted on a desk). Head tilt (roll) is kept.
    func recenter() {
        lock.lock(); defer { lock.unlock() }
        let fwd = q.act(SIMD3(0, 0, -1))
        let yaw = atan2(-fwd.x, -fwd.z)
        let pitch = asin(max(-1, min(1, fwd.y)))
        heading = simd_quatd(angle: -pitch, axis: SIMD3(1, 0, 0)) * simd_quatd(angle: -yaw, axis: SIMD3(0, 1, 0))
    }

    func start() {
        guard thread == nil else { return }
        let t = Thread { [weak self] in self?.run() }
        t.name = "HeadTracker"
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
    }

    func stop() {
        guard let device else { return }
        var frame = [UInt8](repeating: 0, count: 64)
        frame[0] = 0x66; frame[1] = 0x02   // IMU off
        IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, frame, frame.count)
    }

    private func run() {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = m
        IOHIDManagerSetDeviceMatching(m, [
            kIOHIDVendorIDKey: 0x1BBB, kIOHIDProductIDKey: 0xAF50, kIOHIDPrimaryUsagePageKey: 0xFF00,
        ] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, { ctx, _, _, dev in
            Unmanaged<HeadTracker>.fromOpaque(ctx!).takeUnretainedValue().attach(dev)
        }, ctx)
        IOHIDManagerRegisterInputReportCallback(m, { ctx, _, _, _, _, report, len in
            Unmanaged<HeadTracker>.fromOpaque(ctx!).takeUnretainedValue().handle(report, len)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        CFRunLoopRun()
    }

    private func attach(_ dev: IOHIDDevice) {
        device = dev
        var frame = [UInt8](repeating: 0, count: 64)
        frame[0] = 0x66; frame[1] = 0x01   // IMU on
        IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, frame, frame.count)
    }

    private func handle(_ r: UnsafeMutablePointer<UInt8>, _ len: CFIndex) {
        guard len >= 64, r[0] == 0x99 else { return }
        if r[1] == 0xC8, r[8] == 0x42, let device { attach(device) }   // woke up: IMU back on
        guard r[1] == 0x65 else { return }
        let raw = UnsafeRawPointer(r)
        func f(_ o: Int) -> Double { Double(raw.loadUnaligned(fromByteOffset: o, as: Float32.self)) }
        let acc = SIMD3(f(4), f(8), f(12))
        let gyro = SIMD3(f(16), f(20), f(24)) * (.pi / 180)
        let tick = raw.loadUnaligned(fromByteOffset: 40, as: UInt32.self)
        lock.lock()
        update(acc: acc, gyro: gyro, tick: tick)
        lastSample = Date()
        lock.unlock()
    }

    private func update(acc: SIMD3<Double>, gyro: SIMD3<Double>, tick: UInt32) {
        if !initialized {
            guard simd_length(acc) > 1 else { return }
            q = simd_quatd(from: simd_normalize(acc), to: SIMD3(0, 1, 0))
            lpGyro = gyro
            fastGyro = gyro
            lastTick = tick
            initialized = true
            return
        }
        guard tick != lastTick else { return }   // the glasses resend the last sample when idle
        var dt = Double(tick &- lastTick) * 1e-4
        lastTick = tick
        if dt <= 0 || dt > 0.05 { dt = 0.002 }

        // Gyro bias (what the gyro reads when not turning). Uncorrected, it turns the view slowly, mostly
        // to one side. 1) Measure it in the first still half-second. 2) If there's none (worn from the start),
        // keep last launch's value. 3) Whenever the head rests, keep pulling it toward the resting reading.
        let deg = Double.pi / 180
        if Self.skipStartupCalibration { calibrated = true }
        if !calibrated {
            calibSum += gyro; calibSq += gyro * gyro; calibN += 1; calibTime += dt
            if calibN >= 250 {
                let mean = calibSum / Double(calibN)
                let sd = (calibSq / Double(calibN) - mean * mean).max()
                if sd < pow(1.5 * deg, 2) { bias = mean; calibrated = true; lastSave = .distantPast; saveBias() }
                if calibTime > 5 { calibrated = true }   // never still: the saved value stays in use
                calibSum = .zero; calibSq = .zero; calibN = 0
            }
        }
        fastGyro += (gyro - fastGyro) * min(dt / 0.05, 1)
        lpGyro += (gyro - lpGyro) * min(dt / 1.0, 1)
        // Resting = no real head motion (smoothed readings agree) and close to the current bias.
        let resting = simd_length(fastGyro - lpGyro) < 1.5 * deg && simd_length(lpGyro - bias) < 1.0 * deg
        stillTime = resting ? stillTime + dt : 0
        if stillTime > 1.0 {
            bias += (lpGyro - bias) * min(dt / 4, 1)
            saveBias()
        }

        var w = gyro - bias
        let an = simd_length(acc)
        if an > 7, an < 12.5 {
            let measuredUp = acc / an
            let estimatedUp = q.inverse.act(SIMD3(0, 1, 0))
            let gain = 0.8 / (1 + simd_length(w) / 2)   // trust gravity less during fast turns
            w += gain * simd_cross(measuredUp, estimatedUp)
        }
        let angle = simd_length(w) * dt
        if angle > 1e-12 { q = simd_normalize(q * simd_quatd(angle: angle, axis: w / simd_length(w))) }
    }
}
