import CryptoKit
import Foundation
import Network

// MARK: OBS Studio

/// obs-websocket 5 client: scenes, streaming, recording, virtual camera, audio inputs. Topic and target `obs`.
public final class OBSService: NSObject, DataProvider, ActionTarget, URLSessionWebSocketDelegate, @unchecked Sendable {
    public let name = "obs"
    public let target = "obs"
    private let settings: () -> AgentSettings
    private var task: URLSessionWebSocketTask?
    private var identified = false
    private var waiters: [String: CheckedContinuation<JSONValue?, Never>] = [:]
    private let lock = NSLock()
    private var lastError: String?
    public private(set) var status = (streaming: false, recording: false)

    init(settings: @escaping () -> AgentSettings) { self.settings = settings }
    public func interval(_ topic: String) -> TimeInterval { 2 }

    private func connect() async -> Bool {
        if identified, task?.state == .running { return true }
        let s = settings()
        guard s.obsEnabled else { lastError = "Turn on OBS in DockAssist › Settings › Integrations."; return false }
        guard let url = URL(string: s.obsURL) else { lastError = "The OBS address isn't valid."; return false }
        task?.cancel()
        identified = false
        let t = URLSession(configuration: .ephemeral).webSocketTask(with: url)
        task = t
        t.resume()
        guard let hello = try? await t.receive(), case .string(let text) = hello,
              let v = JSONValue.parse(Data(text.utf8)), v["op"]?.number == 0 else {
            lastError = "OBS isn't answering at \(s.obsURL) (Tools › WebSocket Server Settings)."
            t.cancel(); return false
        }
        var identify: [String: JSONValue] = ["rpcVersion": 1, "eventSubscriptions": 0]
        if let auth = v["d"]?["authentication"], let ch = auth["challenge"]?.string, let salt = auth["salt"]?.string {
            let secret = Data(SHA256.hash(data: Data((s.obsPassword + salt).utf8))).base64EncodedString()
            identify["authentication"] = .string(Data(SHA256.hash(data: Data((secret + ch).utf8))).base64EncodedString())
        }
        guard let d = try? JSONEncoder().encode(JSONValue.object(["op": 1, "d": .object(identify)])) else { return false }
        try? await t.send(.string(String(decoding: d, as: UTF8.self)))
        guard let ok = try? await t.receive(), case .string(let okText) = ok,
              JSONValue.parse(Data(okText.utf8))?["op"]?.number == 2 else {
            lastError = "OBS refused the password."
            t.cancel(); return false
        }
        identified = true
        lastError = nil
        receiveLoop(t)
        return true
    }

