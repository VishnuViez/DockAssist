import Darwin
import Foundation

// MARK: Quotas

/// AI plan limits: Claude (the Claude Code CLI's sign-in), Codex (its session logs) and anything CodexBar reports.
/// Topic `quotas`: `{providers: [{id, name, plan?, windows: [{label, used 0–100, resetsAt ms?, minutes?}], error?}]}`.
public final class QuotaService: DataProvider, @unchecked Sendable {
    public let name = "quotas"
    private let settings: () -> AgentSettings
    let home: URL

    init(settings: @escaping () -> AgentSettings, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.settings = settings; self.home = home
    }

    public func interval(_ topic: String) -> TimeInterval { 180 }

    public func sample(_ topic: String) async -> JSONValue? {
        let s = settings()
        var out: [JSONValue] = []
        if s.claudeQuotas { out.append(await claude()) }
        if s.codexQuotas, let c = codex() { out.append(c) }
        out += await codexBar(existing: Set(out.compactMap { $0["id"]?.string }))
        return ["providers": .array(out), "updated": .number(Double(nowMs()))]
    }

    func claudeToken() async -> (token: String, plan: String?, expires: Double?)? {
        var raw: Data?
        if let r = await runTool("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"],
                                 timeout: 10), r.status == 0 { raw = r.out }
        if raw == nil { raw = try? Data(contentsOf: home.appendingPathComponent(".claude/.credentials.json")) }
        guard let raw, let v = JSONValue.parse(raw.trimmedWhitespace), let o = v["claudeAiOauth"],
              let t = o["accessToken"]?.string else { return nil }
        return (t, o["subscriptionType"]?.string, o["expiresAt"]?.number)
    }

    private var lastRefresh = Date.distantPast

    /// Claude Code doesn't always write a refreshed token back to the keychain; `claude auth status` does.
    private func refreshedClaudeToken() async -> (token: String, plan: String?, expires: Double?)? {
        let cred = await claudeToken()
        guard let e = cred?.expires, e < Date().timeIntervalSince1970 * 1000,
              Date().timeIntervalSince(lastRefresh) > 1800, let claude = ToolLocator.find("claude") else { return cred }
        lastRefresh = Date()
        _ = await runTool(claude, ["auth", "status"], timeout: 30)
        return await claudeToken() ?? cred
    }

    private func claude() async -> JSONValue {
        var p: [String: JSONValue] = ["id": "claude", "name": "Claude"]
        guard let cred = await refreshedClaudeToken() else {
            p["error"] = "Sign in to Claude Code on the Mac (run claude) to see plan limits."
            return .object(p)
        }
        p["plan"] = cred.plan.json
        if let e = cred.expires, e < Date().timeIntervalSince1970 * 1000 {
            p["error"] = "Claude Code's saved sign-in has expired; limits show again once Claude Code renews it (claude /login if it doesn't)."
            return .object(p)
        }
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage"),
              let (code, body) = await HTTP.json(url, headers: ["Authorization": "Bearer \(cred.token)",
                                                               "anthropic-beta": "oauth-2025-04-20",
                                                               "User-Agent": "DockAssist"]) else {
            p["error"] = "Couldn't reach Anthropic."
            return .object(p)
        }
        guard code == 200, let body else {
            p["error"] = .string(code == 401 ? "The Claude Code sign-in expired. Run claude on the Mac." : "Anthropic answered \(code).")
            return .object(p)
        }
        var windows: [JSONValue] = []
        for (key, label, minutes) in [("five_hour", "5 hours", 300), ("seven_day", "Week", 10080),
                                      ("seven_day_opus", "Week · Opus", 10080),
                                      ("seven_day_sonnet", "Week · Sonnet", 10080)] {
            guard let w = body[key], let used = w["utilization"]?.number else { continue }
            windows.append(["label": .string(label), "used": .number(used), "minutes": .number(Double(minutes)),
                            "resetsAt": isoMs(w["resets_at"]?.string).json])
        }
        if let extra = body["extra_usage"], extra["is_enabled"] == .bool(true), let used = extra["utilization"]?.number {
            windows.append(["label": "Extra usage", "used": .number(used)])
        }
        p["windows"] = .array(windows)
        return .object(p)
    }

    /// The newest `rate_limits` in Codex's rollout logs (written with every turn).
    func codex() -> JSONValue? {
        let root = home.appendingPathComponent(".codex/sessions")
        guard let newest = CodexLogs.recentRollouts(root, within: 7 * 86400).first,
              let lines = CodexLogs.tail(newest, bytes: 400_000) else { return nil }
        for line in lines.reversed() {
            guard line.contains("rate_limits"), let v = JSONValue.parse(Data(line.utf8)),
                  let rl = v["payload"]?["rate_limits"] ?? v["payload"]?["info"]?["rate_limits"] else { continue }
            let at = isoMs(v["timestamp"]?.string) ?? Double(nowMs())
            var windows: [JSONValue] = []
            for (key, fallback) in [("primary", "5 hours"), ("secondary", "Week")] {
                guard let w = rl[key], let used = w["used_percent"]?.number else { continue }
                let minutes = w["window_minutes"]?.number
                var resets: Double?
                if let r = w["resets_at"]?.number { resets = r * 1000 }
                else if let r = w["resets_in_seconds"]?.number { resets = at + r * 1000 }
                let label = minutes.map { $0 >= 10000 ? "Week" : $0 >= 1440 ? "Day" : "\(Int($0 / 60)) hours" } ?? fallback
                windows.append(["label": .string(label), "used": .number(used), "minutes": minutes.json,
                                "resetsAt": resets.json])
            }
            if windows.isEmpty { continue }
            return ["id": "codex", "name": "Codex", "windows": .array(windows), "asOf": .number(at)]
        }
        return nil
    }

    /// `codexbar usage --json`, read leniently: any provider objects with used/limit percentages.
    private func codexBar(existing: Set<String>) async -> [JSONValue] {
        guard let bin = ToolLocator.find("codexbar"),
              let r = await runTool(bin, ["usage", "--json"], timeout: 30), r.status == 0,
              let v = JSONValue.parse(r.out) else { return [] }
        let list = v.array ?? v["providers"]?.array ?? v.object.map { o in o.map { k, v in
            var x = v.object ?? [:]; x["id"] = x["id"] ?? .string(k); return JSONValue.object(x) } } ?? []
        var out: [JSONValue] = []
        for p in list {
            guard let id = (p["provider"] ?? p["id"])?.string?.lowercased(), !existing.contains(id) else { continue }
            var windows: [JSONValue] = []
            for key in ["primary", "secondary", "tertiary", "session", "weekly"] {
                guard let w = p[key] ?? p["usage"]?[key] else { continue }
                guard let used = (w["usedPercent"] ?? w["used_percent"] ?? w["percent"])?.number else { continue }
                let resets = (w["resetsAt"] ?? w["resets_at"]).flatMap { $0.number.map { $0 > 1e11 ? $0 : $0 * 1000 } ?? isoMs($0.string) }
                windows.append(["label": .string((w["label"] ?? w["name"])?.string ?? key.capitalized),
                                "used": .number(used), "resetsAt": resets.json,
                                "minutes": (w["windowMinutes"] ?? w["window_minutes"])?.number.json ?? .null])
            }
            if windows.isEmpty { continue }
            out.append(["id": .string(id), "name": .string((p["name"] ?? p["displayName"])?.string ?? id.capitalized),
                        "windows": .array(windows), "source": "codexbar"])
        }
        return out
    }
}

