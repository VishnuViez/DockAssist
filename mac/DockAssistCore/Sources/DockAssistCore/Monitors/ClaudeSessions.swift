import Darwin
import Foundation

/// Running Claude Code sessions, read-only, from the status files Claude Code writes itself
/// (`~/.claude/sessions/<pid>.json`) plus usage from each session's transcript
/// (`~/.claude/projects/<folder>/<sessionId>.jsonl`), read incrementally.
public final class ClaudeSessions: @unchecked Sendable {
    private let claudeDir: URL
    private let isAlive: (Int32) -> Bool
    private var transcripts: [String: TranscriptState] = [:]
    private let lock = NSLock()

    public init(claudeDir: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"),
                isAlive: @escaping (Int32) -> Bool = ClaudeSessions.processAlive) {
        self.claudeDir = claudeDir
        self.isAlive = isAlive
    }

    public static func processAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    struct StatusFile: Decodable {
        var pid: Int32?
        var sessionId: String?
        var cwd: String?
        var startedAt: Int64?
        var name: String?
        var status: String?
        var waitingFor: String?
        var updatedAt: Int64?
        var statusUpdatedAt: Int64?
    }

    public func list() -> [Session] {
        let dir = claudeDir.appendingPathComponent("sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var out: [Session] = []
        var live = Set<String>()
        for f in files where f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f), let s = try? JSONDecoder().decode(StatusFile.self, from: data),
                  let sid = s.sessionId, let pid = s.pid ?? Int32(f.deletingPathExtension().lastPathComponent),
                  isAlive(pid) else { continue }
            live.insert(sid)
            let cwd = s.cwd ?? ""
            var session = Session(
                id: "claude:\(sid)", tool: "claude",
                name: (s.name?.isEmpty == false ? s.name! : (cwd as NSString).lastPathComponent),
                project: (cwd as NSString).lastPathComponent, cwd: cwd,
                status: Self.normalize(s.status), waitingFor: s.waitingFor,
                since: s.statusUpdatedAt ?? s.updatedAt ?? 0, startedAt: s.startedAt ?? 0, pid: pid)
            if let t = transcript(sessionId: sid, cwd: cwd) { t.apply(to: &session) }
            out.append(session)
        }
        lock.withLock { transcripts = transcripts.filter { live.contains($0.key) } }
        return out.sorted { ($0.status == "waiting" ? 0 : $0.status == "busy" ? 1 : 2, -$0.since)
            < ($1.status == "waiting" ? 0 : $1.status == "busy" ? 1 : 2, -$1.since) }
    }

    public func detail(id: String, showConversation: Bool) -> (Session, [ToolCount], [ChatLine])? {
        guard let s = list().first(where: { $0.id == id }) else { return nil }
        let sid = String(id.dropFirst("claude:".count))
        let state = lock.withLock { transcripts[sid] }
        let tools = (state?.toolCounts ?? [:]).map { ToolCount(name: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
        return (s, tools, showConversation ? (state?.recent ?? []) : [])
    }

    static func normalize(_ s: String?) -> String {
        switch s?.lowercased() {
        case "busy", "working", "running": return "busy"
        case "waiting", "needs_input", "permission": return "waiting"
        default: return "idle"
        }
    }

    /// Claude Code's project folder name: the cwd with every character outside [A-Za-z0-9-] turned into "-".
    static func projectFolder(for cwd: String) -> String {
        String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "-" })
    }

    private func transcript(sessionId: String, cwd: String) -> TranscriptState? {
        let projects = claudeDir.appendingPathComponent("projects")
        var url = projects.appendingPathComponent(Self.projectFolder(for: cwd)).appendingPathComponent("\(sessionId).jsonl")
        if !FileManager.default.fileExists(atPath: url.path) {
            // Fall back to a search, for folder-naming rules this code doesn't know.
            let dirs = (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
            guard let found = dirs.lazy.map({ $0.appendingPathComponent("\(sessionId).jsonl") })
                .first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
            url = found
        }
        return lock.withLock {
            var state = transcripts[sessionId] ?? TranscriptState()
            state.read(url)
            transcripts[sessionId] = state
            return state
        }
    }
}