    private func receiveLoop(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] r in
            guard let self else { return }
            switch r {
            case .failure:
                self.identified = false
                self.lock.withLock { self.waiters.values.forEach { $0.resume(returning: nil) }; self.waiters.removeAll() }
            case .success(let m):
                if case .string(let text) = m, let v = JSONValue.parse(Data(text.utf8)), v["op"]?.number == 7,
                   let id = v["d"]?["requestId"]?.string {
                    let w = self.lock.withLock { self.waiters.removeValue(forKey: id) }
                    w?.resume(returning: v["d"])
                }
                self.receiveLoop(t)
            }
        }
    }

    func request(_ type: String, _ data: [String: JSONValue] = [:]) async -> JSONValue? {
        guard await connect(), let t = task else { return nil }
        let id = randomHex(6)
        let msg: JSONValue = ["op": 6, "d": ["requestType": .string(type), "requestId": .string(id), "requestData": .object(data)]]
        guard let d = try? JSONEncoder().encode(msg) else { return nil }
        return await withCheckedContinuation { cont in
            lock.withLock { waiters[id] = cont }
            t.send(.string(String(decoding: d, as: UTF8.self))) { [weak self] err in
                if err != nil, let w = self?.lock.withLock({ self?.waiters.removeValue(forKey: id) }) { w.resume(returning: nil) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [weak self] in
                if let w = self?.lock.withLock({ self?.waiters.removeValue(forKey: id) }) { w.resume(returning: nil) }
            }
        }
    }

    public func sample(_ topic: String) async -> JSONValue? {
        guard let scenes = await request("GetSceneList") else {
            status = (false, false)
            return ["error": .string(lastError ?? "OBS isn't running.")]
        }
        let stream = await request("GetStreamStatus"), record = await request("GetRecordStatus")
        let vcam = await request("GetVirtualCamStatus")
        let inputs = await request("GetInputList")
        var audio: [JSONValue] = []
        for i in (inputs?["responseData"]?["inputs"]?.array ?? []).prefix(12) {
            guard let n = i["inputName"]?.string, let kind = i["inputKind"]?.string,
                  kind.contains("audio") || kind.contains("input_capture") || kind.contains("output_capture") else { continue }
            let m = await request("GetInputMute", ["inputName": .string(n)])
            audio.append(["name": .string(n), "muted": m?["responseData"]?["inputMuted"] ?? false])
        }
        let r = scenes["responseData"]
        let streaming = stream?["responseData"]?["outputActive"] == .bool(true)
        let recording = record?["responseData"]?["outputActive"] == .bool(true)
        status = (streaming, recording)
        return ["scene": r?["currentProgramSceneName"] ?? .null,
                "scenes": .array((r?["scenes"]?.array ?? []).reversed().compactMap { $0["sceneName"] }),
                "streaming": .bool(streaming), "recording": .bool(recording),
                "paused": record?["responseData"]?["outputPaused"] ?? false,
                "streamTime": stream?["responseData"]?["outputDuration"] ?? .null,
                "recordTime": record?["responseData"]?["outputDuration"] ?? .null,
                "virtualcam": vcam?["responseData"]?["outputActive"] ?? false, "inputs": .array(audio)]
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        let r: JSONValue?
        switch op {
        case "scene": r = await request("SetCurrentProgramScene", ["sceneName": .string(args["name"] ?? "")])
        case "stream": r = await request("ToggleStream")
        case "record": r = await request("ToggleRecord")
        case "pause": r = await request("ToggleRecordPause")
        case "virtualcam": r = await request("ToggleVirtualCam")
        case "stopVirtualcam": r = await request("StopVirtualCam")
        case "mute": r = await request("ToggleInputMute", ["inputName": .string(args["name"] ?? "")])
        default: return .failure("Unknown OBS action.")
        }
        guard let r else { return .failure(lastError ?? "OBS didn't answer.") }
        return r["requestStatus"]?["result"] == .bool(true) ? .success()
            : .failure(r["requestStatus"]?["comment"]?.string ?? "OBS refused.")
    }
}

// MARK: Home Assistant

