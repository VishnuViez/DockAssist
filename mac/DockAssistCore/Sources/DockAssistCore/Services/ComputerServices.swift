import AppKit
import ApplicationServices
import CoreAudio
import CoreMediaIO
import EventKit
import Foundation
import ImageIO
import IOKit.ps

// MARK: Docker / Podman

/// Containers from `docker ps -a` (or Podman). Start/stop/restart only when the Mac allows it.
public final class DockerService: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "docker"
    public let target = "docker"
    private let settings: () -> AgentSettings
    init(settings: @escaping () -> AgentSettings) { self.settings = settings }
    public func interval(_ topic: String) -> TimeInterval { 5 }

    private var cli: String? { ToolLocator.find("docker") ?? ToolLocator.find("podman") }

    public func sample(_ topic: String) async -> JSONValue? {
        guard let cli else { return ["error": "Neither Docker nor Podman is installed on the Mac."] }
        guard let r = await runTool(cli, ["ps", "-a", "--format", "{{json .}}"], timeout: 10), r.status == 0 else {
            return ["error": .string("\(URL(fileURLWithPath: cli).lastPathComponent) isn't running.")]
        }
        let list: [JSONValue] = String(decoding: r.out, as: UTF8.self).split(separator: "\n").compactMap { line in
            guard let v = JSONValue.parse(Data(line.utf8)) else { return nil }
            let state = (v["State"]?.string ?? "").lowercased()
            return ["id": v["ID"] ?? v["Id"] ?? .null, "name": v["Names"] ?? .null, "image": v["Image"] ?? .null,
                    "state": .string(state), "status": v["Status"] ?? .null]
        }
        return ["engine": .string(URL(fileURLWithPath: cli).lastPathComponent), "containers": .array(list),
                "control": .bool(settings().allowDocker)]
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        guard settings().allowDocker else { return .failure("Container control is turned off on the Mac.") }
        guard ["start", "stop", "restart"].contains(op), let id = args["id"],
              id.range(of: "^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$", options: .regularExpression) != nil,
              let cli else { return .failure("Unknown container action.") }
        guard let r = await runTool(cli, [op, id], timeout: 60) else { return .failure("\(op) timed out.") }
        return r.status == 0 ? .success("\(op.capitalized)ed \(id)") : .failure(String(decoding: r.err, as: UTF8.self))
    }
}

// MARK: Steam

/// Installed Steam games from Steam's own files; covers are served as blobs `steam-<appid>`.
public final class SteamService: DataProvider, ActionTarget, BlobSource, @unchecked Sendable {
    public let name = "steam"
    public let target = "steam"
    public let blobPrefix = "steam-"
    private let settings: () -> AgentSettings
    let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Steam")
    private var installed: [String: String] = [:]

    init(settings: @escaping () -> AgentSettings) { self.settings = settings }
    public func interval(_ topic: String) -> TimeInterval { 5 }

    public func sample(_ topic: String) async -> JSONValue? {
        guard FileManager.default.fileExists(atPath: root.path) else { return ["error": "Steam isn't installed."] }
        var games: [(id: String, name: String, last: Double, size: Double, updating: Bool)] = []
        let lastPlayed = Self.lastPlayed(root)
        for lib in Self.libraryFolders(root) {
            let apps = lib.appendingPathComponent("steamapps")
            for f in (try? FileManager.default.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil)) ?? []
            where f.lastPathComponent.hasPrefix("appmanifest_") {
                guard let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
                let v = VDF.flat(text)
                guard let id = v["appid"], let name = v["name"] else { continue }
                if Self.tools.contains(where: { name.localizedCaseInsensitiveContains($0) }) { continue }
                let flags = Int(v["StateFlags"] ?? "4") ?? 4
                games.append((id, name, lastPlayed[id] ?? Double(v["LastPlayed"] ?? "0") ?? 0,
                              Double(v["SizeOnDisk"] ?? "0") ?? 0, flags & 4 == 0))
            }
        }
        installed = Dictionary(games.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let running = Self.runningApp(root)
        games.sort { $0.last > $1.last }
        return ["running": running.json,
                "launch": .bool(settings().allowSteamLaunch),
                "games": .array(games.prefix(60).map { g in
                    ["id": .string(g.id), "name": .string(g.name), "last": .number(g.last * 1000),
                     "size": .number(g.size), "updating": .bool(g.updating)]
                })]
    }

