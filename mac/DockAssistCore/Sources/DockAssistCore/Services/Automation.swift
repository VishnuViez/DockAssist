import AppKit
import CoreGraphics
import Foundation
import Network

// MARK: Pushed values and notifications

/// Values pushed by webhooks, MQTT and rules (topic `push`), and the notification inbox (topic `inbox`).
/// Survive restarts in push.json.
public final class PushStore: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "push"
    public let target = "push"
    private let url: URL
    private let lock = NSLock()
    private var values: [String: JSONValue] = [:]
    private var updated: [String: Date] = [:]
    private(set) var inbox: [JSONValue] = []
    var onChange: (() -> Void)?
    var onInbox: (() -> Void)?

    init(url: URL) {
        self.url = url
        if let d = try? Data(contentsOf: url), let v = JSONValue.parse(d) {
            values = v["values"]?.object ?? [:]
            inbox = v["inbox"]?.array ?? []
        }
    }

    public func interval(_ topic: String) -> TimeInterval { 15 }
    public func sample(_ topic: String) async -> JSONValue? { prune(); return snapshot() }

    func snapshot() -> JSONValue { lock.withLock { ["values": .object(values)] } }
    func inboxSnapshot() -> JSONValue { lock.withLock { .array(inbox) } }
    func value(_ key: String) -> JSONValue? { lock.withLock { values[key] } }
    func lastUpdate(_ key: String) -> Date? { lock.withLock { updated[key] } }

    /// `raw` is a JSON object (`value`, `title`, `sub`, `unit`, `icon`, `color`, `level`, `progress`, `items`, `ttl`),
    /// or a bare JSON value, or plain text.
    public func set(key: String, raw: Data, ttl: Int?, source: String) {
        let key = String(key.prefix(120))
        var obj: [String: JSONValue]
        if let v = JSONValue.parse(raw) {
            if case .object(let o) = v { obj = o } else { obj = ["value": v] }
        } else {
            obj = ["value": .string(String(decoding: raw.prefix(4000), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))]
        }
        let now = Double(nowMs())
        obj["ts"] = .number(now)
        obj["source"] = .string(source)
        if let t = ttl ?? obj["ttl"]?.number.map({ Int($0) }), t > 0 { obj["expires"] = .number(now + Double(t) * 1000) }
        lock.withLock { values[key] = .object(obj); updated[key] = Date() }
        save()
        onChange?()
    }

    public func delete(_ key: String) {
        let removed = lock.withLock { values.removeValue(forKey: key) != nil }
        if removed { save(); onChange?() }
    }

    func addNotification(_ n: NotifyMsg) {
        let v = JSONValue.from(n)
        lock.withLock {
            inbox.insert(v, at: 0)
            if inbox.count > 50 { inbox.removeLast(inbox.count - 50) }
        }
        save()
        onInbox?()
    }

    private func prune() {
        let now = Double(nowMs())
        let gone = lock.withLock { () -> Bool in
            let before = values.count
            values = values.filter { ($0.value["expires"]?.number ?? .infinity) > now }
            return values.count != before
        }
        if gone { save(); onChange?() }
    }

    private func save() {
        let d = lock.withLock { try? JSONEncoder().encode(JSONValue.object(["values": .object(values), "inbox": .array(inbox)])) }
        try? d?.write(to: url, options: .atomic)
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        switch op {
        case "delete": delete(args["key"] ?? ""); return .success()
        case "clearInbox":
            lock.withLock { inbox.removeAll() }
            save(); onInbox?()
            return .success()
        case "dismiss":
            lock.withLock { inbox.removeAll { $0["id"]?.string == args["id"] } }
            save(); onInbox?()
            return .success()
        default: return .failure("Unknown action.")
        }
    }
}

final class PushInboxProvider: DataProvider, @unchecked Sendable {
    let name = "inbox"
    let store: PushStore
    init(store: PushStore) { self.store = store }
    func interval(_ topic: String) -> TimeInterval { 60 }
    func sample(_ topic: String) async -> JSONValue? { store.inboxSnapshot() }
}

// MARK: Webhook server

