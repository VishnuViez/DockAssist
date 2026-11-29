import Accelerate
import AppKit
import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

// MARK: Core Audio devices

/// Output and input devices, the default ones, microphone volume and mute.
public enum AudioDevices {
    public struct Device: Equatable { public var id: AudioDeviceID; public var name: String; public var uid: String }

    static func address(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    public static func all() -> [AudioDeviceID] {
        var a = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func string(_ id: AudioDeviceID, _ sel: AudioObjectPropertySelector) -> String {
        var a = address(sel)
        var v: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr, let v else { return "" }
        return v.takeRetainedValue() as String
    }

    static func channels(_ id: AudioDeviceID, input: Bool) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let buf = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { buf.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, buf) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(buf.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    public static func devices(input: Bool) -> [Device] {
        all().filter { channels($0, input: input) > 0 }.map {
            Device(id: $0, name: string($0, kAudioObjectPropertyName), uid: string($0, kAudioDevicePropertyDeviceUID))
        }.filter { !$0.name.isEmpty && !$0.uid.hasPrefix("CADefaultDeviceAggregate") }
    }

    public static func defaultDevice(input: Bool) -> AudioDeviceID {
        var a = address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return id
    }

    @discardableResult
    public static func setDefault(uid: String, input: Bool) -> Bool {
        guard let d = devices(input: input).first(where: { $0.uid == uid }) else { return false }
        var id = d.id
        var a = address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
        let ok = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil,
                                            UInt32(MemoryLayout<AudioDeviceID>.size), &id) == noErr
        if ok, !input {
            // Alerts follow the output too.
            var sa = address(kAudioHardwarePropertyDefaultSystemOutputDevice)
            AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &sa, 0, nil,
                                       UInt32(MemoryLayout<AudioDeviceID>.size), &id)
        }
        return ok
    }

    /// Input volume (0–1) and mute of the default microphone.
    public static func mic() -> (level: Double?, muted: Bool)? {
        let id = defaultDevice(input: true)
        guard id != 0 else { return nil }
        var level: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var a = address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput)
        let hasLevel = AudioObjectGetPropertyData(id, &a, 0, nil, &size, &level) == noErr
        var muted: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)
        let hasMute = AudioObjectGetPropertyData(id, &a, 0, nil, &size, &muted) == noErr
        return (hasLevel ? Double(level) : nil, hasMute ? muted != 0 : (hasLevel && level == 0))
    }

    @discardableResult
    public static func setMic(level: Double) -> Bool {
        let id = defaultDevice(input: true)
        var v = Float32(min(1, max(0, level)))
        var a = address(kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput)
        if AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr { return true }
        // Some microphones expose volume per channel only.
        var ok = false
        for ch in 1...2 {
            a.mElement = AudioObjectPropertyElement(ch)
            ok = AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr || ok
        }
        return ok
    }

    /// Mutes the microphone; for devices without a mute control the volume goes to zero and back.
    private static var savedMicLevel: Double?

    @discardableResult
    public static func setMic(muted: Bool) -> Bool {
        let id = defaultDevice(input: true)
        var m: UInt32 = muted ? 1 : 0
        var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)
        if AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m) == noErr { return true }
        if muted {
            savedMicLevel = mic()?.level ?? savedMicLevel
            return setMic(level: 0)
        }
        return setMic(level: savedMicLevel ?? 0.75)
    }
}

