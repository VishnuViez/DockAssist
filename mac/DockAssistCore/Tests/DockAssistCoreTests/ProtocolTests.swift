import Foundation
import Testing
@testable import DockAssistCore

/// The fixtures in /protocol/fixtures are shared with the Kotlin app's tests.
enum Fixtures {
    static let root: URL = {
        var u = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { u.deleteLastPathComponent() }
        return u.appendingPathComponent("protocol/fixtures")
    }()

    static func files(_ dir: String) -> [URL] {
        let d = root.appendingPathComponent(dir)
        return ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
    }
}

@Suite struct ProtocolTests {
    @Test func toMacFixturesRoundTrip() throws {
        let files = Fixtures.files("to-mac")
        #expect(files.count >= 8)
        for f in files {
            let m = try ToMac.decode(Data(contentsOf: f))
            #expect(try ToMac.decode(m.encode()) == m, "\(f.lastPathComponent)")
        }
    }

    @Test func toPhoneFixturesRoundTrip() throws {
        let files = Fixtures.files("to-phone")
        #expect(files.count >= 16)
        for f in files {
            let m = try ToPhone.decode(Data(contentsOf: f))
            #expect(try ToPhone.decode(m.encode()) == m, "\(f.lastPathComponent)")
        }
    }

    @Test func encodedMessagesCarryTheirTag() throws {
        let d = try ToPhone.ack(AckMsg(req: 3, ok: true)).encode()
        let obj = try JSONSerialization.jsonObject(with: d) as? [String: Any]
        #expect(obj?["t"] as? String == "ack")
        #expect(obj?["req"] as? Int == 3)
    }

    @Test func unknownTypeIsRejected() {
        #expect(throws: ProtocolError.unknownType("nope")) { try ToMac.decode(Data(#"{"t":"nope"}"#.utf8)) }
    }

    @Test func welcomeFixtureFields() throws {
        guard case .welcome(let w) = try ToPhone.decode(Data(contentsOf: Fixtures.root.appendingPathComponent("to-phone/welcome.json")))
        else { Issue.record("not a welcome"); return }
        #expect(w.layout.pages.first?.land.first?.type == "clock")
        #expect(w.deck.first?.id == "new-terminal")
    }

    @Test func defaultLayoutFitsTheGrid() {
        for page in DefaultLayouts.standard.pages {
            for (cells, cols, rows) in [(page.land, 12, 6), (page.port, 6, 12)] {
                var used = Set<Int>()
                for c in cells {
                    #expect(c.x >= 0 && c.y >= 0 && c.x + c.w <= cols && c.y + c.h <= rows, "\(page.id)/\(c.id)")
                    for x in c.x..<(c.x + c.w) { for y in c.y..<(c.y + c.h) {
                        #expect(used.insert(y * cols + x).inserted, "overlap at \(page.id)/\(c.id)")
                    } }
                }
            }
        }
    }
}

@Suite struct PairingTests {
    let fp = String(repeating: "ab", count: 32)

    @Test func linkRoundTrip() {
        let link = PairLink(macId: "m-1", name: "Vishnu's Mac + Co", fingerprint: fp, code: "K7Q2-9FXA-M3TD", port: 8770,
                            hosts: ["192.168.1.20", "100.101.102.103"])
        #expect(PairLink.parse(link.url) == link)
    }

    @Test func linkRejectsBadFingerprintAndFiltersHosts() {
        #expect(PairLink.parse("dockassist://pair?v=1&id=m&name=n&fp=zz&code=c&port=1&hosts=") == nil)
        let l = PairLink.parse("dockassist://pair?v=1&id=m&name=n&fp=\(fp)&code=c&port=8770&hosts=8.8.8.8,10.0.0.5,172.32.0.1")
        #expect(l?.hosts == ["10.0.0.5"])
    }

    @Test func checkCodeFormat() {
        #expect(checkCode(fingerprint: "a1b2c3d4ffff") == "A1B2 C3D4")
    }

    @Test func hostRules() {
        #expect(HostRules.isAllowed("192.168.0.1"))
        #expect(HostRules.isAllowed("172.16.4.4"))
        #expect(!HostRules.isAllowed("172.15.4.4"))
        #expect(HostRules.isAllowed("100.64.0.1"))
        #expect(!HostRules.isAllowed("100.128.0.1"))
        #expect(!HostRules.isAllowed("example.com"))
        #expect(!HostRules.isAllowed("1.2.3"))
    }