/// HTTP endpoints for scripts, Home Assistant automations and the Claude Code hook:
/// `POST /push/<key>`, `GET /push`, `DELETE /push/<key>`, `POST /notify`, `POST /goto/<page>`, `POST /run/<key id>`,
/// `POST /refresh`, `POST /hook/claude`. From this Mac no key is needed (except for the hook); with LAN webhooks on,
/// other machines use HTTPS on the next port with `Authorization: Bearer <webhook key>`.
public final class WebhookServer: @unchecked Sendable {
    unowned let hub: Hub
    private var listeners: [NWListener] = []
    private let queue = DispatchQueue(label: "dockassist.webhooks")
    public private(set) var error: String?

    init(hub: Hub) { self.hub = hub }

    func start() {
        queue.async { [self] in
            stopNow()
            let s = hub.settings.value
            let port = UInt16(clamping: s.webhookPort)
            // Loopback only, plain HTTP: bound to 127.0.0.1 so other machines can't reach the keyless endpoints.
            let local = NWParameters.tcp
            local.allowLocalEndpointReuse = true
            if let p = NWEndpoint.Port(rawValue: port) {
                local.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: p)
            }
            if let l = try? NWListener(using: local) {
                run(l, remote: false)
            } else { error = "Port \(port) is in use." }
            if s.webhookLAN, let p = NWEndpoint.Port(rawValue: port &+ 1) {
                let tls = NWProtocolTLS.Options()
                if let id = sec_identity_create(hub.identity.secIdentity) {
                    sec_protocol_options_set_local_identity(tls.securityProtocolOptions, id)
                }
                let params = NWParameters(tls: tls)
                params.allowLocalEndpointReuse = true
                if let l = try? NWListener(using: params, on: p) { run(l, remote: true) }
            }
        }
        hub.settings.observe { [weak self] new in
            guard let self else { return }
            self.queue.async {
                if self.lastConfig != "\(new.webhookPort)\(new.webhookLAN)" { self.start() }
            }
        }
        lastConfig = "\(hub.settings.value.webhookPort)\(hub.settings.value.webhookLAN)"
    }

    private var lastConfig = ""

    func stop() { queue.async { self.stopNow() } }
    private func stopNow() { listeners.forEach { $0.cancel() }; listeners.removeAll() }

    private func run(_ l: NWListener, remote: Bool) {
        l.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            c.start(queue: self.queue)
            self.read(c, remote: remote, buffer: Data())
        }
        l.start(queue: queue)
        listeners.append(l)
    }

    private func read(_ c: NWConnection, remote: Bool, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if buf.count > 2_000_000 { self.respond(c, 413, ["error": "Too large."]); return }
            if let req = HTTPRequest.parse(buf) {
                Task { await self.handle(req, c, remote: remote) }
            } else if done || err != nil {
                c.cancel()
            } else {
                self.read(c, remote: remote, buffer: buf)
            }
        }
    }

    private func respond(_ c: NWConnection, _ code: Int, _ body: JSONValue) {
        let data = (try? JSONEncoder().encode(body)) ?? Data()
        respondRaw(c, code, data, type: "application/json")
    }

    private func respondRaw(_ c: NWConnection, _ code: Int, _ data: Data, type: String) {
        let status = [200: "OK", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found",
                      413: "Payload Too Large"][code] ?? "OK"
        let head = "HTTP/1.1 \(code) \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + data, completion: .contentProcessed { _ in c.cancel() })
    }

    private func handle(_ r: HTTPRequest, _ c: NWConnection, remote: Bool) async {
        let key = hub.settings.value.webhookKey
        let given = r.headers["authorization"].map { $0.replacingOccurrences(of: "Bearer ", with: "") } ?? r.query["token"]
        var path = r.path
        if path.hasPrefix("/api/") { path = String(path.dropFirst(4)) }
        let needsKey = remote || path == "/hook/claude"
        if needsKey, given.map({ !key.isEmpty && constantTimeEqual($0, key) }) != true {
            respond(c, 401, ["error": "Send the webhook key from DockAssist's settings: Authorization: Bearer <key>."])
            return
        }
        let parts = path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let push = hub.services.push
        switch (r.method, parts.first ?? "") {
        case ("POST", "push"), ("PUT", "push"):
            guard parts.count >= 2 else { respond(c, 400, ["error": "POST /push/<key>"]); return }
            push.set(key: parts[1], raw: r.body, ttl: r.query["ttl"].flatMap { Int($0) }, source: "webhook")
            respond(c, 200, ["ok": true])
        case ("GET", "push"):
            respond(c, 200, push.snapshot())
        case ("DELETE", "push"):
            if parts.count >= 2 { push.delete(parts[1]) }
            respond(c, 200, ["ok": true])
        case ("POST", "notify"):
            let v = JSONValue.parse(r.body) ?? ["title": .string(String(decoding: r.body, as: UTF8.self))]
            let n = NotifyMsg(id: randomHex(6), title: v["title"]?.string ?? "Notification", text: v["text"]?.string,
                              level: v["level"]?.string ?? "info", vibrate: v["vibrate"] != .bool(false),
                              seconds: v["seconds"]?.number.map { Int($0) }, wake: v["wake"] == .bool(true), ts: nowMs())
            push.addNotification(n)
            hub.notify(n)
            if let page = v["page"]?.string {
                hub.goto(GotoMsg(page: page, countdown: hub.settings.value.countdown, reason: n.title))
            }
            respond(c, 200, ["ok": true])
        case ("POST", "goto"):
            guard parts.count >= 2 else { respond(c, 400, ["error": "POST /goto/<page>"]); return }
            let cd = r.query["countdown"].flatMap { Int($0) } ?? hub.settings.value.countdown
            hub.goto(GotoMsg(page: parts[1], countdown: cd, reason: r.query["reason"]))
            respond(c, 200, ["ok": true])
        case ("POST", "run"):
            guard parts.count >= 2 else { respond(c, 400, ["error": "POST /run/<key id>"]); return }
            let res = await hub.runKey(parts[1], value: r.query["value"].flatMap { Double($0) })
            respond(c, res.ok ? 200 : 400, ["ok": .bool(res.ok), "output": res.output.json, "error": res.error.json])
        case ("POST", "refresh"):
            hub.refresh()
            respond(c, 200, ["ok": true])
        case ("POST", "hook"):
            guard parts.count >= 2, parts[1] == "claude", let input = JSONValue.parse(r.body) else {
                respond(c, 400, ["error": "Unknown hook."]); return
            }
            if let answer = await hub.services.prompts.ask(input) {
                respondRaw(c, 200, Data(answer.utf8), type: "application/json")
            } else {
                respondRaw(c, 204, Data(), type: "text/plain")
            }
        case ("GET", ""):
            respond(c, 200, ["name": "DockAssist", "mac": .string(hub.macInfo.name)])
        default:
            respond(c, 404, ["error": "Unknown endpoint."])
        }
    }
}