/// ISO-8601 (with or without fractions) → epoch ms.
public func isoMs(_ s: String?) -> Double? {
    guard let s else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d.timeIntervalSince1970 * 1000 }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s).map { $0.timeIntervalSince1970 * 1000 }
}

extension Data {
    var trimmedWhitespace: Data {
        Data(String(decoding: self, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).utf8)
    }
}

enum CodexLogs {
    /// Rollout files modified within `within` seconds, newest first.
    static func recentRollouts(_ root: URL, within: TimeInterval) -> [URL] {
        var out: [(URL, Date)] = []
        let cal = Calendar.current
        let fm = FileManager.default
        // Logs live in YYYY/MM/DD folders; look at the last 8 days only.
        for back in 0..<8 {
            guard let day = cal.date(byAdding: .day, value: -back, to: Date()) else { continue }
            let c = cal.dateComponents([.year, .month, .day], from: day)
            let dir = root.appendingPathComponent(String(format: "%04d/%02d/%02d", c.year!, c.month!, c.day!))
            for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            where f.lastPathComponent.hasPrefix("rollout-") && f.pathExtension == "jsonl" {
                let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if Date().timeIntervalSince(m) < within { out.append((f, m)) }
            }
        }
        return out.sorted { $0.1 > $1.1 }.map(\.0)
    }