    static let tools = ["Proton", "Steamworks Common", "Steam Linux Runtime", "SteamVR"]

    static func libraryFolders(_ root: URL) -> [URL] {
        var out = [root]
        if let t = try? String(contentsOf: root.appendingPathComponent("steamapps/libraryfolders.vdf"), encoding: .utf8) {
            for line in t.split(separator: "\n") where line.contains("\"path\"") {
                let parts = line.split(separator: "\"")
                if parts.count >= 4 { out.append(URL(fileURLWithPath: String(parts[3]))) }
            }
        }
        return Array(Set(out.map(\.standardizedFileURL)))
    }

    static func lastPlayed(_ root: URL) -> [String: Double] {
        var out: [String: Double] = [:]
        let users = root.appendingPathComponent("userdata")
        for u in (try? FileManager.default.contentsOfDirectory(at: users, includingPropertiesForKeys: nil)) ?? [] {
            guard let t = try? String(contentsOf: u.appendingPathComponent("config/localconfig.vdf"), encoding: .utf8)
            else { continue }
            // Within "apps": "<appid>" { ... "LastPlayed" "<unix>" ... }
            var current: String?
            for raw in t.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces)
                let q = line.split(separator: "\"").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                if q.count == 1, Int(q[0]) != nil { current = q[0] }
                if q.count == 2, q[0] == "LastPlayed", let id = current, let v = Double(q[1]) { out[id] = max(out[id] ?? 0, v) }
            }
        }
        return out
    }

    static func runningApp(_ root: URL) -> String? {
        guard let t = try? String(contentsOf: root.appendingPathComponent("registry.vdf"), encoding: .utf8) else { return nil }
        let v = VDF.flat(t)
        guard let id = v["RunningAppID"], id != "0" else { return nil }
        return id
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        guard op == "launch", let id = args["id"], id.allSatisfy(\.isNumber) else { return .failure("Unknown Steam action.") }
        guard settings().allowSteamLaunch else { return .failure("Starting games from the phone is turned off on the Mac.") }
        if installed.isEmpty { _ = await sample("steam") }
        guard let name = installed[id] else { return .failure("That game isn't installed.") }
        guard let url = URL(string: "steam://rungameid/\(id)") else { return .failure("Bad game id.") }
        let ok = await MainActor.run { NSWorkspace.shared.open(url) }
        return ok ? .success("Starting \(name)") : .failure("Steam didn't open.")
    }

    public func blob(_ id: String) async -> ArtworkMsg? {
        let app = String(id.dropFirst(blobPrefix.count))
        guard app.allSatisfy(\.isNumber) else { return nil }
        let cache = root.appendingPathComponent("appcache/librarycache")
        let fm = FileManager.default
        var candidates = [cache.appendingPathComponent("\(app)_library_600x900.jpg"),
                          cache.appendingPathComponent("\(app)/library_600x900.jpg"),
                          cache.appendingPathComponent("\(app)_header.jpg"), cache.appendingPathComponent("\(app)/header.jpg")]
        // Newer clients nest covers one folder deeper.
        for sub in (try? fm.contentsOfDirectory(at: cache.appendingPathComponent(app), includingPropertiesForKeys: nil)) ?? [] {
            candidates.append(sub.appendingPathComponent("library_600x900.jpg"))
            candidates.append(sub.appendingPathComponent("header.jpg"))
        }
        guard let f = candidates.first(where: { fm.fileExists(atPath: $0.path) }),
              let jpeg = Thumbnail.jpeg(f, maxPixel: 360) else { return nil }
        return ArtworkMsg(id: id, mime: "image/jpeg", data: jpeg.base64EncodedString())
    }
}

/// Just enough of Valve's KeyValues format: every `"key" "value"` pair, flattened (first one wins).
enum VDF {
    static func flat(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(separator: "\n") {
            let q = raw.split(separator: "\"", omittingEmptySubsequences: false).map(String.init)
            if q.count >= 5, out[q[1]] == nil { out[q[1]] = q[3] }
        }
        return out
    }
}

