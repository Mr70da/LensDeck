import AppKit
import IOKit
import IOKit.pwr_mgt
import IOKit.ps
import ServiceManagement

/// Keeps the Mac (and its displays) awake: no sleep, no screen saver, no lock, so the glasses stay on and the
/// phone can always reach the Mac. With the lid closed, macOS keeps running on the glasses ("closed-display
/// mode") as long as the Mac is plugged in; LensDeck then stops it from going to sleep when nobody touches it.
final class KeepAwake {
    enum Mode: Int, CaseIterable {
        case off, whileConnected, always
        var title: String {
            switch self {
            case .off: return "Off"
            case .whileConnected: return "Glasses or phone connected"
            case .always: return "Always while open"
            }
        }
    }

    private var assertion: IOPMAssertionID = 0
    private(set) var isOn = false

    /// Call whenever something changes (glasses, phone, the setting); cheap.
    func update(glasses: Bool, phone: Bool) {
        let want: Bool
        switch Mode(rawValue: Settings.keepAwake) ?? .whileConnected {
        case .off: want = false
        case .whileConnected: want = glasses || phone
        case .always: want = true
        }
        guard want != isOn else { return }
        if want {
            let reason = "LensDeck: glasses or phone controller in use" as CFString
            isOn = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                               IOPMAssertionLevel(kIOPMAssertionLevelOn), reason, &assertion) == kIOReturnSuccess
        } else {
            IOPMAssertionRelease(assertion)
            assertion = 0
            isOn = false
        }
    }

    // MARK: Closed-lid checks

    private static func rootDomain(_ key: String) -> Bool? {
        let pm = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { if pm != 0 { IOObjectRelease(pm) } }
        guard pm != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(pm, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
    }
    /// The lid is closed (nil on Macs without one).
    static var lidClosed: Bool? { rootDomain("AppleClamshellState") }
    /// Closing the lid right now would put the Mac to sleep (macOS says no when an external display and power
    /// make closed-display mode possible). Nil on Macs without a lid.
    static var lidCausesSleep: Bool? { rootDomain("AppleClamshellCausesSleep") }

    /// One line for Settings: can the lid be closed now? (On battery macOS always sleeps when the lid closes,
    /// whatever apps ask, unless "Closed lid on battery" turned off lid sleep.)
    static var closedLidStatus: String {
        guard let sleeps = lidCausesSleep else { return "This Mac has no lid" }
        if lidClosed == true { return "✅  Lid closed — running on the glasses" }
        if batteryLidMode { return "✅  Ready — the lid can be closed, on battery too" }
        if !onPower { return "⚠️  On battery, closing the lid puts the Mac to sleep: plug in power, or turn on Closed lid on battery" }
        return sleeps ? "⚠️  Closing the lid would sleep: connect the glasses first" : "✅  Ready — close the lid and keep using the glasses"
    }

    /// Battery charge in percent (nil without a battery).
    static var batteryPercent: Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return cur * 100 / max
        }
        return nil
    }

    // MARK: Closed lid on battery

    /// macOS's own "never sleep" switch (`pmset disablesleep`) is on: closing the lid doesn't sleep the Mac, even on
    /// battery. While it's on, LensDeck is what puts a closed Mac to sleep (see `guardClosedLid`).
    static var batteryLidMode: Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return out.split(separator: "\n").contains { $0.contains("SleepDisabled") && $0.split(whereSeparator: \.isWhitespace).last == "1" }
    }

    /// Turns the switch on or off; macOS asks for an administrator password. Returns an error message, or nil.
    static func setBatteryLidMode(_ on: Bool) -> String? {
        let src = "do shell script \"/usr/bin/pmset -a disablesleep \(on ? 1 : 0)\" with administrator privileges "
            + "with prompt \"LensDeck wants to \(on ? "let the Mac keep running with the lid closed on battery" : "let the Mac sleep again when the lid closes").\""
        var err: NSDictionary?
        NSAppleScript(source: src)?.executeAndReturnError(&err)
        if let err, (err[NSAppleScript.errorNumber] as? Int) != -128 { return err[NSAppleScript.errorMessage] as? String ?? "It didn't work." }
        return nil
    }

    private var lastSleepRequest = Date.distantPast
    /// With lid sleep turned off, a closed Mac must still sleep when it's not being used through the glasses:
    /// LensDeck puts it to sleep when the lid is closed and the glasses are unplugged, or the battery is nearly empty.
    func guardClosedLid(glassesConnected: Bool) {
        guard KeepAwake.lidClosed == true, Date().timeIntervalSince(lastSleepRequest) > 60, KeepAwake.batteryLidMode else { return }
        let low = !KeepAwake.onPower && (KeepAwake.batteryPercent ?? 100) <= 8
        guard !glassesConnected || low else { return }
        lastSleepRequest = Date()
        NSLog("LensDeck: lid closed and \(low ? "battery low" : "glasses unplugged") — putting the Mac to sleep")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["sleepnow"]
        try? p.run()
    }

    /// Running on the power adapter (closed-display mode needs it).
    static var onPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return true }
        return type == kIOPMACPowerKey
    }

    // MARK: Open at login

    static var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { NSLog("LensDeck: open at login: \(error)") }
        }
    }
}