/// Entities from Home Assistant's REST API, limited to the Mac's list (Settings › Integrations). Topic/target `ha`.
public final class HomeAssistantService: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "ha"
    public let target = "ha"
    private let settings: () -> AgentSettings
    init(settings: @escaping () -> AgentSettings) { self.settings = settings }
    public func interval(_ topic: String) -> TimeInterval { 4 }

    private var base: String {
        var b = settings().haURL.trimmingCharacters(in: .whitespaces)
        while b.hasSuffix("/") { b.removeLast() }
        return b
    }

    func allowed(_ id: String) -> Bool {
        settings().haEntities.split(whereSeparator: { $0.isNewline || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.contains { globMatch($0, id) }
    }

    public func sample(_ topic: String) async -> JSONValue? {
        let s = settings()
        guard !s.haURL.isEmpty, !s.haToken.isEmpty, let url = URL(string: base + "/api/states") else {
            return ["error": "Connect Home Assistant in DockAssist › Settings › Integrations (address and a long-lived token)."]
        }
        guard let (code, v) = await HTTP.json(url, headers: ["Authorization": "Bearer \(s.haToken)"], timeout: 8) else {
            return ["error": .string("Home Assistant isn't answering at \(base).")]
        }
        guard code == 200, let list = v?.array else {
            return ["error": .string(code == 401 ? "Home Assistant refused the token." : "Home Assistant answered \(code).")]
        }
        let ents: [JSONValue] = list.compactMap { e in
            guard let id = e["entity_id"]?.string, allowed(id) else { return nil }
            let a = e["attributes"]
            return ["id": .string(id), "state": e["state"] ?? .null, "name": a?["friendly_name"] ?? .string(id),
                    "unit": a?["unit_of_measurement"] ?? .null, "icon": a?["icon"] ?? .null,
                    "brightness": a?["brightness"] ?? .null, "temperature": a?["temperature"] ?? .null,
                    "current": a?["current_temperature"] ?? .null, "device_class": a?["device_class"] ?? .null,
                    "media_title": a?["media_title"] ?? .null]
        }
        // The dashboard widget opens Home Assistant's own pages; the token never leaves the Mac.
        return ["entities": .array(ents), "url": .string(base),
                "hint": ents.isEmpty ? "List the entities the phone may use (light.*, switch.desk…) in the Mac's settings." : .null]
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        let s = settings()
        guard let id = args["id"], allowed(id) else { return .failure("That entity isn't shared with the phone.") }
        let domain = String(id.split(separator: ".").first ?? "")
        var data: [String: JSONValue] = ["entity_id": .string(id)]
        let service: String
        switch op {
        case "toggle":
            switch domain {
            case "scene": service = "scene/turn_on"
            case "script": service = "script/turn_on"
            case "button", "input_button": service = "\(domain)/press"
            case "lock": service = args["state"] == "locked" ? "lock/unlock" : "lock/lock"
            case "cover": service = "cover/toggle"
            case "media_player": service = "media_player/media_play_pause"
            default: service = "homeassistant/toggle"
            }
        case "on": service = "homeassistant/turn_on"
        case "off": service = "homeassistant/turn_off"
        case "brightness":
            service = "light/turn_on"
            data["brightness_pct"] = .number(min(100, max(0, Double(args["value"] ?? "") ?? 50)))
        case "temperature":
            service = "climate/set_temperature"
            data["temperature"] = .number(Double(args["value"] ?? "") ?? 21)
        default:
            return .failure("Unknown Home Assistant action.")
        }
        guard let url = URL(string: "\(base)/api/services/\(service)"),
              let body = try? JSONEncoder().encode(JSONValue.object(data)),
              let (code, _) = await HTTP.data(url, method: "POST", headers: ["Authorization": "Bearer \(s.haToken)"], body: body)
        else { return .failure("Home Assistant didn't answer.") }
        return code < 300 ? .success() : .failure("Home Assistant answered \(code).")
    }
}

// MARK: Discord

/// Discord voice controls through the desktop app's local RPC socket, with the user's own Discord application
/// (client ID and secret in Settings). Topic/target `discord`.
public final class DiscordService: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "discord"
    public let target = "discord"
    private let settings: () -> AgentSettings
    private let tokenURL: URL
    private var fd: Int32 = -1
    private let io = DispatchQueue(label: "dockassist.discord")
    private var waiters: [String: CheckedContinuation<JSONValue?, Never>] = [:]
    private let lock = NSLock()
    private var ready = false
    private var authenticated = false
    private var lastError: String?
    private var user: String?

    init(settings: @escaping () -> AgentSettings, tokenURL: URL) { self.settings = settings; self.tokenURL = tokenURL }
    public func interval(_ topic: String) -> TimeInterval { 3 }
    func start() {}

    private struct Token: Codable { var access: String; var refresh: String; var expires: Double }
    private var token: Token? {
        get { (try? Data(contentsOf: tokenURL)).flatMap { try? JSONDecoder().decode(Token.self, from: $0) } }
        set {
            if let newValue, let d = try? JSONEncoder().encode(newValue) {
                try? d.write(to: tokenURL, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenURL.path)
            } else { try? FileManager.default.removeItem(at: tokenURL) }
        }
    }

    private func openSocket() -> Bool {
        if fd >= 0 { return true }
        let tmp = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        for i in 0..<10 {
            let path = (tmp as NSString).appendingPathComponent("discord-ipc-\(i)")
            let s = socket(AF_UNIX, SOCK_STREAM, 0)
            guard s >= 0 else { continue }
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let ok = withUnsafeMutablePointer(to: &addr.sun_path) { p -> Bool in
                path.withCString { strncpy(UnsafeMutableRawPointer(p).assumingMemoryBound(to: CChar.self), $0, 103) }
                return true
            }
            let len = socklen_t(MemoryLayout<sockaddr_un>.size)
            if ok, withUnsafePointer(to: &addr, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, len) } }) == 0 {
                fd = s
                readLoop(s)
                return true
            }
            close(s)
        }
        lastError = "Discord isn't running on the Mac."
        return false
    }

    private func send(op: UInt32, _ payload: JSONValue) {
        guard fd >= 0, let body = try? JSONEncoder().encode(payload) else { return }
        var header = Data(count: 8)
        header.withUnsafeMutableBytes { p in
            p.storeBytes(of: op.littleEndian, toByteOffset: 0, as: UInt32.self)
            p.storeBytes(of: UInt32(body.count).littleEndian, toByteOffset: 4, as: UInt32.self)
        }
        let all = header + body
        _ = all.withUnsafeBytes { write(fd, $0.baseAddress, all.count) }
    }

    private func readLoop(_ s: Int32) {
        io.async { [weak self] in
            func readN(_ n: Int) -> Data? {
                var d = Data(count: n), got = 0
                while got < n {
                    let r = d.withUnsafeMutableBytes { read(s, $0.baseAddress! + got, n - got) }
                    if r <= 0 { return nil }
                    got += r
                }
                return d
            }
            while let h = readN(8) {
                let len = Int(h.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self).littleEndian })
                guard len < 4_000_000, let body = readN(len), let v = JSONValue.parse(body) else { break }
                guard let self else { return }
                if v["evt"]?.string == "READY" { self.ready = true }
                if let nonce = v["nonce"]?.string, let w = self.lock.withLock({ self.waiters.removeValue(forKey: nonce) }) {
                    w.resume(returning: v)
                }
            }
            close(s)
            guard let self else { return }
            self.fd = -1; self.ready = false; self.authenticated = false
            self.lock.withLock { self.waiters.values.forEach { $0.resume(returning: nil) }; self.waiters.removeAll() }
        }
    }

    private func command(_ cmd: String, _ args: [String: JSONValue] = [:], timeout: TimeInterval = 5) async -> JSONValue? {
        let nonce = UUID().uuidString
        return await withCheckedContinuation { cont in
            lock.withLock { waiters[nonce] = cont }
            send(op: 1, ["cmd": .string(cmd), "args": .object(args), "nonce": .string(nonce)])
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                if let w = self?.lock.withLock({ self?.waiters.removeValue(forKey: nonce) }) { w.resume(returning: nil) }
            }
        }
    }

    private func ensure() async -> Bool {
        let s = settings()
        guard s.discordEnabled, !s.discordClientId.isEmpty else {
            lastError = "Set up Discord in DockAssist › Settings › Integrations."
            return false
        }
        if authenticated, fd >= 0 { return true }
        guard openSocket() else { return false }
        if !ready {
            send(op: 0, ["v": 1, "client_id": .string(s.discordClientId)])
            for _ in 0..<30 where !ready { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard ready else { lastError = "Discord didn't accept the client ID."; return false }
        }
        if let t = token, t.expires > Date().timeIntervalSince1970 + 60 {
            if let r = await command("AUTHENTICATE", ["access_token": .string(t.access)]), r["evt"]?.string != "ERROR" {
                authenticated = true
                user = r["data"]?["user"]?["username"]?.string
                return true
            }
        }
        if let t = token, let fresh = await exchange(["grant_type": "refresh_token", "refresh_token": t.refresh]) {
            token = fresh
            if let r = await command("AUTHENTICATE", ["access_token": .string(fresh.access)]), r["evt"]?.string != "ERROR" {
                authenticated = true
                user = r["data"]?["user"]?["username"]?.string
                return true
            }
        }
        lastError = "Approve DockAssist in Discord: press Connect in the Mac's settings."
        return false
    }

    /// Asks Discord to approve the app (a dialog appears in Discord), then signs in. Called from the Mac's settings.
    public func authorize() async -> String {
        let s = settings()
        guard openSocket() else { return lastError ?? "Discord isn't running." }
        if !ready {
            send(op: 0, ["v": 1, "client_id": .string(s.discordClientId)])
            for _ in 0..<30 where !ready { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        guard let r = await command("AUTHORIZE", ["client_id": .string(s.discordClientId),
                                                  "scopes": ["rpc", "identify", "rpc.voice.read", "rpc.voice.write"]],
                                    timeout: 120),
              let code = r["data"]?["code"]?.string else { return "Discord didn't approve DockAssist." }
        guard let t = await exchange(["grant_type": "authorization_code", "code": code]) else {
            return "Discord refused the client secret."
        }
        token = t
        authenticated = false
        return await ensure() ? "Connected to Discord." : (lastError ?? "Couldn't sign in.")
    }

    private func exchange(_ fields: [String: String]) async -> Token? {
        let s = settings()
        var all = fields
        all["client_id"] = s.discordClientId
        all["client_secret"] = s.discordClientSecret
        let body = all.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }
            .joined(separator: "&")
        guard let url = URL(string: "https://discord.com/api/oauth2/token"),
              let (code, data) = await HTTP.data(url, method: "POST",
                                                  headers: ["Content-Type": "application/x-www-form-urlencoded"],
                                                  body: Data(body.utf8)),
              code == 200, let v = JSONValue.parse(data), let a = v["access_token"]?.string,
              let r = v["refresh_token"]?.string else { return nil }
        return Token(access: a, refresh: r, expires: Date().timeIntervalSince1970 + (v["expires_in"]?.number ?? 604800))
    }

    public func sample(_ topic: String) async -> JSONValue? {
        guard await ensure() else { return ["error": .string(lastError ?? "Discord isn't connected.")] }
        let vs = await command("GET_VOICE_SETTINGS")?["data"]
        let ch = await command("GET_SELECTED_VOICE_CHANNEL")?["data"]
        let people: [JSONValue] = (ch?["voice_states"]?.array ?? []).prefix(12).map { p in
            ["name": p["nick"] ?? p["user"]?["username"] ?? .null,
             "muted": .bool(p["voice_state"]?["self_mute"] == .bool(true) || p["voice_state"]?["mute"] == .bool(true))]
        }
        return ["user": user.json, "mute": vs?["mute"] ?? false, "deaf": vs?["deaf"] ?? false,
                "channel": ch?["name"] ?? .null, "people": .array(people)]
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        guard await ensure() else { return .failure(lastError ?? "Discord isn't connected.") }
        let vs = await command("GET_VOICE_SETTINGS")?["data"]
        let r: JSONValue?
        switch op {
        case "mute": r = await command("SET_VOICE_SETTINGS", ["mute": .bool(!(vs?["mute"] == .bool(true)))])
        case "deaf": r = await command("SET_VOICE_SETTINGS", ["deaf": .bool(!(vs?["deaf"] == .bool(true)))])
        case "leave": r = await command("SELECT_VOICE_CHANNEL", ["channel_id": .null])
        default: return .failure("Unknown Discord action.")
        }
        return r?["evt"]?.string == "ERROR" || r == nil ? .failure(r?["data"]?["message"]?.string ?? "Discord refused.") : .success()
    }
}

// MARK: MQTT

/// A small MQTT 3.1.1 client: subscribed topics become pushed values; optionally publishes the Mac's state to
/// `dockassist/<mac id>/state` and takes deck key IDs on `dockassist/<mac id>/run` and pages on `…/goto`.
public final class MQTTService: DataProvider, @unchecked Sendable {
    public let name = "mqtt"
    unowned let hub: Hub
    private var conn: NWConnection?
    private let queue = DispatchQueue(label: "dockassist.mqtt")
    private var buffer = Data()
    private var connected = false
    private var lastError: String?
    private var retry: TimeInterval = 5
    private var timer: DispatchSourceTimer?
    private var packetId: UInt16 = 1
    private var stopped = true

    init(hub: Hub) { self.hub = hub }
    public func interval(_ topic: String) -> TimeInterval { 3 }
    var needs: Set<String> { hub.settings.value.mqttEnabled && hub.settings.value.mqttPublish ? [Topic.stats, Topic.media] : [] }

    public func sample(_ topic: String) async -> JSONValue? {
        let s = hub.settings.value
        return ["enabled": .bool(s.mqttEnabled), "connected": .bool(connected), "broker": .string(s.mqttHost),
                "error": lastError.json]
    }

    func start() {
        queue.async { [self] in
            stopped = false
            connectNow()
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 10, repeating: 10)
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
        hub.settings.observe { [weak self] _ in self?.queue.async { self?.restart() } }
    }

    func stop() {
        queue.async { [self] in stopped = true; timer?.cancel(); timer = nil; conn?.cancel(); conn = nil; connected = false }
    }

    private var lastConfig = ""
    private func restart() {
        let s = hub.settings.value
        let cfg = "\(s.mqttEnabled)\(s.mqttHost)\(s.mqttPort)\(s.mqttTLS)\(s.mqttUser)\(s.mqttPassword)\(s.mqttTopics)"
        guard cfg != lastConfig else { return }
        conn?.cancel(); conn = nil; connected = false; retry = 5
        connectNow()
    }

    private func connectNow() {
        let s = hub.settings.value
        lastConfig = "\(s.mqttEnabled)\(s.mqttHost)\(s.mqttPort)\(s.mqttTLS)\(s.mqttUser)\(s.mqttPassword)\(s.mqttTopics)"
        guard !stopped, s.mqttEnabled, !s.mqttHost.isEmpty, let port = NWEndpoint.Port(rawValue: UInt16(clamping: s.mqttPort)) else { return }
        let params: NWParameters = s.mqttTLS ? .tls : .tcp
        let c = NWConnection(host: NWEndpoint.Host(s.mqttHost), port: port, using: params)
        conn = c
        buffer.removeAll()
        c.stateUpdateHandler = { [weak self, weak c] st in
            guard let self, let c, self.conn === c else { return }
            switch st {
            case .ready:
                self.sendConnect()
                self.receive(c)
            case .failed(let e), .waiting(let e):
                self.lastError = "\(e)"
                self.connected = false
                c.cancel()
                self.conn = nil
                self.queue.asyncAfter(deadline: .now() + self.retry) { self.connectNow() }
                self.retry = min(60, self.retry * 2)
            default: break
            }
        }
        c.start(queue: queue)
    }

    private func str(_ s: String) -> Data {
        let b = Data(s.utf8)
        return Data([UInt8(b.count >> 8), UInt8(b.count & 0xFF)]) + b
    }

    private func packet(_ type: UInt8, _ body: Data) -> Data {
        var len = body.count
        var out = Data([type])
        repeat {
            var byte = UInt8(len % 128)
            len /= 128
            if len > 0 { byte |= 0x80 }
            out.append(byte)
        } while len > 0
        return out + body
    }

    private func sendConnect() {
        let s = hub.settings.value
        var flags: UInt8 = 0x02
        if !s.mqttUser.isEmpty { flags |= 0x80 }
        if !s.mqttPassword.isEmpty { flags |= 0x40 }
        var body = str("MQTT") + Data([4, flags, 0, 60])
        body += str("dockassist-" + String(hub.macInfo.id.suffix(8)))
        if !s.mqttUser.isEmpty { body += str(s.mqttUser) }
        if !s.mqttPassword.isEmpty { body += str(s.mqttPassword) }
        conn?.send(content: packet(0x10, body), completion: .contentProcessed { _ in })
    }

    private func subscribe() {
        let s = hub.settings.value
        var topics = s.mqttTopics.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if s.mqttPublish { topics += ["dockassist/\(hub.macInfo.id)/run", "dockassist/\(hub.macInfo.id)/goto"] }
        guard !topics.isEmpty else { return }
        packetId &+= 1
        var body = Data([UInt8(packetId >> 8), UInt8(packetId & 0xFF)])
        for t in topics { body += str(t) + Data([0]) }
        conn?.send(content: packet(0x82, body), completion: .contentProcessed { _ in })
    }

    func publish(_ topic: String, _ payload: Data, retain: Bool = false) {
        queue.async { [self] in
            guard connected else { return }
            conn?.send(content: packet(retain ? 0x31 : 0x30, str(topic) + payload), completion: .contentProcessed { _ in })
        }
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self else { return }
            if let data { self.buffer.append(data); self.parse() }
            if done || err != nil { c.cancel(); self.connected = false; self.conn = nil
                self.queue.asyncAfter(deadline: .now() + self.retry) { self.connectNow() }; return }
            self.receive(c)
        }
    }

    private func parse() {
        while buffer.count >= 2 {
            var mult = 1, len = 0, i = 1
            var complete = false
            while i < buffer.count, i < 5 {
                let b = buffer[buffer.startIndex + i]
                len += Int(b & 0x7F) * mult
                mult *= 128
                i += 1
                if b & 0x80 == 0 { complete = true; break }
            }
            guard complete, buffer.count >= i + len else { return }
            let type = buffer[buffer.startIndex]
            let body = Data(buffer[(buffer.startIndex + i)..<(buffer.startIndex + i + len)])
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + i + len))
            switch type >> 4 {
            case 2:  // CONNACK
                if body.count >= 2, body[1] == 0 { connected = true; lastError = nil; retry = 5; subscribe() }
                else { lastError = "The broker refused the login."; conn?.cancel() }
            case 3:  // PUBLISH
                guard body.count >= 2 else { continue }
                let tl = Int(body[0]) << 8 | Int(body[1])
                guard body.count >= 2 + tl else { continue }
                let topic = String(decoding: body[2..<(2 + tl)], as: UTF8.self)
                var off = 2 + tl
                let qos = (type >> 1) & 3
                if qos > 0, body.count >= off + 2 {
                    let pid = body[off..<(off + 2)]
                    off += 2
                    conn?.send(content: packet(0x40, Data(pid)), completion: .contentProcessed { _ in })
                }
                handle(topic, String(decoding: body[off...], as: UTF8.self))
            default: break
            }
        }
    }

    private func handle(_ topic: String, _ payload: String) {
        let base = "dockassist/\(hub.macInfo.id)/"
        if topic == base + "run" {
            let id = payload.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { _ = await self.hub.runKey(id) }
        } else if topic == base + "goto" {
            hub.goto(GotoMsg(page: payload.trimmingCharacters(in: .whitespacesAndNewlines), countdown: hub.settings.value.countdown,
                             reason: "MQTT"))
        } else {
            hub.services.push.set(key: topic, raw: Data(payload.utf8), ttl: nil, source: "mqtt")
        }
    }

    private func tick() {
        guard connected else { return }
        conn?.send(content: Data([0xC0, 0]), completion: .contentProcessed { _ in })
        guard hub.settings.value.mqttPublish, let st = hub.latestStats else { return }
        let state: JSONValue = ["cpu": .number(st.cpu), "memUsed": .number(Double(st.memUsed)),
                                "memTotal": .number(Double(st.memTotal)), "gpu": st.gpu.json, "temp": st.cpuTemp.json,
                                "netDown": .number(st.netDown), "netUp": .number(st.netUp),
                                "playing": .bool(hub.latestMedia?.playing ?? false), "track": (hub.latestMedia?.title).json,
                                "sessionsWaiting": .number(Double(hub.latestSessions.filter { $0.status == "waiting" }.count))]
        if let d = try? JSONEncoder().encode(state) { publish("dockassist/\(hub.macInfo.id)/state", d, retain: true) }
    }
}