enum Thumbnail {
    /// Downscaled JPEG of any image file.
    static func jpeg(_ url: URL, maxPixel: Int, quality: Double = 0.8) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return jpeg(src, maxPixel: maxPixel, quality: quality)
    }

    static func jpeg(data: Data, maxPixel: Int, quality: Double = 0.8) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return jpeg(src, maxPixel: maxPixel, quality: quality)
    }

    private static func jpeg(_ src: CGImageSource, maxPixel: Int, quality: Double) -> Data? {
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }
}

// MARK: Command widget

/// `command:<key id>@<seconds>`: runs a shell deck key and returns its output. The command lives in the Mac's
/// deck, so the phone can only pick which key to show.
final class CommandProvider: DataProvider, @unchecked Sendable {
    let name = "command"
    unowned let hub: Hub
    init(hub: Hub) { self.hub = hub }

    private func parse(_ topic: String) -> (id: String, every: TimeInterval) {
        let arg = topicArgument(topic) ?? ""
        let parts = arg.split(separator: "@", maxSplits: 1).map(String.init)
        return (parts.first ?? "", max(2, Double(parts.count > 1 ? parts[1] : "30") ?? 30))
    }

    func interval(_ topic: String) -> TimeInterval { parse(topic).every }

    func sample(_ topic: String) async -> JSONValue? {
        let (id, _) = parse(topic)
        guard let item = hub.deck.value.items.first(where: { $0.id == id }) else {
            return ["error": "Pick a shell key from the Mac's Control Deck in this widget's options."]
        }
        guard item.action.type == .shell else { return ["error": .string("“\(item.label)” isn't a shell command key.")] }
        let start = Date()
        let r = await hub.runner.run(item.action)
        return ["label": .string(item.label), "ok": .bool(r.ok), "output": .string(r.output ?? r.error ?? ""),
                "ms": .number(Date().timeIntervalSince(start) * 1000), "at": .number(Double(nowMs()))]
    }
}

// MARK: App console

/// `frontapp`: the app in front and the deck keys set for it in Settings › App console.
final class AppConsoleProvider: DataProvider, @unchecked Sendable {
    let name = "frontapp"
    unowned let hub: Hub
    init(hub: Hub) { self.hub = hub }
    func interval(_ topic: String) -> TimeInterval { 1 }

    func sample(_ topic: String) async -> JSONValue? {
        let app = await MainActor.run { NSWorkspace.shared.frontmostApplication }
        let bundle = app?.bundleIdentifier ?? ""
        let profiles = hub.settings.value.appProfiles
        let keys = profiles[bundle] ?? profiles[app?.localizedName ?? ""] ?? profiles["*"] ?? []
        return ["bundle": .string(bundle), "name": .string(app?.localizedName ?? ""),
                "keys": .array(keys.map(JSONValue.string)), "profiled": .bool(profiles[bundle] != nil)]
    }
}

// MARK: Device batteries

/// Bluetooth mice, keyboards, trackpads (IORegistry) and AirPods-style headphones (system_profiler).
final class BatteriesProvider: DataProvider, @unchecked Sendable {
    let name = "batteries"
    func interval(_ topic: String) -> TimeInterval { 60 }

    func sample(_ topic: String) async -> JSONValue? {
        var out: [JSONValue] = []
        var seen = Set<String>()
        // HID peripherals publish BatteryPercent on their IORegistry entries.
        var it: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it) == KERN_SUCCESS {
            var e = IOIteratorNext(it)
            while e != 0 {
                if let pct = IORegistryEntryCreateCFProperty(e, "BatteryPercent" as CFString, nil, 0)?.takeRetainedValue() as? Int,
                   let product = IORegistryEntryCreateCFProperty(e, "Product" as CFString, nil, 0)?.takeRetainedValue() as? String,
                   seen.insert(product).inserted {
                    out.append(["name": .string(product), "pct": .number(Double(pct)), "kind": .string(Self.kind(product))])
                }
                IOObjectRelease(e)
                e = IOIteratorNext(it)
            }
            IOObjectRelease(it)
        }
        if let r = await runTool("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"], timeout: 20), r.status == 0,
           let v = JSONValue.parse(r.out) {
            for section in v["SPBluetoothDataType"]?.array ?? [] {
                for dev in section["device_connected"]?.array ?? [] {
                    for (name, info) in dev.object ?? [:] where !seen.contains(name) {
                        let levels = ["device_batteryLevelLeft", "device_batteryLevelRight", "device_batteryLevelCase",
                                      "device_batteryLevelMain", "device_batteryLevel"]
                        let parts: [(String, Double)] = levels.compactMap { k in
                            guard let s = info[k]?.string, let n = Double(s.replacingOccurrences(of: "%", with: "")) else { return nil }
                            return (k.replacingOccurrences(of: "device_batteryLevel", with: ""), n)
                        }
                        guard !parts.isEmpty else { continue }
                        seen.insert(name)
                        let main = parts.filter { $0.0 != "Case" }.map(\.1).min() ?? parts[0].1
                        out.append(["name": .string(name), "pct": .number(main), "kind": .string(Self.kind(name)),
                                    "parts": .object(Dictionary(parts.map { ($0.0.isEmpty ? "Main" : $0.0, JSONValue.number($0.1)) },
                                                                uniquingKeysWith: { a, _ in a }))])
                    }
                }
            }
        }
        return ["devices": .array(out)]
    }

    static func kind(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("mouse") { return "mouse" }
        if n.contains("keyboard") { return "keyboard" }
        if n.contains("trackpad") { return "trackpad" }
        if n.contains("airpods") || n.contains("beats") || n.contains("headphone") || n.contains("buds") { return "headphones" }
        if n.contains("controller") || n.contains("pad") { return "gamepad" }
        return "device"
    }
}

