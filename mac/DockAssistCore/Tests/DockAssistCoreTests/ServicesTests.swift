import AppKit
import Foundation
import Testing
@testable import DockAssistCore

@Suite struct ServicesTests {
    @Test func jsonValueRoundTripsAndKeepsIntegers() throws {
        let v: JSONValue = ["a": 1, "b": 2.5, "c": "x", "d": [true, .null], "e": ["f": 3]]
        let d = try JSONEncoder().encode(v)
        #expect(String(decoding: d, as: UTF8.self).contains("\"a\":1"))
        #expect(try JSONDecoder().decode(JSONValue.self, from: d) == v)
        #expect(v["e"]?["f"]?.number == 3)
        #expect(JSONValue.string("42").number == 42)
    }

    @Test func layoutCheck() {
        #expect(LayoutCheck.problem(DefaultLayouts.standard) == nil)
        var l = DefaultLayouts.standard
        l.pages.append(l.pages[0])
        #expect(LayoutCheck.problem(l)?.contains("share the id") == true)
        var p = DefaultLayouts.standard
        p.pages[0].port.append(Cell(id: "z", type: "clock", x: 5, y: 0, w: 2, h: 1))
        #expect(LayoutCheck.problem(p)?.contains("doesn't fit") == true)
    }

    @Test func glob() {
        #expect(globMatch("light.*", "light.desk"))
        #expect(!globMatch("light.*", "switch.desk"))
        #expect(globMatch("*.desk*", "switch.desk_lamp"))
        #expect(globMatch("sensor.temp", "sensor.temp"))
    }