/// Topic `audio`: devices, defaults, microphone. Target `audio`: output, input, micMute, micLevel, ptt, emergency,
/// unmute, profile, saveProfile.
public final class AudioService: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "audio"
    public let target = "audio"
    private let profilesURL: URL
    private var mutedByEmergency = false
    private var micWasOnBeforeEmergency = false

    struct Profile: Codable { var name: String; var output: String?; var input: String?; var volume: Double?; var mic: Double? }

    init(profilesURL: URL) { self.profilesURL = profilesURL }
    public func interval(_ topic: String) -> TimeInterval { 2 }

    private var profiles: [Profile] {
        get { (try? Data(contentsOf: profilesURL)).flatMap { try? JSONDecoder().decode([Profile].self, from: $0) } ?? [] }
        set { try? JSONEncoder().encode(newValue).write(to: profilesURL, options: .atomic) }
    }

    public func sample(_ topic: String) async -> JSONValue? {
        let outs = AudioDevices.devices(input: false), ins = AudioDevices.devices(input: true)
        let dOut = AudioDevices.defaultDevice(input: false), dIn = AudioDevices.defaultDevice(input: true)
        let mic = AudioDevices.mic()
        let vol = SystemVolume.read()
        func list(_ l: [AudioDevices.Device]) -> JSONValue { .array(l.map { ["uid": .string($0.uid), "name": .string($0.name)] }) }
        return ["outputs": list(outs), "inputs": list(ins),
                "output": (outs.first { $0.id == dOut }?.uid).json,
                "input": (ins.first { $0.id == dIn }?.uid).json,
                "micLevel": mic?.level.json ?? .null, "micMuted": .bool(mic?.muted ?? false),
                "micInUse": .bool(OnAirService.micInUse()),
                "volume": vol.map { .number($0.level) } ?? .null, "muted": .bool(vol?.muted ?? false),
                "emergency": .bool(mutedByEmergency),
                "profiles": .array(profiles.map { .string($0.name) })]
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        switch op {
        case "output", "input":
            guard let uid = args["uid"] else { return .failure("No device.") }
            return AudioDevices.setDefault(uid: uid, input: op == "input") ? .success() : .failure("That device is gone.")
        case "micMute":
            let m = args["muted"].map { $0 == "1" } ?? !(AudioDevices.mic()?.muted ?? false)
            return AudioDevices.setMic(muted: m) ? .success(m ? "Microphone off" : "Microphone on")
                : .failure("This microphone can't be muted.")
        case "micLevel":
            guard let l = Double(args["level"] ?? "") else { return .failure("No level.") }
            return AudioDevices.setMic(level: l) ? .success() : .failure("This microphone has no volume control.")
        case "ptt":
            // Push to talk: the microphone is on only while the button is held.
            return AudioDevices.setMic(muted: args["down"] != "1") ? .success() : .failure("This microphone can't be muted.")
        case "emergency":
            micWasOnBeforeEmergency = !(AudioDevices.mic()?.muted ?? true)
            _ = SystemVolume.set(muted: true)
            _ = AudioDevices.setMic(muted: true)
            mutedByEmergency = true
            return .success("Everything muted")
        case "unmute":
            if micWasOnBeforeEmergency { _ = AudioDevices.setMic(muted: false) }
            mutedByEmergency = false
            return .success("Microphone back on")
        case "profile":
            guard let p = profiles.first(where: { $0.name == args["name"] }) else { return .failure("No such profile.") }
            if let o = p.output { AudioDevices.setDefault(uid: o, input: false) }
            if let i = p.input { AudioDevices.setDefault(uid: i, input: true) }
            if let v = p.volume { _ = SystemVolume.set(level: v) }
            if let m = p.mic { AudioDevices.setMic(level: m) }
            return .success("Profile “\(p.name)”")
        case "saveProfile":
            guard let n = args["name"]?.trimmingCharacters(in: .whitespaces), !n.isEmpty, n.count < 40 else {
                return .failure("Give the profile a name.")
            }
            let outs = AudioDevices.devices(input: false), ins = AudioDevices.devices(input: true)
            let p = Profile(name: n, output: outs.first { $0.id == AudioDevices.defaultDevice(input: false) }?.uid,
                            input: ins.first { $0.id == AudioDevices.defaultDevice(input: true) }?.uid,
                            volume: SystemVolume.read()?.level, mic: AudioDevices.mic()?.level)
            var all = profiles.filter { $0.name != n }
            all.append(p)
            profiles = all
            return .success("Saved “\(n)”")
        case "deleteProfile":
            profiles = profiles.filter { $0.name != args["name"] }
            return .success()
        default:
            return .failure("Unknown audio action.")
        }
    }
}

// MARK: Radio

