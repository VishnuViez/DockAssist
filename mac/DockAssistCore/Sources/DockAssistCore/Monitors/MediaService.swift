import Foundation

/// Now Playing for the whole Mac.
///
/// Since macOS 15.4 MediaRemote only answers entitled processes; `/usr/bin/perl` is one, so the bundled
/// MediaRemoteAdapter (BSD-3-Clause, github.com/ungive/mediaremote-adapter) is loaded into perl and streams
/// JSON lines. When the adapter is missing or stops working, Music and Spotify are polled through AppleScript.
public final class MediaService: @unchecked Sendable {
    public struct Adapter: Sendable {
        public var script: URL
        public var framework: URL
        public init(script: URL, framework: URL) { self.script = script; self.framework = framework }
    }

    public private(set) var now: NowPlaying?
    public private(set) var artwork: ArtworkMsg?
    public var onChange: (@Sendable () -> Void)?

    private let adapter: Adapter?
    private let queue = DispatchQueue(label: "dockassist.media")
    private var process: Process?
    private var buffer = Data()
    private var merged: [String: Any] = [:]
    private var running = false
    private var fallbackTimer: DispatchSourceTimer?
    private var restarts = 0

    public init(adapter: Adapter?) { self.adapter = adapter }

    public var usesAdapter: Bool { adapter != nil && restarts < 5 }

    public func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            if usesAdapter { launchAdapter() } else { startFallback() }
        }
    }

    public func stop() {
        queue.async { [self] in
            running = false
            process?.terminate(); process = nil
            fallbackTimer?.cancel(); fallbackTimer = nil
        }
    }

    /// Sends a MediaRemote command through the adapter (0 play, 1 pause, 2 toggle, 4 next, 5 previous).
    public func send(command: Int) -> Bool {
        guard let adapter else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [adapter.script.path, adapter.framework.path, "send", String(command)]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    // MARK: Adapter stream

    private func launchAdapter() {
        guard running, let adapter else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [adapter.script.path, adapter.framework.path, "stream", "--micros", "--debounce=150"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            self?.queue.async { self?.consume(d) }
        }
        p.terminationHandler = { [weak self] _ in
            self?.queue.asyncAfter(deadline: .now() + 2) {
                guard let self, self.running else { return }
                self.restarts += 1
                self.merged = [:]
                if self.usesAdapter { self.launchAdapter() } else { self.startFallback() }
            }
        }
        do { try p.run(); process = p } catch { restarts = 5; startFallback() }
    }

    private func consume(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            apply(obj)
        }
    }

    /// Stream lines are `{"type":"data","diff":true,"payload":{…}}`; a diff payload only holds changed keys
    /// (null = removed). An empty, non-diff payload means nothing is playing.
    func apply(_ obj: [String: Any]) {
        guard (obj["type"] as? String) == "data" else { return }
        let payload = obj["payload"] as? [String: Any] ?? [:]
        if (obj["diff"] as? Bool) == true {
            for (k, v) in payload { if v is NSNull { merged[k] = nil } else { merged[k] = v } }
        } else {
            merged = payload
        }
        publish(Self.nowPlaying(from: merged), artworkData: merged["artworkData"] as? String,
                artworkMime: merged["artworkMimeType"] as? String)
    }

    /// Reads a `--micros` payload: durationMicros, elapsedTimeMicros, timestampEpochMicros.
    static func nowPlaying(from p: [String: Any]) -> NowPlaying? {
        guard let title = p["title"] as? String, !title.isEmpty else { return nil }
        func seconds(_ k: String) -> Double? { (p[k] as? NSNumber).map { $0.doubleValue / 1_000_000 } }
        let ts = (p["timestampEpochMicros"] as? NSNumber).map { Int64($0.doubleValue / 1000) }
            ?? Int64(Date().timeIntervalSince1970 * 1000)
        return NowPlaying(title: title, artist: p["artist"] as? String, album: p["album"] as? String,
                          app: p["parentApplicationBundleIdentifier"] as? String ?? p["bundleIdentifier"] as? String,
                          bundleId: p["bundleIdentifier"] as? String, playing: (p["playing"] as? Bool) ?? false,
                          duration: seconds("durationMicros"), elapsed: seconds("elapsedTimeMicros"), at: ts,
                          artwork: nil)
    }

    private func publish(_ np: NowPlaying?, artworkData: String?, artworkMime: String?) {
        var np = np
        if let artworkData, !artworkData.isEmpty, np != nil {
            let id = "a-" + String(sha256Hex(Data(artworkData.utf8)).prefix(12))
            if artwork?.id != id { artwork = ArtworkMsg(id: id, mime: artworkMime ?? "image/jpeg", data: artworkData) }
            np?.artwork = id
        } else if np == nil {
            artwork = nil
        } else {
            np?.artwork = artwork?.id
        }
        if let n = np { np?.app = Self.appName(bundleId: n.app) }
        guard np != now else { return }
        now = np
        onChange?()
    }

    static func appName(bundleId: String?) -> String? {
        guard let bundleId else { return nil }
        switch bundleId {
        case "com.apple.Music": return "Music"
        case "com.spotify.client": return "Spotify"
        case "com.apple.Safari": return "Safari"
        case "com.google.Chrome": return "Chrome"
        case "com.apple.podcasts": return "Podcasts"
        case "com.apple.TV": return "TV"
        default:
            return bundleId.split(separator: ".").last.map(String.init)?.capitalized
        }
    }

    // MARK: AppleScript fallback (Music, Spotify)

    private func startFallback() {
        guard fallbackTimer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 2)
        t.setEventHandler { [weak self] in self?.pollAppleScript() }
        t.resume()
        fallbackTimer = t
    }

    private func pollAppleScript() {
        for app in ["Spotify", "Music"] {
            let script = """
            if application "\(app)" is running then
              tell application "\(app)"
                if player state is stopped then return ""
                set t to current track
                return (name of t) & "\\n" & (artist of t) & "\\n" & (album of t) & "\\n" & ((duration of t) as string) & "\\n" & ((player position) as string) & "\\n" & ((player state) as string)
              end tell
            end if
            return ""
            """
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { continue }
            p.waitUntilExit()
            let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let f = s.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
            guard f.count >= 6, !f[0].isEmpty else { continue }
            var duration = Double(f[3].replacingOccurrences(of: ",", with: "."))
            if app == "Spotify", let d = duration { duration = d / 1000 }  // Spotify reports milliseconds
            let np = NowPlaying(title: f[0], artist: f[1], album: f[2], app: app,
                                bundleId: app == "Music" ? "com.apple.Music" : "com.spotify.client",
                                playing: f[5] == "playing", duration: duration,
                                elapsed: Double(f[4].replacingOccurrences(of: ",", with: ".")),
                                at: Int64(Date().timeIntervalSince1970 * 1000), artwork: nil)
            if np != now { now = np; onChange?() }
            return
        }
        if now != nil { now = nil; artwork = nil; onChange?() }
    }
}