// MARK: On air

/// Microphone in use, camera in use, OBS live/recording. Topic `onair`.
public final class OnAirService: DataProvider, @unchecked Sendable {
    public let name = "onair"
    let obs: OBSService
    init(obs: OBSService) { self.obs = obs }
    public func interval(_ topic: String) -> TimeInterval { 2 }

    public func sample(_ topic: String) async -> JSONValue? {
        let mic = Self.micInUse(), cam = Self.cameraInUse()
        let o = obs.status
        let meeting = Self.meetingApp()
        return ["mic": .bool(mic), "camera": .bool(cam), "streaming": .bool(o.streaming), "recording": .bool(o.recording),
                "meeting": meeting.json, "live": .bool(mic || cam || o.streaming || o.recording)]
    }

    public static func micInUse() -> Bool {
        var dev = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev) == noErr,
              dev != 0 else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        a.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        return AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &running) == noErr && running != 0
    }

    public static func cameraInUse() -> Bool {
        var a = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                          mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                          mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &a, 0, nil, &size) == 0, size > 0 else {
            return false
        }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &a, 0, nil, size, &used, &ids) == 0 else {
            return false
        }
        for id in ids {
            var r = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                              mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                                              mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var on: UInt32 = 0
            var got: UInt32 = 0
            if CMIOObjectGetPropertyData(id, &r, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &on) == 0, on != 0 { return true }
        }
        return false
    }

    /// The meeting app that is running (Zoom, Teams, Webex, FaceTime), if any.
    static func meetingApp() -> String? {
        let names = runningProcessNames()
        if names.contains("CptHost") || names.contains("aomhost") { return "Zoom" }
        if names.contains("MSTeams") || names.contains("Microsoft Teams") { return "Teams" }
        if names.contains("Webex") { return "Webex" }
        if names.contains("FaceTime") { return "FaceTime" }
        return nil
    }
}

// MARK: Battery care