    @Test func codesAreSingleUseAndExpire() {
        var t = Date(timeIntervalSince1970: 0)
        let codes = OneTimeCodes(lifetime: 300, now: { t })
        let a = codes.issue()
        #expect(a.count == 14)
        #expect(codes.claim(a) == .ok)
        #expect(codes.claim(a) == .unknown)
        let b = codes.issue()
        t = t.addingTimeInterval(301)
        #expect(codes.claim(b) == .expired)
    }

    @Test func deviceStoreAuthenticatesAndPersists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("devices.json")
        let store = DeviceStore(url: url)
        let dev = DeviceInfo(id: "d1", name: "Pixel", model: "Pixel 6", platform: "android", os: "15", app: "0.1.0")
        let token = store.add(dev)
        #expect(store.authenticate(deviceId: "d1", token: token) != nil)
        #expect(store.authenticate(deviceId: "d1", token: token + "x") == nil)
        #expect(store.authenticate(deviceId: "d2", token: token) == nil)
        let reloaded = DeviceStore(url: url)
        #expect(reloaded.authenticate(deviceId: "d1", token: token) != nil)
        let raw = try String(contentsOf: url, encoding: .utf8)
        #expect(!raw.contains(token), "token must not be stored in clear")
        reloaded.remove("d1")
        #expect(DeviceStore(url: url).all.isEmpty)
    }
}

@Suite struct ActionTests {
    @Test func parsesCombos() {
        #expect(KeyCombo.parse("cmd+shift+4") == KeyCombo(keyCode: 0x15, flags: [.maskCommand, .maskShift]))
        #expect(KeyCombo.parse("ctrl+opt+left")?.keyCode == 0x7B)
        #expect(KeyCombo.parse("F5")?.keyCode == 0x60)
        #expect(KeyCombo.parse("hyper+k") == nil)
        #expect(KeyCombo.parse("cmd+") == nil)
    }

    @Test func terminalScriptQuotesFolderAndCommand() {
        let line = TerminalScripts.shellLine(dir: "/tmp/it's here", command: "claude")
        #expect(line == "cd '/tmp/it'\\''s here' && claude")
        let script = TerminalScripts.terminal(dir: "/tmp/a\"b", command: nil)
        #expect(script.contains(#"do script "cd '/tmp/a\"b'""#))
    }

    @Test func shellActionReturnsOutputAndHonoursTimeout() async {
        let r = ActionRunner()
        let ok = await r.run(DeckAction(type: .shell, command: "echo hello", timeout: 5))
        #expect(ok == .success("hello"))
        let bad = await r.run(DeckAction(type: .shell, command: "exit 3", timeout: 5))
        #expect(!bad.ok)
        let slow = await r.run(DeckAction(type: .shell, command: "sleep 5", timeout: 0.5))
        #expect(slow.error?.hasPrefix("Stopped after") == true)
    }

    @Test func macroStopsAtFirstFailure() async {
        let r = ActionRunner()
        let m = DeckAction(type: .macro, steps: [
            DeckAction(type: .shell, command: "true", timeout: 5),
            DeckAction(type: .wait, waitMs: 10),
            DeckAction(type: .shell, command: "echo nope >&2; exit 1", timeout: 5),
            DeckAction(type: .shell, command: "echo never", timeout: 5),
        ])
        let res = await r.run(m)
        #expect(res.ok == false)
        #expect(res.error == "nope")
    }

    @Test func keysWithoutAccessibilityExplainWhy() async {
        let r = ActionRunner()
        r.isTrusted = { false }
        r.adapterSend = { _ in false }
        let res = await r.run(DeckAction(type: .keys, combo: "cmd+c"))
        #expect(res.error == ActionRunner.needsAccessibility)
        #expect(r.media("toggle").ok == false)
        var sent: Int32?
        r.isTrusted = { true }
        r.mediaSend = { sent = $0 }
        #expect(r.media("next").ok)
        #expect(sent == MediaKeys.next)
    }

    @Test func phoneNeverSeesCommands() throws {
        let d = try JSONEncoder().encode(Deck.starters.items.map(\.button))
        let list = try #require(try JSONSerialization.jsonObject(with: d) as? [[String: Any]])
        for b in list {
            #expect(Set(b.keys).isSubset(of: ["id", "label", "emoji", "color", "kind", "icon"]), "commands must stay on the Mac")
        }
        #expect(!String(decoding: d, as: UTF8.self).contains("cmd+shift"))
    }
}