/// Internet radio played by the Mac. Stations: a built-in list plus the Mac's own (Settings › Radio).
public final class RadioService: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "radio"
    public let target = "radio"
    private let settings: () -> AgentSettings
    private var player: AVPlayer?
    private var current: String?
    private var volume: Float = 0.8

    static let builtIn: [(String, String)] = [
        ("SomaFM Groove Salad", "https://ice1.somafm.com/groovesalad-128-mp3"),
        ("SomaFM Drone Zone", "https://ice1.somafm.com/dronezone-128-mp3"),
        ("SomaFM Lush", "https://ice1.somafm.com/lush-128-mp3"),
        ("SomaFM Deep Space One", "https://ice1.somafm.com/deepspaceone-128-mp3"),
        ("SomaFM Secret Agent", "https://ice1.somafm.com/secretagent-128-mp3"),
        ("Radio Paradise", "https://stream.radioparadise.com/mp3-128"),
        ("Radio Paradise Mellow", "https://stream.radioparadise.com/mellow-128"),
        ("KEXP Seattle", "https://kexp-mp3-128.streamguys1.com/kexp128.mp3"),
    ]

    init(settings: @escaping () -> AgentSettings) { self.settings = settings }
    public func interval(_ topic: String) -> TimeInterval { 2 }

    var stations: [(id: String, name: String, url: String)] {
        let custom = settingLines(settings().stations).compactMap { p -> (String, String)? in
            p.count >= 2 && (p[1].hasPrefix("http://") || p[1].hasPrefix("https://")) ? (p[0], p[1]) : nil
        }
        return (custom + Self.builtIn).map { (String(sha256Hex(Data($0.1.utf8)).prefix(10)), $0.0, $0.1) }
    }

    public func sample(_ topic: String) async -> JSONValue? {
        let playing = await MainActor.run { player?.timeControlStatus }
        let title = await MainActor.run { () -> String? in
            (player?.currentItem?.timedMetadata ?? []).first { $0.commonKey == .commonKeyTitle }?.stringValue
        }
        return ["stations": .array(stations.map { ["id": .string($0.id), "name": .string($0.name)] }),
                "current": current.json, "title": title.json, "volume": .number(Double(volume)),
                "state": .string(current == nil ? "stopped" : playing == .playing ? "playing" : "loading")]
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        switch op {
        case "play":
            guard let st = stations.first(where: { $0.id == args["id"] }), let url = URL(string: st.url) else {
                return .failure("Unknown station.")
            }
            await MainActor.run {
                player?.pause()
                let p = AVPlayer(url: url)
                p.volume = volume
                p.play()
                player = p
            }
            current = st.id
            return .success("Playing \(st.name)")
        case "stop":
            stopPlayback()
            return .success()
        case "volume":
            volume = Float(min(1, max(0, Double(args["level"] ?? "") ?? 0.8)))
            await MainActor.run { player?.volume = volume }
            return .success()
        default:
            return .failure("Unknown radio action.")
        }
    }

    func stopPlayback() {
        let p = player
        DispatchQueue.main.async { p?.pause() }
        player = nil
        current = nil
    }
}

// MARK: Soundboard

