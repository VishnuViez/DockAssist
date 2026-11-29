import Foundation
import Testing
@testable import DockAssistCore

/// A phone stand-in: a URLSession WebSocket that trusts only the pinned certificate fingerprint.
final class TestPhone: NSObject, URLSessionDelegate, @unchecked Sendable {
    let pin: String
    private var session: URLSession!
    private var task: URLSessionWebSocketTask!

    init(port: UInt16, pin: String) {
        self.pin = pin
        super.init()
        session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        task = session.webSocketTask(with: URL(string: "wss://127.0.0.1:\(port)/ws")!)
        task.resume()
    }

    func urlSession(_ s: URLSession, didReceive c: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard c.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = c.protectionSpace.serverTrust,
              let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              sha256Hex(SecCertificateCopyData(leaf) as Data) == pin else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func send(_ m: ToMac) async throws {
        try await task.send(.string(String(decoding: try m.encode(), as: UTF8.self)))
    }

    func receive() async throws -> ToPhone {
        switch try await task.receive() {
        case .string(let s): return try ToPhone.decode(Data(s.utf8))
        case .data(let d): return try ToPhone.decode(d)
        @unknown default: throw ProtocolError.unknownType("?")
        }
    }

    /// Reads until a message matches, skipping others (stats ticks etc.).
    func receive<T>(_ pick: (ToPhone) -> T?, max: Int = 50) async throws -> T {
        for _ in 0..<max { if let v = pick(try await receive()) { return v } }
        throw ProtocolError.unknownType("no match")
    }

    func close() { task.cancel(with: .goingAway, reason: nil); session.invalidateAndCancel() }
}

@Suite(.serialized) struct EndToEndTests {
    func makeHub(webhookPort: Int = 0) throws -> Hub {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("da-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // No USB side effects on real devices attached to this Mac, and no clash with a running DockAssist.
        try #"{"port":0,"webhookPort":\#(webhookPort),"usbAndroid":false,"usbIOS":false}"#
            .write(to: root.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let claude = root.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: claude.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        let hub = try Hub(paths: AgentPaths(root: root), adapter: nil, claudeDir: claude)
        hub.advertise = false
        try hub.start()
        for _ in 0..<50 where hub.boundPort == nil || hub.boundPort == 0 { Thread.sleep(forTimeInterval: 0.05) }
        return hub
    }

    let device = DeviceInfo(id: "d-test", name: "Test phone", model: "Sim", platform: "android", os: "15", app: "0.1.0")

    @Test func pairHelloSubscribeRun() async throws {
        let hub = try makeHub()
        defer { hub.stop() }
        let port = try #require(hub.boundPort)
        let link = hub.newPairLink()

        // Pair, then hello on the same connection.
        let phone = TestPhone(port: port, pin: hub.fingerprint)
        defer { phone.close() }
        try await phone.send(.pair(PairMsg(code: link.code, device: device)))
        let paired = try await phone.receive { if case .paired(let p) = $0 { return p } else { return nil } }
        #expect(paired.mac.id == hub.macInfo.id)
        try await phone.send(.hello(HelloMsg(token: paired.token, deviceId: device.id, proto: 1, app: "0.1.0")))
        let welcome = try await phone.receive { if case .welcome(let w) = $0 { return w } else { return nil } }
        #expect(welcome.layout.pages.map(\.id) == ["home", "system", "procs", "claude", "deck"])
        #expect(welcome.deck.contains { $0.id == "new-terminal" })

        // Sessions arrive at once, stats on the next tick: accept either order.
        try await phone.send(.subscribe(SubscribeMsg(topics: ["stats", "sessions"])))
        var stats: StatsSample?
        var sessions: [Session]?
        for _ in 0..<20 where stats == nil || sessions == nil {
            switch try await phone.receive() {
            case .stats(let m): stats = m.s
            case .sessions(let m): sessions = m.list
            default: break
            }
        }
        #expect((stats?.memTotal ?? 0) > 0)
        #expect(sessions?.isEmpty == true)

        // Unknown deck key and disabled kill both answer with an error ack.
        try await phone.send(.run(RunMsg(req: 1, id: "does-not-exist")))
        let ack = try await phone.receive { if case .ack(let a) = $0, a.req == 1 { return a } else { return nil } }
        #expect(!ack.ok)
        try await phone.send(.kill(KillMsg(req: 2, pid: 1)))
        let kill = try await phone.receive { if case .ack(let a) = $0, a.req == 2 { return a } else { return nil } }
        #expect(kill.error?.contains("turned off") == true)

        // A shell key runs on the Mac and its output comes back.
        hub.deck.update { $0.items.append(DeckItem(id: "echo", label: "Echo", emoji: nil, color: nil,
                                                    action: DeckAction(type: .shell, command: "echo hi", timeout: 5))) }
        let deckMsg = try await phone.receive { if case .deck(let d) = $0 { return d } else { return nil } }
        #expect(deckMsg.buttons.contains { $0.id == "echo" })
        try await phone.send(.run(RunMsg(req: 3, id: "echo")))
        let ran = try await phone.receive { if case .ack(let a) = $0, a.req == 3 { return a } else { return nil } }
        #expect(ran.ok && ran.output == "hi")

        // A second connection with the stored token works; a wrong token is refused.
        let again = TestPhone(port: port, pin: hub.fingerprint)
        defer { again.close() }
        try await again.send(.hello(HelloMsg(token: paired.token, deviceId: device.id, proto: 1, app: "0.1.0")))
        _ = try await again.receive { if case .welcome(let w) = $0 { return w } else { return nil } }
        let intruder = TestPhone(port: port, pin: hub.fingerprint)
        defer { intruder.close() }
        try await intruder.send(.hello(HelloMsg(token: "wrong", deviceId: device.id, proto: 1, app: "0.1.0")))
        let err = try await intruder.receive { if case .error(let e) = $0 { return e } else { return nil } }
        #expect(err.code == "unauthorized")
    }

    @Test func pairingCodeWorksOnce() async throws {
        let hub = try makeHub()
        defer { hub.stop() }
        let port = try #require(hub.boundPort)
        let code = hub.newPairLink().code
        let a = TestPhone(port: port, pin: hub.fingerprint)
        defer { a.close() }
        try await a.send(.pair(PairMsg(code: code, device: device)))
        _ = try await a.receive { if case .paired(let p) = $0 { return p } else { return nil } }
        let b = TestPhone(port: port, pin: hub.fingerprint)
        defer { b.close() }
        try await b.send(.pair(PairMsg(code: code, device: device)))
        let e = try await b.receive { if case .error(let e) = $0 { return e } else { return nil } }
        #expect(e.code == "bad_code")
    }

    @Test func wrongPinNeverConnects() async throws {
        let hub = try makeHub()
        defer { hub.stop() }
        let port = try #require(hub.boundPort)
        let phone = TestPhone(port: port, pin: String(repeating: "0", count: 64))
        defer { phone.close() }
        await #expect(throws: (any Error).self) {
            try await phone.send(.hello(HelloMsg(token: "x", deviceId: "d", proto: 1, app: "0")))
            _ = try await phone.receive()
        }
    }

    /// Data topics, widget actions, layout saving and a webhook reaching the phone.
    @Test func dataActionsLayoutsAndWebhooks() async throws {
        let webhookPort = Int.random(in: 30000...40000)
        let hub = try makeHub(webhookPort: webhookPort)
        defer { hub.stop() }
        let port = try #require(hub.boundPort)
        hub.register(PollingProvider("test", every: 1) { topic in ["topic": .string(topic), "n": 7] })

        let phone = TestPhone(port: port, pin: hub.fingerprint)
        defer { phone.close() }
        try await phone.send(.pair(PairMsg(code: hub.newPairLink().code, device: device)))
        let paired = try await phone.receive { if case .paired(let p) = $0 { return p } else { return nil } }
        try await phone.send(.hello(HelloMsg(token: paired.token, deviceId: device.id, proto: 1, app: "0.1.0")))
        let welcome = try await phone.receive { if case .welcome(let w) = $0 { return w } else { return nil } }
        #expect(welcome.caps.features == [])

        // A provider's topic arrives as a data message.
        try await phone.send(.subscribe(SubscribeMsg(topics: ["test", "push"])))
        let data = try await phone.receive { if case .data(let d) = $0, d.topic == "test" { return d } else { return nil } }
        #expect(data.value["n"]?.number == 7)

        // Unknown targets and switched-off controls answer with an error.
        try await phone.send(.act(ActMsg(req: 1, target: "nope", op: "x")))
        let a1 = try await phone.receive { if case .ack(let a) = $0, a.req == 1 { return a } else { return nil } }
        #expect(!a1.ok)
        try await phone.send(.act(ActMsg(req: 2, target: "type", op: "text", args: ["text": "hi"])))
        let a2 = try await phone.receive { if case .ack(let a) = $0, a.req == 2 { return a } else { return nil } }
        #expect(a2.error?.contains("turned off") == true)

        // The editor's layout is checked, stored per phone and sent in the next welcome.
        var bad = DefaultLayouts.standard
        bad.pages[0].land.append(Cell(id: "x", type: "clock", x: 10, y: 5, w: 4, h: 2))
        try await phone.send(.layoutSet(LayoutSetMsg(req: 3, layout: bad)))
        let a3 = try await phone.receive { if case .ack(let a) = $0, a.req == 3 { return a } else { return nil } }
        #expect(!a3.ok && a3.error?.contains("doesn't fit") == true)
        var good = DefaultLayouts.standard
        good.pages[0].name = "Desk"
        good.style = ["preset": "rounded"]
        try await phone.send(.layoutSet(LayoutSetMsg(req: 4, layout: good)))
        let a4 = try await phone.receive { if case .ack(let a) = $0, a.req == 4 { return a } else { return nil } }
        #expect(a4.ok)
        #expect(hub.layouts.layout(for: device.id).pages[0].name == "Desk")

        // A webhook from this Mac becomes a pushed value on the phone.
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(webhookPort)/push/temperature")!)
        r.httpMethod = "POST"
        r.httpBody = Data("21.5".utf8)
        var status = 0
        for _ in 0..<20 where status != 200 {
            status = ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode ?? 0
            if status != 200 { try await Task.sleep(nanoseconds: 100_000_000) }
        }
        #expect(status == 200)
        let pushed = try await phone.receive {
            if case .data(let d) = $0, d.topic == "push", d.value["values"]?["temperature"] != nil { return d } else { return nil }
        }
        #expect(pushed.value["values"]?["temperature"]?["value"]?.number == 21.5)

        // A goto webhook reaches the phone.
        var g = URLRequest(url: URL(string: "http://127.0.0.1:\(webhookPort)/goto/claude?countdown=0")!)
        g.httpMethod = "POST"
        _ = try await URLSession.shared.data(for: g)
        let goto = try await phone.receive { if case .goto(let m) = $0 { return m } else { return nil } }
        #expect(goto.page == "claude" && goto.countdown == 0)
    }
}