struct HTTPRequest {
    var method: String
    var path: String
    var query: [String: String]
    var headers: [String: String]
    var body: Data

    static func parse(_ buf: Data) -> HTTPRequest? {
        guard let end = buf.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: buf[buf.startIndex..<end.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for l in lines {
            guard let i = l.firstIndex(of: ":") else { continue }
            headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let len = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = end.upperBound
        guard buf.count - (bodyStart - buf.startIndex) >= len else { return nil }
        let target = String(first[1])
        let comps = URLComponents(string: target)
        var q: [String: String] = [:]
        for item in comps?.queryItems ?? [] { q[item.name] = item.value ?? "" }
        return HTTPRequest(method: String(first[0]).uppercased(), path: comps?.path ?? target, query: q,
                           headers: headers, body: Data(buf[bodyStart..<(bodyStart + len)]))
    }
}

// MARK: Rules

/// When → then. Evaluated every 2 s on the Mac; page switches are carried out by the phones (with a countdown).
public struct Rule: Codable, Equatable, Sendable, Identifiable {
    public var id: String = randomHex(4)
    public var name: String = "New rule"
    public var enabled: Bool = true
    /// sessionWaiting, sessionBusy, mediaPlaying, appRunning, appFront, micInUse, cameraInUse, calendarEvent, obsLive,
    /// cpuAbove, tempAbove, phoneTemp, away, timeBetween, pushValue, pushStale, quotaAbove, reviewRequested, ciFailed,
    /// batteryLow, netSlow, always
    public var when: String = "sessionWaiting"
    public var arg: String = ""
    /// page, notify, push, runKey, night
    public var then: String = "page"
    public var target: String = ""
    public var lasts: Int = 0
    public var rest: Int = 60
    /// Undo the effect when the condition ends (go back, remove the pushed value, wake the screen).
    public var whileActive: Bool = true
    /// Days 1–7 (Monday = 1); empty = every day.
    public var days: String = ""
    /// `09:00-18:00`; empty = all day.
    public var hours: String = ""
    public var priority: Int = 0

    public init() {}

    public static let conditions: [(String, String)] = [
        ("sessionWaiting", "An AI session needs me"), ("sessionBusy", "An AI session is working"),
        ("mediaPlaying", "Music or video plays"), ("appRunning", "An app is running"), ("appFront", "An app is in front"),
        ("micInUse", "The microphone is in use"), ("cameraInUse", "The camera is in use"),
        ("calendarEvent", "A calendar event is on"), ("obsLive", "OBS is recording or streaming"),
        ("cpuAbove", "CPU above %"), ("tempAbove", "CPU temperature at least °C"), ("phoneTemp", "Phone battery at least °C"),
        ("away", "Away from the keyboard (minutes)"), ("timeBetween", "It is between two times"),
        ("pushValue", "A pushed value matches"), ("pushStale", "A pushed value stopped updating (key seconds)"),
        ("quotaAbove", "An AI quota above %"), ("reviewRequested", "A GitHub review is requested"),
        ("ciFailed", "CI fails on my pull request"), ("batteryLow", "A device battery below %"),
        ("netSlow", "The network is slow or down"), ("always", "Always"),
    ]

    public static let actions: [(String, String)] = [
        ("page", "Show a page"), ("notify", "Show a notification"), ("push", "Push a value (key=value)"),
        ("runKey", "Run a deck key"), ("night", "Show the night screen"),
    ]

    public static func example(_ when: String, _ arg: String, _ then: String, _ target: String, _ name: String,
                               lasts: Int = 0) -> Rule {
        var r = Rule()
        r.when = when; r.arg = arg; r.then = then; r.target = target; r.name = name; r.lasts = lasts
        return r
    }

    public static let examples: [Rule] = [
        example("sessionWaiting", "", "page", "claude", "Claude needs me → Claude page"),
        example("mediaPlaying", "", "page", "music", "Music plays → Music page", lasts: 10),
        example("micInUse", "", "push", "onair=on", "On air during calls"),
        example("cpuAbove", "90", "notify", "CPU busy: {detail}", "CPU busy", lasts: 15),
        example("away", "10", "night", "", "Away → night screen"),
        example("reviewRequested", "", "notify", "Review requested: {detail}", "Review requested"),
        example("ciFailed", "", "notify", "CI failed: {detail}", "CI failed"),
        example("quotaAbove", "90", "notify", "{detail}", "Quota warning"),
        example("pushValue", "doorbell == ring", "page", "feeds", "Doorbell → Feeds page"),
        example("batteryLow", "15", "notify", "Low battery: {detail}", "Low battery"),
    ]
}

public final class RulesEngine: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "rules"
    public let target = "rules"
    unowned let hub: Hub
    private let queue = DispatchQueue(label: "dockassist.rules")
    private var timer: DispatchSourceTimer?
    private var since: [String: Date] = [:]
    private var active: [String: Date] = [:]
    private var lastFired: [String: Date] = [:]
    private var detail: [String: String] = [:]
    private var pausedUntil: Date?
    private var quotaCache: (at: Date, value: JSONValue?) = (.distantPast, nil)
    private var githubCache: (at: Date, value: JSONValue?) = (.distantPast, nil)
    private var batteryCache: (at: Date, value: JSONValue?) = (.distantPast, nil)
    private var refreshing = Set<String>()

    init(hub: Hub) { self.hub = hub }
    public func interval(_ topic: String) -> TimeInterval { 5 }

    var rules: [Rule] { hub.settings.value.rules }

    var needs: Set<String> {
        var n = Set<String>()
        for r in rules where r.enabled {
            switch r.when {
            case "sessionWaiting", "sessionBusy": n.insert(Topic.sessions)
            case "mediaPlaying": n.insert(Topic.media)
            case "cpuAbove", "tempAbove", "netSlow": n.insert(Topic.stats)
            default: break
            }
        }
        return n
    }

    func start() {
        queue.async { [self] in
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 3, repeating: 2)
            t.setEventHandler { [weak self] in self?.evaluate() }
            t.resume()
            timer = t
        }
    }