    static func tail(_ url: URL, bytes: Int) -> [String]? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? h.seek(toOffset: start)
        guard let d = try? h.readToEnd() else { return nil }
        var lines = String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return lines
    }

    static func head(_ url: URL, bytes: Int = 64_000) -> [String] {
        guard let h = try? FileHandle(forReadingFrom: url), let d = try? h.read(upToCount: bytes) else { return [] }
        try? h.close()
        return String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)
    }
}

/// Names of running processes (for "is codex / opencode running").
public func runningProcessNames() -> Set<String> {
    let n = proc_listallpids(nil, 0)
    guard n > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(n) + 32)
    let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    var out = Set<String>()
    var buf = [CChar](repeating: 0, count: 256)
    for pid in pids.prefix(Int(max(0, got))) where pid > 0 {
        if proc_name(pid, &buf, UInt32(buf.count)) > 0 { out.insert(String(cString: buf)) }
    }
    return out
}

// MARK: Codex and OpenCode sessions

/// Sessions of other coding agents, listed with Claude Code's in the Sessions widget.
public final class OtherSessions: @unchecked Sendable {
    let home: URL
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    public func list() -> [Session] {
        let running = runningProcessNames()
        var out: [Session] = []
        if running.contains("codex") || running.contains(where: { $0.hasPrefix("codex-") }) { out += codex() }
        if running.contains("opencode") || running.contains(".opencode") { out += opencode() }
        return out
    }

    func codex() -> [Session] {
        let now = Date()
        var out: [Session] = []
        for f in CodexLogs.recentRollouts(home.appendingPathComponent(".codex/sessions"), within: 1800).prefix(6) {
            let mtime = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
            var id = f.deletingPathExtension().lastPathComponent, cwd = "", started: Double = 0
            for line in CodexLogs.head(f).prefix(5) {
                guard let v = JSONValue.parse(Data(line.utf8)), v["type"]?.string == "session_meta" else { continue }
                id = v["payload"]?["id"]?.string ?? id
                cwd = v["payload"]?["cwd"]?.string ?? ""
                started = isoMs(v["payload"]?["timestamp"]?.string ?? v["timestamp"]?.string) ?? 0
            }
            var model: String?, tin: Int64?, tout: Int64?, cached: Int64?, ctx: Int64?, win: Int64?, last: String?
            var finished = false
            for line in (CodexLogs.tail(f, bytes: 300_000) ?? []).reversed() {
                guard let v = JSONValue.parse(Data(line.utf8)), let p = v["payload"] else { continue }
                let type = p["type"]?.string
                if model == nil, v["type"]?.string == "turn_context" { model = p["model"]?.string }
                if tin == nil, type == "token_count", let info = p["info"], let u = info["total_token_usage"] {
                    tin = u["input_tokens"]?.number.map { Int64($0) }
                    tout = u["output_tokens"]?.number.map { Int64($0) }
                    cached = u["cached_input_tokens"]?.number.map { Int64($0) }
                    ctx = info["last_token_usage"]?["input_tokens"]?.number.map { Int64($0) }
                    win = info["model_context_window"]?.number.map { Int64($0) }
                }
                if last == nil, type == "function_call" || type == "custom_tool_call" { last = p["name"]?.string }
                if last == nil, type == "local_shell_call" { last = "shell" }
                if !finished, type == "task_complete" || type == "turn_aborted" { finished = true }
                if model != nil, tin != nil, last != nil { break }
            }
            let busy = !finished && now.timeIntervalSince(mtime) < 15
            let project = cwd.isEmpty ? "Codex" : URL(fileURLWithPath: cwd).lastPathComponent
            out.append(Session(id: "codex-" + id, tool: "codex", name: project, project: project, cwd: cwd,
                               status: busy ? "busy" : "idle", since: Int64(mtime.timeIntervalSince1970 * 1000),
                               startedAt: Int64(started), model: model, tokensIn: tin, tokensOut: tout,
                               cacheRead: cached, context: ctx, contextWindow: win, lastTool: last))
        }
        return out
    }