    @Test func settingLinesSkipCommentsAndBlanks() {
        #expect(settingLines("# x\nNews | HN | https://hnrss.org/frontpage\n\n Blog|https://a.b/feed ") ==
                [["News", "HN", "https://hnrss.org/frontpage"], ["Blog", "https://a.b/feed"]])
    }

    @Test func timeWindows() {
        let cal = Calendar.current
        let at = { (h: Int, m: Int) in cal.date(bySettingHour: h, minute: m, second: 0, of: Date())! }
        #expect(RulesEngine.timeBetween("22:00-07:00", at(23, 30)))
        #expect(RulesEngine.timeBetween("22:00-07:00", at(6, 59)))
        #expect(!RulesEngine.timeBetween("22:00-07:00", at(12, 0)))
        #expect(RulesEngine.timeBetween("09:00-18:00", at(9, 0)))
        #expect(!RulesEngine.timeBetween("09:00-18:00", at(18, 0)))
    }

    @Test func httpRequestParsing() throws {
        let raw = "POST /api/push/door?ttl=60 HTTP/1.1\r\nHost: x\r\nContent-Length: 4\r\nAuthorization: Bearer k\r\n\r\nopen"
        let r = try #require(HTTPRequest.parse(Data(raw.utf8)))
        #expect(r.method == "POST" && r.path == "/api/push/door" && r.query["ttl"] == "60")
        #expect(r.headers["authorization"] == "Bearer k" && String(decoding: r.body, as: UTF8.self) == "open")
        // Incomplete body: wait for more.
        #expect(HTTPRequest.parse(Data("POST / HTTP/1.1\r\nContent-Length: 10\r\n\r\nabc".utf8)) == nil)
    }

    @Test func pushStoreValuesAndExpiry() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("push-\(UUID().uuidString).json")
        let s = PushStore(url: url)
        s.set(key: "build", raw: Data(#"{"value":"passed","sub":"main"}"#.utf8), ttl: nil, source: "test")
        s.set(key: "temp", raw: Data("21.5".utf8), ttl: nil, source: "test")
        s.set(key: "door", raw: Data("open".utf8), ttl: nil, source: "test")
        #expect(s.value("build")?["sub"]?.string == "main")
        #expect(s.value("temp")?["value"]?.number == 21.5)
        #expect(s.value("door")?["value"]?.string == "open")
        s.delete("door")
        #expect(s.value("door") == nil)
        // Survives a restart.
        #expect(PushStore(url: url).value("build")?["value"]?.string == "passed")
    }

    @Test func oscMessagesArePaddedToFourBytes() {
        let m = OSC.message(address: "/scene/1", args: "1 0.5 hi")
        #expect(m.count % 4 == 0)
        #expect(m.prefix(8) == Data("/scene/1".utf8))
        #expect(m.range(of: Data(",ifs".utf8)) != nil)
    }

    @Test func vdfAndFeeds() {
        let vdf = "\"AppState\"\n{\n\t\"appid\"\t\t\"620\"\n\t\"name\"\t\t\"Portal 2\"\n}"
        #expect(VDF.flat(vdf)["name"] == "Portal 2")
        let rss = "<rss><channel><item><title>A &amp; B</title><link>https://x/1</link><pubDate>Fri, 27 Nov 2026 10:00:00 +0000</pubDate></item></channel></rss>"
        let items = FeedParser.parse(Data(rss.utf8))
        #expect(items.first?.title == "A & B" && items.first?.link == "https://x/1" && items.first?.date != nil)
        let atom = "<feed><entry><title>T</title><link rel=\"alternate\" href=\"https://y/2\"/><updated>2026-11-27T10:00:00Z</updated></entry></feed>"
        #expect(FeedParser.parse(Data(atom.utf8)).first?.link == "https://y/2")
    }

    @Test func valueFillsCommandsAndText() async {
        let r = await ActionRunner().run(DeckAction(type: .shell, command: "echo level={value}", timeout: 5), value: 42)
        #expect(r.output == "level=42")
    }

    @Test func rulesHaveExamplesForEveryCondition() {
        let conds = Set(Rule.conditions.map(\.0))
        #expect(Rule.examples.allSatisfy { conds.contains($0.when) })
        #expect(Rule.examples.allSatisfy { r in Rule.actions.contains { $0.0 == r.then } })
    }

    @Test func settingsFromAnOlderFileGetNewDefaults() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("s-\(UUID().uuidString).json")
        try Data(#"{"port":9000,"allowKill":true}"#.utf8).write(to: url)
        let s = FileBacked(url: url, default: { AgentSettings() }).value
        #expect(s.port == 9000 && s.allowKill && s.webhookPort == 8771 && !s.allowMouse && s.adbPath.isEmpty)
    }

    private func script(_ body: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("fake-shell")
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @Test func readsThePathALoginShellSetsUp() throws {
        // Stands in for zsh: gets [flags, command], prints junk like a chatty .zshrc, then runs the command.
        let shell = try script(#"echo "Welcome back"; PATH="/sdk/platform-tools:relative:/opt/homebrew/bin"; eval "$2""#)
        #expect(ToolLocator.readLoginShellPath(shell: shell.path) == ["/sdk/platform-tools", "/opt/homebrew/bin"])
    }

    @Test func givesUpOnAShellThatHangs() throws {
        let shell = try script("trap '' TERM; sleep 30")
        let start = Date()
        #expect(ToolLocator.readLoginShellPath(shell: shell.path, timeout: 0.5).isEmpty)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func adbPathAcceptsTheToolOrItsFolders() throws {
        let sdk = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let tools = sdk.appendingPathComponent("platform-tools")
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        let adb = tools.appendingPathComponent("adb")
        try Data("#!/bin/sh\n".utf8).write(to: adb)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adb.path)
        #expect(USBService.adbPath(adb.path) == adb.path)
        #expect(USBService.adbPath(tools.path) == adb.path)
        #expect(USBService.adbPath(" \(sdk.path) ") == adb.path)
        #expect(USBService.adbPath(sdk.path + "/missing") == nil)
    }

    @Test func deckIconsAreRealSFSymbols() {
        #expect(DeckIcons.all.count >= 60)
        for icon in DeckIcons.all {
            #expect(NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil) != nil, "\(icon.name) → \(icon.symbol)")
        }
        #expect(Set(DeckIcons.all.map(\.name)).count == DeckIcons.all.count)
    }

    @Test func starterKeysUseIconsNotEmoji() {
        for item in Deck.starters.items {
            #expect(item.emoji == nil && DeckIcons.symbol(item.icon) != nil, "\(item.id)")
            #expect(item.button.icon == item.icon)
        }
    }

    @Test func savedEmojiKeysBecomeIcons() {
        let old = Deck(items: [
            DeckItem(id: "new-claude", label: "New Claude session", emoji: "✳️", color: nil, action: DeckAction(type: .newTerminal)),
            DeckItem(id: "mine", label: "Mine", emoji: "🦄", color: nil, action: DeckAction(type: .newTerminal)),
            DeckItem(id: "picked", label: "Picked", icon: "star", color: nil, action: DeckAction(type: .newTerminal)),
        ])
        let new = old.withIcons()
        #expect(new.items[0].icon == "sparkle" && new.items[0].emoji == nil)
        #expect(new.items[1].icon == nil && new.items[1].emoji == "🦄", "an emoji someone typed is left alone")
        #expect(new.items[2] == old.items[2])
        #expect(Deck.emojiIcons.values.allSatisfy { DeckIcons.symbol($0) != nil })
    }
}