    func stop() { queue.async { self.timer?.cancel(); self.timer = nil } }

    public func sample(_ topic: String) async -> JSONValue? {
        queue.sync {
            ["paused": pausedUntil.map { .number($0.timeIntervalSince1970 * 1000) } ?? .null,
             "rules": .array(rules.map { r in
                 ["id": .string(r.id), "name": .string(r.name), "enabled": .bool(r.enabled),
                  "active": .bool(active[r.id] != nil), "detail": detail[r.id].json]
             })]
        }
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        switch op {
        case "pause":
            let minutes = Double(args["minutes"] ?? "60") ?? 60
            queue.sync { pausedUntil = Date().addingTimeInterval(minutes * 60) }
            return .success("Rules paused for \(Int(minutes)) minutes")
        case "resume":
            queue.sync { pausedUntil = nil }
            return .success("Rules on")
        case "toggle":
            guard let id = args["id"] else { return .failure("No rule.") }
            hub.settings.update { s in if let i = s.rules.firstIndex(where: { $0.id == id }) { s.rules[i].enabled.toggle() } }
            return .success()
        default:
            return .failure("Unknown rules action.")
        }
    }

    /// Fires one rule's action now (the Settings "Test" button).
    public func test(_ r: Rule) { queue.async { self.fire(r, detail: "test") } }