    func opencode() -> [Session] {
        let root = home.appendingPathComponent(".local/share/opencode/storage")
        let fm = FileManager.default
        var out: [Session] = []
        let now = Date().timeIntervalSince1970 * 1000
        for proj in (try? fm.contentsOfDirectory(at: root.appendingPathComponent("session"), includingPropertiesForKeys: nil)) ?? [] {
            for f in (try? fm.contentsOfDirectory(at: proj, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
                guard let v = (try? Data(contentsOf: f)).flatMap(JSONValue.parse), let id = v["id"]?.string,
                      let updated = v["time"]?["updated"]?.number, now - updated < 1_800_000 else { continue }
                let dir = v["directory"]?.string ?? ""
                var model: String?, tin: Int64 = 0, tout: Int64 = 0, cr: Int64 = 0, cw: Int64 = 0
                let msgDir = root.appendingPathComponent("message/\(id)")
                for m in ((try? fm.contentsOfDirectory(at: msgDir, includingPropertiesForKeys: nil)) ?? []).suffix(200) {
                    guard let mv = (try? Data(contentsOf: m)).flatMap(JSONValue.parse), mv["role"]?.string == "assistant"
                    else { continue }
                    model = mv["modelID"]?.string ?? model
                    tin += Int64(mv["tokens"]?["input"]?.number ?? 0)
                    tout += Int64(mv["tokens"]?["output"]?.number ?? 0)
                    cr += Int64(mv["tokens"]?["cache"]?["read"]?.number ?? 0)
                    cw += Int64(mv["tokens"]?["cache"]?["write"]?.number ?? 0)
                }
                out.append(Session(id: "opencode-" + id, tool: "opencode", name: v["title"]?.string ?? "OpenCode",
                                   project: URL(fileURLWithPath: dir).lastPathComponent, cwd: dir,
                                   status: now - updated < 10_000 ? "busy" : "idle", since: Int64(updated),
                                   startedAt: Int64(v["time"]?["created"]?.number ?? 0), model: model, tokensIn: tin,
                                   tokensOut: tout, cacheRead: cr, cacheWrite: cw))
            }
        }
        return out
    }
}

// MARK: GitHub

/// Review requests and the CI state of my open pull requests, through the GitHub CLI's own sign-in.
public final class GitHubService: DataProvider, @unchecked Sendable {
    public let name = "github"
    private let settings: () -> AgentSettings
    init(settings: @escaping () -> AgentSettings) { self.settings = settings }
    public func interval(_ topic: String) -> TimeInterval { 120 }

    static let query = """
    { viewer { login pullRequests(first: 12, states: OPEN, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes {
        number title url updatedAt isDraft reviewDecision repository { nameWithOwner }
        commits(last: 1) { nodes { commit { statusCheckRollup { state } } } } } } }
      search(query: "is:open is:pr review-requested:@me archived:false", type: ISSUE, first: 12) { nodes {
        ... on PullRequest { number title url updatedAt repository { nameWithOwner } author { login } } } } }
    """