/// Usage totals for one transcript, updated by reading only bytes appended since the last read.
struct TranscriptState {
    var offset: UInt64 = 0
    var pending = Data()
    var model: String?
    var tokensIn: Int64 = 0
    var tokensOut: Int64 = 0
    var cacheRead: Int64 = 0
    var cacheWrite: Int64 = 0
    var context: Int64?
    var lastTool: String?
    var toolCounts: [String: Int] = [:]
    var recent: [ChatLine] = []
    var seen = Set<String>()

    mutating func read(_ url: URL) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        if size < offset { self = TranscriptState() }  // rewritten: start over
        guard size > offset else { return }
        try? h.seek(toOffset: offset)
        // At most 8 MB per poll: a long session's transcript (tens of MB) is caught up over a few polls
        // instead of holding back the session list.
        let chunk = (try? h.read(upToCount: Int(min(size - offset, 8 << 20)))) ?? Data()
        offset += UInt64(chunk.count)
        pending.append(chunk)
        while let nl = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<nl]
            pending.removeSubrange(pending.startIndex...nl)
            ingest(line)
        }
    }

    mutating func ingest(_ line: Data) {
        guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let type = obj["type"] as? String else { return }
        let ts = (obj["timestamp"] as? String).flatMap(Self.parseDate) ?? 0
        if type == "assistant", let msg = obj["message"] as? [String: Any] {
            if let m = msg["model"] as? String, !m.hasPrefix("<") { model = m }
            let content = msg["content"] as? [[String: Any]] ?? []
            for block in content {
                if block["type"] as? String == "tool_use", let name = block["name"] as? String {
                    lastTool = name
                    toolCounts[name, default: 0] += 1
                } else if block["type"] as? String == "text", let text = block["text"] as? String {
                    remember(ChatLine(role: "assistant", text: text, ts: ts))
                }
            }
            // Each content block of one reply is its own record carrying the same usage: count it once.
            let id = (msg["id"] as? String) ?? (obj["requestId"] as? String) ?? UUID().uuidString
            if let u = msg["usage"] as? [String: Any], !seen.contains(id) {
                seen.insert(id)
                if seen.count > 4096 { seen.removeAll(keepingCapacity: true) }
                let i = int(u["input_tokens"]), o = int(u["output_tokens"])
                let cr = int(u["cache_read_input_tokens"]), cw = int(u["cache_creation_input_tokens"])
                tokensIn += i; tokensOut += o; cacheRead += cr; cacheWrite += cw
                context = i + cr + cw
            }
        } else if type == "user", let msg = obj["message"] as? [String: Any] {
            if let text = msg["content"] as? String {
                remember(ChatLine(role: "user", text: text, ts: ts))
            } else if let blocks = msg["content"] as? [[String: Any]] {
                for b in blocks where b["type"] as? String == "text" {
                    if let text = b["text"] as? String { remember(ChatLine(role: "user", text: text, ts: ts)) }
                }
            }
        }
    }

    private mutating func remember(_ line: ChatLine) {
        let cleaned = Self.clean(line.text)
        guard !cleaned.isEmpty else { return }
        recent.append(ChatLine(role: line.role, text: String(cleaned.prefix(600)), ts: line.ts))
        if recent.count > 8 { recent.removeFirst(recent.count - 8) }
    }

    /// Drops what Claude Code wraps around messages (system reminders, command markers).
    static func clean(_ s: String) -> String {
        var t = s
        for tag in ["system-reminder", "command-name", "command-message", "command-args", "local-command-stdout"] {
            while let r = t.range(of: "<\(tag)>"), let e = t.range(of: "</\(tag)>", range: r.upperBound..<t.endIndex) {
                t.removeSubrange(r.lowerBound..<e.upperBound)
            }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func apply(to s: inout Session) {
        s.model = model
        s.tokensIn = tokensIn; s.tokensOut = tokensOut; s.cacheRead = cacheRead; s.cacheWrite = cacheWrite
        s.context = context
        if let c = context { s.contextWindow = c > 200_000 || (model ?? "").contains("1m") ? 1_000_000 : 200_000 }
        s.lastTool = lastTool
    }

    private func int(_ v: Any?) -> Int64 { (v as? NSNumber)?.int64Value ?? 0 }

    nonisolated(unsafe) private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()

    static func parseDate(_ s: String) -> Int64? {
        iso.date(from: s).map { Int64($0.timeIntervalSince1970 * 1000) }
    }
}