    private func evaluate() {
        let now = Date()
        if let p = pausedUntil, p < now { pausedUntil = nil }
        for r in rules.sorted(by: { $0.priority > $1.priority }) {
            guard r.enabled else { continue }
            let (on, d) = condition(r)
            let inWindow = Self.inWindow(r, now)
            if on && inWindow {
                if since[r.id] == nil { since[r.id] = now }
                detail[r.id] = d
                guard active[r.id] == nil, pausedUntil == nil,
                      now.timeIntervalSince(since[r.id]!) >= Double(r.lasts),
                      now.timeIntervalSince(lastFired[r.id] ?? .distantPast) >= Double(r.rest) else { continue }
                active[r.id] = now
                lastFired[r.id] = now
                fire(r, detail: d ?? "")
            } else {
                since[r.id] = nil
                if active.removeValue(forKey: r.id) != nil, r.whileActive { undo(r) }
            }
        }
    }

    private func fire(_ r: Rule, detail d: String) {
        let text = r.target.replacingOccurrences(of: "{detail}", with: d)
        switch r.then {
        case "page":
            hub.goto(GotoMsg(page: r.target, countdown: hub.settings.value.countdown, reason: r.name,
                             hold: r.whileActive ? 0 : nil))
        case "night":
            hub.goto(GotoMsg(page: "@night", countdown: 0, reason: r.name, hold: r.whileActive ? 0 : nil))
        case "notify":
            let n = NotifyMsg(id: randomHex(6), title: text.isEmpty ? r.name : text, text: nil, level: "info", ts: nowMs())
            hub.services.push.addNotification(n)
            hub.notify(n)
        case "push":
            let kv = r.target.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { hub.services.push.set(key: kv[0], raw: Data(kv[1].utf8), ttl: nil, source: "rule") }
        case "runKey":
            Task { _ = await hub.runKey(r.target) }
        default: break
        }
    }

