import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// Default output device volume through CoreAudio (no permission needed).
public enum SystemVolume {
    private static func defaultOutput() -> AudioObjectID? {
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        let st = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return st == noErr && id != 0 ? id : nil
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    public static func read() -> VolumeState? {
        guard let dev = defaultOutput() else { return nil }
        var level = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        let hasLevel = AudioObjectHasProperty(dev, &addr)
            && AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &level) == noErr
        var muted = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        var maddr = address(kAudioDevicePropertyMute)
        _ = AudioObjectHasProperty(dev, &maddr) && AudioObjectGetPropertyData(dev, &maddr, 0, nil, &size, &muted) == noErr
        return VolumeState(level: hasLevel ? Double(level) : 0, muted: muted != 0, device: deviceName(dev))
    }

    @discardableResult
    public static func set(level: Double) -> Bool {
        guard let dev = defaultOutput() else { return false }
        var v = Float32(min(max(level, 0), 1))
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectHasProperty(dev, &addr) else { return false }
        let ok = AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
        if ok, v > 0, read()?.muted == true { set(muted: false) }
        return ok
    }

    @discardableResult
    public static func set(muted: Bool) -> Bool {
        guard let dev = defaultOutput() else { return false }
        var m = UInt32(muted ? 1 : 0)
        var addr = address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(dev, &addr) else { return false }
        return AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m) == noErr
    }

    private static func deviceName(_ dev: AudioObjectID) -> String? {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &name) == noErr, let n = name else { return nil }
        return n.takeRetainedValue() as String
    }
}

/// Posts hardware media keys (play/pause, next, previous) — works with whichever app owns Now Playing.
/// Posting events needs the Accessibility permission.
public enum MediaKeys {
    public static let play: Int32 = 16      // NX_KEYTYPE_PLAY
    public static let next: Int32 = 17      // NX_KEYTYPE_NEXT
    public static let previous: Int32 = 18  // NX_KEYTYPE_PREVIOUS
    static let brightnessUp: Int32 = 2
    static let brightnessDown: Int32 = 3
    static let illuminationUp: Int32 = 21
    static let illuminationDown: Int32 = 22

    public static func press(_ key: Int32) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key << 16) | ((down ? 0xA : 0xB) << 8))
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                                       windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
            e?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