    public func sample(_ topic: String) async -> JSONValue? {
        guard settings().githubEnabled else { return ["error": "GitHub is turned off in DockAssist's settings."] }
        guard let gh = ToolLocator.find("gh") else {
            return ["error": "Install the GitHub CLI on the Mac (brew install gh), then run gh auth login."]
        }
        guard let r = await runTool(gh, ["api", "graphql", "-f", "query=\(Self.query)"], timeout: 30) else {
            return ["error": "gh did not answer."]
        }
        guard r.status == 0, let v = JSONValue.parse(r.out), let data = v["data"] else {
            let msg = String(decoding: r.err, as: UTF8.self)
            return ["error": .string(msg.contains("auth login") ? "Run gh auth login on the Mac." : "gh: \(msg.prefix(160))")]
        }
        let mine: [JSONValue] = (data["viewer"]?["pullRequests"]?["nodes"]?.array ?? []).map { n in
            let ci = n["commits"]?["nodes"]?.array?.first?["commit"]?["statusCheckRollup"]?["state"]?.string
            return ["repo": n["repository"]?["nameWithOwner"] ?? .null, "number": n["number"] ?? .null,
                    "title": n["title"] ?? .null, "url": n["url"] ?? .null, "ci": ci.json,
                    "review": n["reviewDecision"] ?? .null, "draft": n["isDraft"] ?? .null,
                    "updated": isoMs(n["updatedAt"]?.string).json]
        }
        let reviews: [JSONValue] = (data["search"]?["nodes"]?.array ?? []).compactMap { n in
            guard n["number"] != nil else { return nil }
            return ["repo": n["repository"]?["nameWithOwner"] ?? .null, "number": n["number"] ?? .null,
                    "title": n["title"] ?? .null, "url": n["url"] ?? .null,
                    "author": n["author"]?["login"] ?? .null, "updated": isoMs(n["updatedAt"]?.string).json]
        }
        return ["user": data["viewer"]?["login"] ?? .null, "mine": .array(mine), "reviews": .array(reviews)]
    }
}

// MARK: llama-swap

/// A local llama-swap router: which models are loaded and what they are doing.
public final class LlamaSwapProvider: DataProvider, @unchecked Sendable {
    public let name = "llama"
    private let settings: () -> AgentSettings
    init(settings: @escaping () -> AgentSettings) { self.settings = settings }
    public func interval(_ topic: String) -> TimeInterval { 5 }

    public func sample(_ topic: String) async -> JSONValue? {
        var base = settings().llamaSwapURL.trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "http://127.0.0.1:8080" }
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/running"), let (code, v) = await HTTP.json(url, timeout: 4),
              code == 200, let v else {
            return ["error": .string("No llama-swap answering at \(base). Set its address in DockAssist's settings.")]
        }
        let running: [JSONValue] = (v["running"]?.array ?? []).map { m in
            ["model": m["model"] ?? .null, "state": m["state"] ?? .null, "ttl": m["ttl"] ?? .null,
             "cmd": .null, "proxy": .null]
        }
        var models: [JSONValue] = []
        if let mu = URL(string: base + "/v1/models"), let (c2, mv) = await HTTP.json(mu, timeout: 4), c2 == 200 {
            models = (mv?["data"]?.array ?? []).compactMap { $0["id"] }
        }
        return ["url": .string(base), "running": .array(running), "models": .array(models)]
    }
}

// MARK: Permission prompts

