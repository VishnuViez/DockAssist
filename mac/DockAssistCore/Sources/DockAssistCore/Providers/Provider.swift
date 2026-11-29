import Foundation

/// Serves one data topic, or a family of them (`command:<key id>`, `camera:<name>`): the part before the first
/// colon is the provider's name. The hub samples a topic only while some connected phone shows a widget for it.
public protocol DataProvider: AnyObject, Sendable {
    var name: String { get }
    /// Seconds between samples of `topic` while it is wanted; 0 means the provider pushes on its own.
    func interval(_ topic: String) -> TimeInterval
    /// The topic's current value, or nil to send nothing this time. Called off the hub queue.
    func sample(_ topic: String) async -> JSONValue?
    /// The wanted topics of this provider changed (start or stop streams, connections, captures).
    func wanted(_ topics: Set<String>)
}

public extension DataProvider {
    func wanted(_ topics: Set<String>) {}
}

/// Handles `act` messages for one target. Every op checks the Mac's own settings; the phone sends only names and IDs.
public protocol ActionTarget: AnyObject, Sendable {
    var target: String { get }
    func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult
}

/// Something that can hand the phone an image by ID (Steam covers, photos, camera frames).
public protocol BlobSource: AnyObject, Sendable {
    /// ID prefix this source owns, e.g. `steam-`.
    var blobPrefix: String { get }
    func blob(_ id: String) async -> ArtworkMsg?
}

/// A provider that runs a closure on an interval: enough for most sources.
public final class PollingProvider: DataProvider, @unchecked Sendable {
    public let name: String
    private let every: TimeInterval
    private let body: @Sendable (String) async -> JSONValue?

    public init(_ name: String, every: TimeInterval, _ body: @escaping @Sendable (String) async -> JSONValue?) {
        self.name = name; self.every = every; self.body = body
    }

    public func interval(_ topic: String) -> TimeInterval { every }
    public func sample(_ topic: String) async -> JSONValue? { await body(topic) }
}

/// A topic's argument: `command:abc` → `abc`.
public func topicArgument(_ topic: String) -> String? {
    guard let i = topic.firstIndex(of: ":") else { return nil }
    return String(topic[topic.index(after: i)...])
}

public func topicName(_ topic: String) -> String {
    topic.split(separator: ":", maxSplits: 1).first.map(String.init) ?? topic
}

/// Milliseconds since 1970, the protocol's clock.
public func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

/// Runs a program and returns its standard output, or nil on failure / timeout. Never through a shell.
public func runTool(_ path: String, _ args: [String], timeout: TimeInterval = 20, env: [String: String]? = nil,
                    stdin: Data? = nil) async -> (status: Int32, out: Data, err: Data)? {
    await withCheckedContinuation { cont in
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            var e = ProcessInfo.processInfo.environment
            e["PATH"] = ToolLocator.searchPath
            if let env { e.merge(env) { _, b in b } }
            p.environment = e
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            let inPipe = stdin.map { _ in Pipe() }
            p.standardInput = inPipe ?? FileHandle.nullDevice
            do { try p.run() } catch { cont.resume(returning: nil); return }
            if let inPipe, let stdin {
                inPipe.fileHandleForWriting.write(stdin)
                try? inPipe.fileHandleForWriting.close()
            }
            let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
            // Read before waiting so a large output can't fill the pipe and stall the child.
            var o = Data(), r = Data()
            let g = DispatchGroup()
            g.enter(); DispatchQueue.global().async { o = out.fileHandleForReading.readDataToEndOfFile(); g.leave() }
            g.enter(); DispatchQueue.global().async { r = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
            p.waitUntilExit()
            g.wait()
            timer.cancel()
            cont.resume(returning: (p.terminationStatus, o, r))
        }
    }
}

/// Finds command-line tools. An app opened from Finder, the Dock or at login gets launchd's PATH
/// (/usr/bin:/bin:/usr/sbin:/sbin), so the search covers the PATH the user's login shell sets up as well as the usual
/// install folders. Tools in unusual places (an Android SDK on another drive, say) are only on that shell PATH.
public enum ToolLocator {
    static let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", NSHomeDirectory() + "/.local/bin",
                       NSHomeDirectory() + "/bin", "/Applications/Docker.app/Contents/Resources/bin",
                       "/opt/podman/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    private final class Shell: @unchecked Sendable {
        let lock = NSLock()
        var started = false, loaded = false
        var dirs: [String] = []
    }
    private static let shell = Shell()

    /// The shell's folders come first, so a tool resolves to the copy the user's terminal runs: two adb copies of
    /// different versions keep killing each other's server.
    static var allDirs: [String] {
        var seen = Set<String>()
        return (shell.lock.withLock { shell.dirs } + dirs).filter { seen.insert($0).inserted }
    }
    public static var searchPath: String { allDirs.joined(separator: ":") }
    /// Whether the login shell's PATH has been read (or given up on). Until then only the fixed folders are searched.
    public static var shellPathLoaded: Bool { shell.lock.withLock { shell.loaded } }

    public static func find(_ name: String) -> String? {
        allDirs.lazy.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Reads the login shell's PATH once, in the background.
    public static func loadShellPath() {
        let go = shell.lock.withLock { () -> Bool in
            defer { shell.started = true }
            return !shell.started
        }
        guard go else { return }
        DispatchQueue.global(qos: .utility).async {
            let found = readLoginShellPath()
            shell.lock.withLock { shell.dirs = found; shell.loaded = true }
        }
    }

    static var userShell: String {
        guard let pw = getpwuid(getuid()), let sh = pw.pointee.pw_shell else { return "/bin/zsh" }
        let s = String(cString: sh)
        return s.hasPrefix("/") ? s : "/bin/zsh"
    }

    /// Runs `shell -ilc`, falling back to `-lc`: many people set PATH in .zshrc, which only interactive shells read.
    /// The value is written to a file rather than stdout, so whatever the startup files print can't mix into it, and a
    /// shell that hangs is killed with SIGKILL, because interactive shells ignore SIGTERM.
    static func readLoginShellPath(shell: String = userShell, timeout: TimeInterval = 5) -> [String] {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("dockassist-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for flags in ["-ilc", "-lc"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: shell)
            p.arguments = [flags, #"printf '%s' "$PATH" > "$DOCKASSIST_PATH_OUT""#]
            var env = ProcessInfo.processInfo.environment
            env["DOCKASSIST_PATH_OUT"] = out.path
            p.environment = env
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            let done = DispatchSemaphore(value: 0)
            p.terminationHandler = { _ in done.signal() }
            guard (try? p.run()) != nil else { continue }
            if done.wait(timeout: .now() + timeout) == .timedOut {
                kill(p.processIdentifier, SIGKILL)
                _ = done.wait(timeout: .now() + 1)
                continue
            }
            if let s = try? String(contentsOf: out, encoding: .utf8) {
                let found = s.split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
                if !found.isEmpty { return found }
            }
        }
        return []
    }
}
