import Foundation
import Testing
@testable import DockAssistCore

@Suite struct ClaudeSessionsTests {
    func makeDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        return d
    }

    func line(_ obj: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: obj), as: UTF8.self) + "\n"
    }

    @Test func readsLiveSessionsWithUsage() throws {
        let dir = try makeDir()
        let cwd = "/Volumes/External/Projects/My App"
        try #"{"pid":4242,"sessionId":"s-1","cwd":"\#(cwd)","startedAt":1000,"name":"Build it","status":"busy","updatedAt":3000,"statusUpdatedAt":2500}"#
            .write(to: dir.appendingPathComponent("sessions/4242.json"), atomically: true, encoding: .utf8)
        try #"{"pid":9,"sessionId":"dead","cwd":"/x","status":"idle"}"#
            .write(to: dir.appendingPathComponent("sessions/9.json"), atomically: true, encoding: .utf8)
        let folder = dir.appendingPathComponent("projects/-Volumes-External-Projects-My-App")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let usage: [String: Any] = ["input_tokens": 10, "output_tokens": 100, "cache_read_input_tokens": 1000,
                                    "cache_creation_input_tokens": 50]
        var text = line(["type": "user", "timestamp": "2026-11-28T10:00:00.000Z",
                         "message": ["role": "user", "content": "<system-reminder>x</system-reminder>Do the thing"]])
        // One reply split over two records with the same id and usage: counted once.
        text += line(["type": "assistant", "message": ["id": "msg1", "model": "claude-opus-5-5", "usage": usage,
                                                       "content": [["type": "text", "text": "On it"]]]])
        text += line(["type": "assistant", "message": ["id": "msg1", "model": "claude-opus-5-5", "usage": usage,
                                                       "content": [["type": "tool_use", "name": "Bash", "input": [:]]]]])
        let file = folder.appendingPathComponent("s-1.jsonl")
        try text.write(to: file, atomically: true, encoding: .utf8)

        let reader = ClaudeSessions(claudeDir: dir, isAlive: { $0 == 4242 })
        var list = reader.list()
        #expect(list.count == 1)
        let s = try #require(list.first)
        #expect(s.id == "claude:s-1" && s.name == "Build it" && s.project == "My App" && s.status == "busy")
        #expect(s.since == 2500 && s.pid == 4242)
        #expect(s.model == "claude-opus-5-5" && s.tokensOut == 100 && s.cacheRead == 1000 && s.context == 1060)
        #expect(s.lastTool == "Bash")

        // Appended lines are read incrementally.
        let h = try FileHandle(forWritingTo: file)
        try h.seekToEnd()
        try h.write(contentsOf: Data(line(["type": "assistant", "message": ["id": "msg2", "usage": usage,
            "content": [["type": "tool_use", "name": "Edit", "input": [:]]]]]).utf8))
        try h.close()
        list = reader.list()
        #expect(list.first?.tokensOut == 200)
        #expect(list.first?.lastTool == "Edit")

        let detail = try #require(reader.detail(id: "claude:s-1", showConversation: true))
        #expect(detail.1.map(\.name) == ["Bash", "Edit"])
        #expect(detail.2.first?.text == "Do the thing")
        #expect(reader.detail(id: "claude:s-1", showConversation: false)?.2.isEmpty == true)
    }

    @Test func projectFolderNaming() {
        #expect(ClaudeSessions.projectFolder(for: "/Users/v/Desktop/Apps/MeetUTD (Campus Companion)")
            == "-Users-v-Desktop-Apps-MeetUTD--Campus-Companion-")
    }

    @Test func statusWords() {
        #expect(ClaudeSessions.normalize("busy") == "busy")
        #expect(ClaudeSessions.normalize("waiting") == "waiting")
        #expect(ClaudeSessions.normalize("something-new") == "idle")
    }
}

@Suite struct MediaTests {
    @Test func streamDiffsMerge() {
        let m = MediaService(adapter: nil)
        m.apply(["type": "data", "diff": false, "payload": [
            "title": "Nightcall", "artist": "Kavinsky", "playing": true, "durationMicros": 258_000_000,
            "elapsedTimeMicros": 61_500_000, "timestampEpochMicros": 1_795_862_400_000_000,
            "bundleIdentifier": "com.spotify.client", "artworkData": "AAAA", "artworkMimeType": "image/png"]])
        #expect(m.now?.title == "Nightcall" && m.now?.app == "Spotify" && m.now?.duration == 258)
        #expect(m.now?.elapsed == 61.5 && m.now?.at == 1_795_862_400_000)
        #expect(m.now?.artwork != nil && m.artwork?.mime == "image/png")
        m.apply(["type": "data", "diff": true, "payload": ["playing": false, "artist": NSNull()]])
        #expect(m.now?.playing == false && m.now?.artist == nil && m.now?.title == "Nightcall")
        m.apply(["type": "data", "diff": false, "payload": [:]])
        #expect(m.now == nil && m.artwork == nil)
    }
}

@Suite struct StatsTests {
    @Test func sampleLooksSane() throws {
        let s = SystemStats()
        _ = s.sample()
        Thread.sleep(forTimeInterval: 0.3)
        let x = s.sample()
        #expect((0...100).contains(x.cpu))
        #expect(!x.cores.isEmpty)
        #expect(x.memTotal > 0 && x.memUsed > 0 && x.memUsed <= x.memTotal)
        #expect(x.uptime > 0)
        #expect(!x.disks.isEmpty)
        #expect(x.netDown >= 0 && x.netUp >= 0)
    }

    @Test func icmpChecksum() {
        // Echo request, id 0x1234, seq 1, no payload: checksum 0xE5CA.
        #expect(Pinger.checksum([8, 0, 0, 0, 0x12, 0x34, 0, 1]) == 0xE5CA)
    }

    @Test func processesAreGroupedByApp() {
        let p = ProcessSampler()
        _ = p.sample()
        Thread.sleep(forTimeInterval: 0.2)
        let list = p.sample()
        #expect(!list.isEmpty)
        #expect(list.allSatisfy { $0.count >= 1 && $0.mem >= 0 })
    }
}
