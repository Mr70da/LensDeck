import CoreAudio
import Foundation

/// The glasses play sound over their video cable (DisplayPort audio). When they switch to 3D,
/// macOS re-creates that audio device with a new ID and moves the Mac's output to its own speakers.
/// This finds the glasses' current audio device so the player can keep sending sound to it.
enum AudioRouting {
    struct Device { let id: AudioObjectID; let uid: String; let name: String; let builtIn: Bool }

    /// Output devices only (anything with output channels).
    static func outputDevices() -> [Device] {
        var a = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasOutput(id), let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            var transport: UInt32 = 0
            var ta = address(kAudioDevicePropertyTransportType)
            var tsize = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(id, &ta, 0, nil, &tsize, &transport)
            return Device(id: id, uid: uid, name: name, builtIn: transport == kAudioDeviceTransportTypeBuiltIn)
        }
    }

    static func defaultOutput() -> Device? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr
        else { return nil }
        return outputDevices().first { $0.id == id }
    }

    /// The glasses' audio device: named like the glasses' screen (e.g. "SmartGlasses").
    static func glassesDevice(screenName: String?) -> Device? {
        let names = [screenName, "SmartGlasses", "RayNeo"].compactMap { $0?.lowercased() }
        return outputDevices().first { d in names.contains { d.name.lowercased().contains($0) } }
    }

    static func setDefaultOutput(_ id: AudioObjectID) {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        var dev = id
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil,
                                   UInt32(MemoryLayout<AudioObjectID>.size), &dev)
    }

    /// Calls `handler` on the main queue whenever devices come and go or the default output changes.
    static func observeChanges(_ handler: @escaping () -> Void) {
        for sel in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var a = address(sel)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { _, _ in handler() }
        }
    }

    // MARK: helpers

    private static func address(_ sel: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func hasOutput(_ id: AudioObjectID) -> Bool {
        var a = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr && size > 0
    }

    private static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = address(sel)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }
}