/// The Mac's battery health, and keeping the phone's battery between two levels by running the Mac-side keys that
/// switch its power (a smart plug, a USB hub port). The phone reports its level with `act care report`.
public final class BatteryCareService: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "chargecare"
    public let target = "care"
    unowned let hub: Hub
    private var phones: [String: (pct: Int, charging: Bool, temp: Double?, at: Date)] = [:]
    private var lastSwitch: [String: String] = [:]
    init(hub: Hub) { self.hub = hub }
    public func interval(_ topic: String) -> TimeInterval { 30 }

    public func sample(_ topic: String) async -> JSONValue? {
        var mac: [String: JSONValue] = [:]
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if svc != 0 {
            func num(_ k: String) -> Double? {
                (IORegistryEntryCreateCFProperty(svc, k as CFString, nil, 0)?.takeRetainedValue() as? NSNumber)?.doubleValue
            }
            let maxCap = num("AppleRawMaxCapacity") ?? num("NominalChargeCapacity"), design = num("DesignCapacity")
            mac["cycles"] = num("CycleCount").json
            if let maxCap, let design, design > 0 { mac["health"] = .number((maxCap / design * 100).rounded()) }
            if let t = num("Temperature") { mac["temp"] = .number(t / 100) }
            mac["charging"] = .bool((num("IsCharging") ?? 0) != 0)
            mac["plugged"] = .bool((num("ExternalConnected") ?? 0) != 0)
            if let cur = num("CurrentCapacity"), let m = num("MaxCapacity"), m > 0 { mac["pct"] = .number((cur / m * 100).rounded()) }
            IOObjectRelease(svc)
        }
        let s = hub.settings.value
        let list: [JSONValue] = phones.map { id, p in
            ["id": .string(id), "pct": .number(Double(p.pct)), "charging": .bool(p.charging), "temp": p.temp.json,
             "power": lastSwitch[id].json]
        }
        return ["mac": mac.isEmpty ? .null : .object(mac), "phones": .array(list), "enabled": .bool(s.careEnabled),
                "low": .number(Double(s.careLow)), "high": .number(Double(s.careHigh))]
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        guard op == "report", let pct = Int(args["pct"] ?? "") else { return .failure("Unknown battery action.") }
        let charging = args["charging"] == "1"
        phones[device.device.id] = (pct, charging, Double(args["temp"] ?? ""), Date())
        let s = hub.settings.value
        guard s.careEnabled else { return .success() }
        var key: String?
        if pct <= s.careLow, !charging, lastSwitch[device.device.id] != "on" { key = s.careOnKey; lastSwitch[device.device.id] = "on" }
        if pct >= s.careHigh, charging, lastSwitch[device.device.id] != "off" { key = s.careOffKey; lastSwitch[device.device.id] = "off" }
        if let key, !key.isEmpty { _ = await hub.runKey(key) }
        return .success()
    }

    /// Latest phone battery reports (for rules).
    var phoneReports: [(pct: Int, temp: Double?, at: Date)] { phones.values.map { ($0.pct, $0.temp, $0.at) } }
}

// MARK: Agenda

/// Upcoming events from the Mac's calendars (iCloud, Google, Exchange accounts added to Calendar).
public final class AgendaService: DataProvider, @unchecked Sendable {
    public let name = "agenda"
    private let store = EKEventStore()
    private var asked = false
    public func interval(_ topic: String) -> TimeInterval { 60 }

    public func sample(_ topic: String) async -> JSONValue? {
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .notDetermined, !asked {
            asked = true
            _ = try? await store.requestFullAccessToEvents()
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return ["error": "Allow DockAssist to read your calendars on the Mac (System Settings › Privacy & Security › Calendars)."]
        }
        let start = Calendar.current.startOfDay(for: Date())
        guard let end = Calendar.current.date(byAdding: .day, value: 14, to: start) else { return nil }
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }.prefix(80)
        return ["events": .array(events.map { e in
            ["title": .string(e.title ?? ""), "start": .number(e.startDate.timeIntervalSince1970 * 1000),
             "end": .number(e.endDate.timeIntervalSince1970 * 1000), "allDay": .bool(e.isAllDay),
             "calendar": .string(e.calendar.title), "color": .string(Self.hex(e.calendar.cgColor)),
             "location": e.location.json, "url": (e.url?.absoluteString).json]
        })]
    }

    /// Whether an event is on right now (optionally with a title filter), for rules.
    func eventNow(matching filter: String) -> String? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let now = Date()
        let evs = store.events(matching: store.predicateForEvents(withStart: now.addingTimeInterval(-86400),
                                                                   end: now.addingTimeInterval(60), calendars: nil))
        return evs.first { !$0.isAllDay && $0.startDate <= now && $0.endDate > now &&
            (filter.isEmpty || ($0.title ?? "").range(of: filter, options: [.caseInsensitive, .regularExpression]) != nil) }?.title
    }

    static func hex(_ c: CGColor?) -> String {
        guard let c = c?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
              let comps = c.components, comps.count >= 3 else { return "#5B8DEF" }
        return String(format: "#%02X%02X%02X", Int(comps[0] * 255), Int(comps[1] * 255), Int(comps[2] * 255))
    }
}

// MARK: Typing and power

/// Dictation from the phone: text typed on the Mac as if from the keyboard. Off until allowed.
final class TypingTarget: ActionTarget, @unchecked Sendable {
    let target = "type"
    unowned let hub: Hub
    init(hub: Hub) { self.hub = hub }