    private func undo(_ r: Rule) {
        switch r.then {
        case "page": hub.goto(GotoMsg(page: "@back", countdown: 0, reason: r.name))
        case "night": hub.goto(GotoMsg(page: "@wake", countdown: 0, reason: r.name))
        case "push":
            if let k = r.target.split(separator: "=").first { hub.services.push.delete(String(k)) }
        default: break
        }
    }

    static func inWindow(_ r: Rule, _ now: Date) -> Bool {
        let cal = Calendar(identifier: .gregorian)
        if !r.days.isEmpty {
            let wd = (cal.component(.weekday, from: now) + 5) % 7 + 1  // Monday = 1
            if !r.days.contains(String(wd)) { return false }
        }
        if !r.hours.isEmpty, !timeBetween(r.hours, now) { return false }
        return true
    }

    static func timeBetween(_ range: String, _ now: Date) -> Bool {
        let p = range.split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
        guard p.count == 2, let a = minutes(p[0]), let b = minutes(p[1]) else { return true }
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return a <= b ? (m >= a && m < b) : (m >= a || m < b)
    }

    static func minutes(_ s: String) -> Int? {
        let p = s.split(separator: ":").compactMap { Int($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : (p.count == 1 ? p[0] * 60 : nil)
    }

    private func matches(_ pattern: String, _ s: String) -> Bool {
        pattern.isEmpty || s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func cached(_ key: String, _ cache: ReferenceWritableKeyPath<RulesEngine, (at: Date, value: JSONValue?)>,
                        every: TimeInterval, _ fetch: @escaping () async -> JSONValue?) -> JSONValue? {
        if Date().timeIntervalSince(self[keyPath: cache].at) > every, !refreshing.contains(key) {
            refreshing.insert(key)
            Task {
                let v = await fetch()
                self.queue.async { self[keyPath: cache] = (Date(), v); self.refreshing.remove(key) }
            }
        }
        return self[keyPath: cache].value
    }

    /// Whether the rule's condition holds now, and a short description of what happened.
    private func condition(_ r: Rule) -> (Bool, String?) {
        let arg = r.arg.trimmingCharacters(in: .whitespaces)
        let num = Double(arg)
        switch r.when {
        case "sessionWaiting", "sessionBusy":
            let want = r.when == "sessionWaiting" ? "waiting" : "busy"
            let s = hub.latestSessions.first { $0.status == want && matches(arg, $0.project) }
            return (s != nil, s.map { "\($0.project)\($0.waitingFor.map { ": " + $0 } ?? "")" })
        case "mediaPlaying":
            guard let m = hub.latestMedia, m.playing, matches(arg, m.app ?? "") else { return (false, nil) }
            return (true, [m.title, m.artist].compactMap { $0 }.joined(separator: " – "))
        case "appRunning":
            let names = runningProcessNames().union(NSWorkspace.shared.runningApplications.compactMap(\.localizedName))
            let hit = names.first { matches(arg.isEmpty ? "^$" : arg, $0) }
            return (hit != nil, hit)
        case "appFront":
            let app = NSWorkspace.shared.frontmostApplication
            let n = app?.localizedName ?? ""
            return (!arg.isEmpty && (matches(arg, n) || matches(arg, app?.bundleIdentifier ?? "")), n)
        case "micInUse": return (OnAirService.micInUse(), "Microphone")
        case "cameraInUse": return (OnAirService.cameraInUse(), "Camera")
        case "calendarEvent":
            let t = hub.services.agenda.eventNow(matching: arg)
            return (t != nil, t)
        case "obsLive":
            let s = hub.services.obs.status
            return (s.streaming || s.recording, s.streaming ? "Streaming" : "Recording")
        case "cpuAbove":
            guard let c = hub.latestStats?.cpu else { return (false, nil) }
            return (c >= (num ?? 90), "\(Int(c)) %")
        case "tempAbove":
            guard let t = hub.latestStats?.cpuTemp else { return (false, nil) }
            return (t >= (num ?? 85), "\(Int(t)) °C")
        case "phoneTemp":
            let hot = hub.services.care.phoneReports.first { Date().timeIntervalSince($0.at) < 180 && ($0.temp ?? 0) >= (num ?? 40) }
            return (hot != nil, hot.map { "\(Int($0.temp ?? 0)) °C" })
        case "away":
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            return (idle >= (num ?? 10) * 60, "\(Int(idle / 60)) min")
        case "timeBetween":
            return (Self.timeBetween(arg, Date()), arg)
        case "pushValue":
            return pushCondition(arg)
        case "pushStale":
            let p = arg.split(separator: " ").map(String.init)
            guard let key = p.first else { return (false, nil) }
            let secs = Double(p.count > 1 ? p[1] : "300") ?? 300
            let last = hub.services.push.lastUpdate(key)
            if hub.services.push.value(key) == nil { return (ProcessInfo.processInfo.systemUptime > secs, "\(key) missing") }
            return (Date().timeIntervalSince(last ?? .distantPast) >= secs, "\(key) quiet")
        case "quotaAbove":
            let q = cached("quotas", \.quotaCache, every: 300) { await self.hub.services.quotas.sample("quotas") }
            for p in q?["providers"]?.array ?? [] {
                for w in p["windows"]?.array ?? [] where (w["used"]?.number ?? 0) >= (num ?? 90) {
                    return (true, "\(p["name"]?.string ?? "") \(w["label"]?.string ?? ""): \(Int(w["used"]?.number ?? 0)) %")
                }
            }
            return (false, nil)
        case "reviewRequested", "ciFailed":
            let g = cached("github", \.githubCache, every: 180) { await self.hub.services.github.sample("github") }
            if r.when == "reviewRequested", let first = g?["reviews"]?.array?.first {
                return (true, "\(first["repo"]?.string ?? "") #\(first["number"]?.string ?? "") \(first["title"]?.string ?? "")")
            }
            if r.when == "ciFailed", let bad = g?["mine"]?.array?.first(where: { $0["ci"]?.string == "FAILURE" }) {
                return (true, "\(bad["repo"]?.string ?? "") #\(bad["number"]?.string ?? "")")
            }
            return (false, nil)
        case "batteryLow":
            let b = cached("batteries", \.batteryCache, every: 300) { await BatteriesProvider().sample("batteries") }
            let low = b?["devices"]?.array?.first { ($0["pct"]?.number ?? 100) < (num ?? 15) }
            return (low != nil, low.map { "\($0["name"]?.string ?? "") \(Int($0["pct"]?.number ?? 0)) %" })
        case "netSlow":
            guard let s = hub.latestStats else { return (false, nil) }
            let slow = s.ping == nil || (s.ping ?? 0) > (num ?? 300)
            return (slow, s.ping.map { "\(Int($0)) ms" } ?? "offline")
        case "always":
            return (true, nil)
        default:
            return (false, nil)
        }
    }

    /// `key`, `key == v`, `key != v`, `key > n`, `key >= n`, `key < n`, `key <= n`.
    private func pushCondition(_ arg: String) -> (Bool, String?) {
        let ops = [">=", "<=", "!=", "==", ">", "<", "="]
        var key = arg, op = "", rhs = ""
        for o in ops {
            if let r = arg.range(of: o) {
                key = arg[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                op = o
                rhs = arg[r.upperBound...].trimmingCharacters(in: .whitespaces)
                break
            }
        }
        guard let v = hub.services.push.value(key)?["value"] else { return (false, nil) }
        let s = v.string ?? ""
        let d = "\(key) = \(s)"
        switch op {
        case "": return (!["", "0", "false", "off", "no"].contains(s.lowercased()), d)
        case "==", "=": return (s.caseInsensitiveCompare(rhs) == .orderedSame, d)
        case "!=": return (s.caseInsensitiveCompare(rhs) != .orderedSame, d)
        default:
            guard let a = v.number, let b = Double(rhs) else { return (false, nil) }
            switch op {
            case ">": return (a > b, d)
            case ">=": return (a >= b, d)
            case "<": return (a < b, d)
            default: return (a <= b, d)
            }
        }
    }
}