/// Claude Code permission prompts answered from the phone. A `PermissionRequest` hook (installed in
/// ~/.claude/settings.json when the user turns this on) posts each prompt to the webhook server, which holds the
/// request until a phone answers or the timeout passes; no answer leaves the normal prompt in the terminal.
public final class PromptService: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "prompts"
    public let target = "prompts"
    unowned let hub: Hub
    private let lock = NSLock()
    private var pending: [String: (info: JSONValue, done: (String?) -> Void)] = [:]

    init(hub: Hub) { self.hub = hub }

    public func interval(_ topic: String) -> TimeInterval { 0 }
    public func sample(_ topic: String) async -> JSONValue? { snapshot() }

    func start() {
        if hub.settings.value.prompts { _ = try? installHook() }
    }

    private func snapshot() -> JSONValue {
        .array(lock.withLock { pending.values.map(\.info) }.sorted { ($0["ts"]?.number ?? 0) < ($1["ts"]?.number ?? 0) })
    }

    /// Called by the webhook server with the hook's JSON; returns the hook's answer (nil = no answer).
    func ask(_ input: JSONValue) async -> String? {
        guard hub.settings.value.prompts, !hub.connectedPhones.isEmpty else { return nil }
        let id = randomHex(6)
        let tool = input["tool_name"]?.string ?? "a tool"
        let cwd = input["cwd"]?.string ?? ""
        let ti = input["tool_input"]
        let detail = ti?["command"]?.string ?? ti?["file_path"]?.string ?? ti?["url"]?.string ?? ti?["pattern"]?.string
            ?? ti?["description"]?.string ?? ""
        let info: JSONValue = ["id": .string(id), "tool": .string(tool), "detail": .string(String(detail.prefix(400))),
                               "project": .string(URL(fileURLWithPath: cwd).lastPathComponent), "cwd": .string(cwd),
                               "agent": "Claude Code", "ts": .number(Double(nowMs()))]
        let timeout = TimeInterval(max(10, hub.settings.value.promptTimeout))
        let decision: String? = await withCheckedContinuation { cont in
            var resumed = false
            let done: (String?) -> Void = { [weak self] d in
                guard let self else { return }
                let first: Bool = self.lock.withLock {
                    guard !resumed else { return false }
                    resumed = true
                    self.pending[id] = nil
                    return true
                }
                if first { cont.resume(returning: d); self.hub.push(self.name, self.snapshot()) }
            }
            lock.withLock { pending[id] = (info, done) }
            hub.push(name, snapshot())
            hub.notify(NotifyMsg(id: "prompt-" + id, title: "Claude Code wants to use \(tool)",
                                 text: detail.isEmpty ? nil : String(detail.prefix(160)), level: "warn", vibrate: true,
                                 wake: true, ts: nowMs()))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { done(nil) }
        }
        guard let decision else { return nil }
        let out: JSONValue = decision == "allow"
            ? ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]]]
            : ["hookSpecificOutput": ["hookEventName": "PermissionRequest",
                                      "decision": ["behavior": "deny", "message": "Denied from the DockAssist panel."]]]
        return (try? JSONEncoder().encode(out)).map { String(decoding: $0, as: UTF8.self) }
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        guard op == "answer", let id = args["id"], let d = args["decision"], d == "allow" || d == "deny" else {
            return .failure("Unknown prompt action.")
        }
        guard let p = lock.withLock({ pending[id] }) else { return .failure("That prompt was already answered.") }
        p.done(d)
        return .success(d == "allow" ? "Allowed" : "Denied")
    }

    // MARK: Hook installation

    var hookScript: URL { hub.paths.root.appendingPathComponent("bin/claude-permission-hook") }

    /// Writes the hook script and adds it to ~/.claude/settings.json (keeping everything else there).
    public func installHook() throws {
        let s = hub.settings.value
        let script = """
        #!/bin/sh
        # DockAssist: sends Claude Code permission prompts to the phone panel. No answer = the normal prompt.
        exec /usr/bin/curl -s --max-time \(s.promptTimeout + 5) -X POST -H 'Authorization: Bearer \(s.webhookKey)' \\
          -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:\(s.webhookPort)/hook/claude || exit 0
        """
        try FileManager.default.createDirectory(at: hookScript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(script.utf8).write(to: hookScript, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hookScript.path)
        try editClaudeSettings { hooks in
            var list = hooks["PermissionRequest"]?.array ?? []
            list.removeAll { ($0["hooks"]?.array ?? []).contains { $0["command"]?.string?.contains("DockAssist") == true } }
            list.append(["matcher": "*", "hooks": [["type": "command", "command": .string(self.hookScript.path),
                                                     "timeout": .number(Double(s.promptTimeout + 10))]]])
            hooks["PermissionRequest"] = .array(list)
        }
    }

    public func removeHook() throws {
        try editClaudeSettings { hooks in
            var list = hooks["PermissionRequest"]?.array ?? []
            list.removeAll { ($0["hooks"]?.array ?? []).contains { $0["command"]?.string?.contains("DockAssist") == true } }
            hooks["PermissionRequest"] = list.isEmpty ? nil : .array(list)
        }
    }

    private func editClaudeSettings(_ change: (inout [String: JSONValue]) -> Void) throws {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
        var root: [String: JSONValue] = [:]
        if let d = try? Data(contentsOf: url) {
            guard let o = JSONValue.parse(d)?.object else {
                throw NSError(domain: "DockAssist", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "~/.claude/settings.json isn't valid JSON; not changed."])
            }
            root = o
            try? d.write(to: url.appendingPathExtension("dockassist-backup"), options: .atomic)
        }
        var hooks = root["hooks"]?.object ?? [:]
        change(&hooks)
        root["hooks"] = hooks.isEmpty ? nil : .object(hooks)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try e.encode(JSONValue.object(root)).write(to: url, options: .atomic)
    }
}