    func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        guard hub.settings.value.allowTyping else { return .failure("Typing from the phone is turned off on the Mac.") }
        switch op {
        case "text":
            let text = String((args["text"] ?? "").prefix(4000))
            return await hub.runner.run(DeckAction(type: .text, text: text))
        case "key":
            let allowed = ["return", "delete", "tab", "escape", "space", "left", "right", "up", "down", "cmd+z",
                           "cmd+a", "cmd+c", "cmd+v", "cmd+x", "cmd+s", "cmd+w", "cmd+t", "cmd+shift+z", "cmd+f",
                           "pageup", "pagedown", "home", "end"]
            guard let k = args["key"], allowed.contains(k) else { return .failure("That key can't be sent.") }
            return await hub.runner.run(DeckAction(type: .keys, combo: k))
        default:
            return .failure("Unknown typing action.")
        }
    }
}

/// Sleep, restart, shut down and log out for hold-to-confirm power buttons. Off until allowed.
final class PowerTarget: ActionTarget, @unchecked Sendable {
    let target = "power"
    unowned let hub: Hub
    init(hub: Hub) { self.hub = hub }

    func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        switch op {
        case "lock", "displayOff":
            return await hub.runner.builtin(op == "lock" ? "lockScreen" : "sleepDisplay")
        case "sleep", "restart", "shutdown", "logout":
            guard hub.settings.value.allowPower else { return .failure("Power buttons are turned off on the Mac.") }
            return await hub.runner.builtin(op)
        default:
            return .failure("Unknown power action.")
        }
    }
}

// MARK: Trackpad

/// Moves the Mac's pointer from the phone's trackpad widget (needs Accessibility; off until allowed).
public final class Trackpad: @unchecked Sendable {
    private var buttonDown = false
    private let queue = DispatchQueue(label: "dockassist.trackpad")

    func handle(_ m: PointerMsg) {
        queue.async { [self] in
            guard AXIsProcessTrusted() else { return }
            let src = CGEventSource(stateID: .hidSystemState)
            let pos = CGEvent(source: nil)?.location ?? .zero
            switch m.op {
            case "move":
                let p = clamp(CGPoint(x: pos.x + (m.dx ?? 0), y: pos.y + (m.dy ?? 0)))
                let type: CGEventType = buttonDown ? .leftMouseDragged : .mouseMoved
                CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
            case "click", "double":
                let n = m.op == "double" ? 2 : 1
                for i in 1...n {
                    for t in [CGEventType.leftMouseDown, .leftMouseUp] {
                        let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: pos, mouseButton: .left)
                        e?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                        e?.post(tap: .cghidEventTap)
                    }
                }
            case "right":
                for t in [CGEventType.rightMouseDown, .rightMouseUp] {
                    CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: pos, mouseButton: .right)?.post(tap: .cghidEventTap)
                }
            case "down":
                buttonDown = true
                CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: pos, mouseButton: .left)?.post(tap: .cghidEventTap)
            case "up":
                buttonDown = false
                CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: pos, mouseButton: .left)?.post(tap: .cghidEventTap)
            case "scroll":
                CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2, wheel1: Int32(m.dy ?? 0),
                        wheel2: Int32(m.dx ?? 0), wheel3: 0)?.post(tap: .cghidEventTap)
            case "gesture":
                gesture(m.name ?? "")
            default:
                break
            }
        }
    }

    private func gesture(_ name: String) {
        let r = ActionRunner()
        Task {
            switch name {
            case "up": _ = await r.builtin("missionControl")
            case "down": _ = await r.builtin("appExpose")
            case "left": _ = await r.builtin("spaceRight")
            case "right": _ = await r.builtin("spaceLeft")
            case "spread": _ = await r.builtin("showDesktop")
            case "pinch": _ = await r.builtin("launchpad")
            default: break
            }
        }
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        var union = CGRect.null
        var n: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &n)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(n))
        CGGetActiveDisplayList(n, &ids, &n)
        for id in ids { union = union.union(CGDisplayBounds(id)) }
        if union.isNull { return p }
        return CGPoint(x: min(max(p.x, union.minX), union.maxX - 1), y: min(max(p.y, union.minY), union.maxY - 1))
    }
}