/// Audio files in Application Support/DockAssist/sounds, played on the Mac.
public final class SoundService: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "sounds"
    public let target = "sounds"
    let folder: URL
    private var playing: [NSSound] = []

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    public func interval(_ topic: String) -> TimeInterval { 20 }

    var files: [URL] {
        let ok = Set(["mp3", "wav", "aiff", "aif", "m4a", "caf", "aac"])
        return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { ok.contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public func sample(_ topic: String) async -> JSONValue? {
        ["sounds": .array(files.map { ["id": .string($0.lastPathComponent),
                                       "name": .string($0.deletingPathExtension().lastPathComponent)] }),
         "folder": .string(folder.path)]
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        switch op {
        case "play":
            guard let f = files.first(where: { $0.lastPathComponent == args["id"] }) else { return .failure("No such sound.") }
            return await play(f)
        case "stop":
            await MainActor.run { playing.forEach { $0.stop() }; playing.removeAll() }
            return .success()
        default:
            return .failure("Unknown sound action.")
        }
    }

    func play(_ f: URL) async -> ActionResult {
        await MainActor.run {
            guard let s = NSSound(contentsOf: f, byReference: true) else { return .failure("Can't play \(f.lastPathComponent).") }
            playing.removeAll { !$0.isPlaying }
            playing.append(s)
            s.play()
            return .success()
        }
    }
}

// MARK: Spectrum

/// A live spectrum of what the Mac is playing, through a Core Audio process tap on all output (macOS 14.2+, asks
/// for the "System Audio Recording" permission). Topic `spectrum`: `{bands: [0–1 × 32]}` about 15 times a second.
public final class SpectrumService: DataProvider, @unchecked Sendable {
    public let name = "spectrum"
    weak var hub: Hub?
    private var tapID = AudioObjectID(0)
    private var aggregateID = AudioObjectID(0)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "dockassist.spectrum")
    private var samples: [Float] = []
    private var running = false
    private var lastPush = Date.distantPast
    private var smoothed = [Float](repeating: 0, count: 32)
    private var failure: String?
    private let fftSize = 2048
    private lazy var fft = vDSP.FFT(log2n: vDSP_Length(log2(Double(fftSize))), radix: .radix2, ofType: DSPSplitComplex.self)
    private var sampleRate: Double = 48000

    public func interval(_ topic: String) -> TimeInterval { 0 }
    public func sample(_ topic: String) async -> JSONValue? {
        failure.map { ["error": .string($0)] } ?? ["bands": .array(smoothed.map { .number(Double($0)) })]
    }

    public func wanted(_ topics: Set<String>) {
        queue.async { [self] in topics.isEmpty ? stop() : start() }
    }

    private func start() {
        guard !running else { return }
        guard #available(macOS 14.2, *) else { failure = "The spectrum needs macOS 14.2 or later."; return }
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.uuid = UUID()
        desc.muteBehavior = .unmuted
        desc.isPrivate = true
        var tap = AudioObjectID(0)
        guard AudioHardwareCreateProcessTap(desc, &tap) == noErr else {
            failure = "Allow DockAssist to record system audio (System Settings › Privacy & Security › Screen & System Audio Recording)."
            return
        }
        tapID = tap
        let outUID = AudioDevices.string(AudioDevices.defaultDevice(input: false), kAudioDevicePropertyDeviceUID)
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "DockAssist Spectrum", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outUID, kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        var aggID = AudioObjectID(0)
        guard AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID) == noErr else {
            AudioHardwareDestroyProcessTap(tapID); tapID = 0
            failure = "Couldn't listen to the Mac's audio."
            return
        }
        aggregateID = aggID
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        var a = AudioDevices.address(kAudioDevicePropertyNominalSampleRate)
        if AudioObjectGetPropertyData(aggID, &a, 0, nil, &size, &rate) == noErr, rate > 0 { sampleRate = rate }
        var pid: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&pid, aggID, queue) { [weak self] _, input, _, _, _ in
            self?.consume(input)
        }
        guard status == noErr, let pid else { stop(); failure = "Couldn't listen to the Mac's audio."; return }
        procID = pid
        AudioDeviceStart(aggID, pid)
        running = true
        failure = nil
    }

    private func stop() {
        if let procID { AudioDeviceStop(aggregateID, procID); AudioDeviceDestroyIOProcID(aggregateID, procID) }
        procID = nil
        if aggregateID != 0 { AudioHardwareDestroyAggregateDevice(aggregateID); aggregateID = 0 }
        if tapID != 0, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
        tapID = 0
        running = false
    }

    private func consume(_ input: UnsafePointer<AudioBufferList>) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let buf = list.first, let data = buf.mData else { return }
        let ch = max(1, Int(buf.mNumberChannels))
        let n = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
        let f = data.assumingMemoryBound(to: Float.self)
        for i in stride(from: 0, to: n, by: ch) { samples.append(f[i]) }
        guard samples.count >= fftSize else { return }
        let frame = Array(samples.suffix(fftSize))
        samples.removeAll(keepingCapacity: true)
        guard Date().timeIntervalSince(lastPush) > 0.066 else { return }
        lastPush = Date()
        analyse(frame)
    }

    private func analyse(_ frame: [Float]) {
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: fftSize, isHalfWindow: false)
        let x = vDSP.multiply(frame, window)
        var re = [Float](repeating: 0, count: fftSize / 2), im = [Float](repeating: 0, count: fftSize / 2)
        var mags = [Float](repeating: 0, count: fftSize / 2)
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                x.withUnsafeBufferPointer { xp in
                    xp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(fftSize / 2))
                    }
                }
                fft?.forward(input: split, output: &split)
                vDSP.absolute(split, result: &mags)
            }
        }
        // 32 log-spaced bands from 40 Hz to 16 kHz, in dB mapped to 0–1.
        let binHz = sampleRate / Double(fftSize)
        var bands = [Float](repeating: 0, count: 32)
        for b in 0..<32 {
            let lo = 40 * pow(400.0, Double(b) / 32), hi = 40 * pow(400.0, Double(b + 1) / 32)
            let i0 = max(1, Int(lo / binHz)), i1 = max(i0 + 1, min(mags.count, Int(hi / binHz)))
            let peak = mags[i0..<i1].max() ?? 0
            let db = 20 * log10(max(peak / Float(fftSize), 1e-7))
            bands[b] = min(1, max(0, (db + 70) / 60))
        }
        for i in 0..<32 { smoothed[i] = bands[i] > smoothed[i] ? bands[i] : smoothed[i] * 0.75 + bands[i] * 0.25 }
        hub?.push(name, ["bands": .array(smoothed.map { .number((Double($0) * 100).rounded() / 100) })])
    }
}
