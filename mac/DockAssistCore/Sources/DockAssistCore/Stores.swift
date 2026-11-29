import Foundation

// MARK: Settings

public struct AgentSettings: Codable, Equatable, Sendable {
    public var port: Int = 8770
    /// Lets phones end processes from the Processes widget.
    public var allowKill: Bool = false
    /// Sends the last few messages of a Claude Code conversation with session details.
    public var showConversation: Bool = false
    public var pingHost: String = "1.1.1.1"

    // Phone controls (each off until turned on here)
    public var allowMouse: Bool = false
    public var allowTyping: Bool = false
    public var allowPower: Bool = false
    public var allowDocker: Bool = false
    public var allowSteamLaunch: Bool = false

    // AI & code
    public var claudeQuotas: Bool = true
    public var codexQuotas: Bool = true
    public var githubEnabled: Bool = true
    public var llamaSwapURL: String = ""
    /// Claude Code permission prompts answered from the phone (installs a hook in ~/.claude/settings.json).
    public var prompts: Bool = false
    public var promptTimeout: Int = 90

    // Integrations
    public var haURL: String = ""
    public var haToken: String = ""
    /// Entity IDs or patterns (`light.*`) the phone may see and switch, one per line.
    public var haEntities: String = ""
    public var obsEnabled: Bool = false
    public var obsURL: String = "ws://127.0.0.1:4455"
    public var obsPassword: String = ""
    public var discordEnabled: Bool = false
    public var discordClientId: String = ""
    public var discordClientSecret: String = ""
    public var mqttEnabled: Bool = false
    public var mqttHost: String = ""
    public var mqttPort: Int = 1883
    public var mqttTLS: Bool = false
    public var mqttUser: String = ""
    public var mqttPassword: String = ""
    /// Topics whose messages become pushed values, one per line (`+` and `#` allowed).
    public var mqttTopics: String = ""
    /// Publish the Mac's stats to `dockassist/<mac id>/state` every 10 s.
    public var mqttPublish: Bool = false
    public var webhookPort: Int = 8771
    /// Accept webhooks from other machines (with the key) as well as from this Mac.
    public var webhookLAN: Bool = false
    public var webhookKey: String = ""
    /// News feeds, one per line: `Category | Name | URL` or `Name | URL`.
    public var feeds: String = ""
    public var feedsOpenOnMac: Bool = false
    public var photosFolder: String = "~/Pictures"
    /// IP cameras, one per line: `Name | rtsp://… [| udp] [| fps]`.
    public var cameras: String = ""
    public var ffmpegPath: String = ""
    /// Extra radio stations, one per line: `Name | https://…`.
    public var stations: String = ""
    /// App console: bundle ID → deck key IDs shown while that app is in front.
    public var appProfiles: [String: [String]] = [:]
    public var rules: [Rule] = []
    /// Seconds a rule or webhook counts down before switching a phone's page.
    public var countdown: Int = 3
    /// Battery care: keep the phone between these levels by switching its power with two deck keys.
    public var careLow: Int = 50
    public var careHigh: Int = 80
    public var careOnKey: String = ""
    public var careOffKey: String = ""
    public var careEnabled: Bool = false
    /// USB: `adb reverse` for Android phones; usbmuxd for iPhones.
    public var usbAndroid: Bool = true
    public var usbIOS: Bool = true
    /// adb, its platform-tools folder or the SDK folder; empty = find it.
    public var adbPath: String = ""

    public init() {}
}

/// A small JSON-file-backed value with change notification.
public final class FileBacked<Value: Codable & Equatable & Sendable>: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var current: Value
    private var observers: [(Value) -> Void] = []

    public init(url: URL, default makeDefault: () -> Value) {
        self.url = url
        let fallback = makeDefault()
        if let data = try? Data(contentsOf: url), let v = try? JSONDecoder().decode(Value.self, from: data) {
            current = v
        } else if let data = try? Data(contentsOf: url), let stored = JSONValue.parse(data)?.object,
                  case .object(var merged) = JSONValue.from(fallback) {
            // A file from an older version lacks the newer keys: fill them from the defaults.
            for (k, v) in stored { merged[k] = v }
            current = (try? JSONDecoder().decode(Value.self, from: JSONEncoder().encode(JSONValue.object(merged))))
                ?? fallback
        } else {
            current = fallback
        }
    }

    public var value: Value { lock.withLock { current } }

    public func update(_ change: (inout Value) -> Void) {
        let (new, obs): (Value, [(Value) -> Void]) = lock.withLock {
            var v = current
            change(&v)
            guard v != current else { return (current, []) }
            current = v
            save(v)
            return (v, observers)
        }
        obs.forEach { $0(new) }
    }

    public func observe(_ f: @escaping (Value) -> Void) { lock.withLock { observers.append(f) } }

    private func save(_ v: Value) {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? e.encode(v) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        // Settings hold integration passwords and tokens.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

// MARK: Layouts

public enum DefaultLayouts {
    private static func c(_ id: String, _ type: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int,
                          _ opts: [String: String] = [:]) -> Cell {
        Cell(id: id, type: type, x: x, y: y, w: w, h: h, opts: opts)
    }

    /// The built-in pages: Home, System, GPU & processes, Claude, Deck. Landscape 12 × 6, portrait 6 × 12.
    public static let standard = Layout(pages: [
        Page(id: "home", name: "Home",
             land: [c("clock", "clock", 0, 0, 4, 4), c("media", "media", 4, 0, 8, 4),
                    c("cpu", "stat", 0, 4, 3, 2, ["metric": "cpu"]), c("gpu", "stat", 3, 4, 3, 2, ["metric": "gpu"]),
                    c("ram", "stat", 6, 4, 3, 2, ["metric": "ram"]), c("net", "stat", 9, 4, 3, 2, ["metric": "net"])],
             port: [c("clock", "clock", 0, 0, 6, 3), c("media", "media", 0, 3, 6, 5),
                    c("cpu", "stat", 0, 8, 3, 2, ["metric": "cpu"]), c("gpu", "stat", 3, 8, 3, 2, ["metric": "gpu"]),
                    c("ram", "stat", 0, 10, 3, 2, ["metric": "ram"]), c("net", "stat", 3, 10, 3, 2, ["metric": "net"])]),
        Page(id: "system", name: "System",
             land: [c("chart", "chart", 0, 0, 8, 3, ["metrics": "cpu,gpu,ram"]),
                    c("gcpu", "gauge", 8, 0, 2, 3, ["metric": "cpu"]), c("gram", "gauge", 10, 0, 2, 3, ["metric": "ram"]),
                    c("meters", "meters", 0, 3, 6, 3), c("top", "topprocs", 6, 3, 6, 3, ["sort": "cpu"])],
             port: [c("chart", "chart", 0, 0, 6, 3, ["metrics": "cpu,gpu,ram"]),
                    c("gcpu", "gauge", 0, 3, 3, 3, ["metric": "cpu"]), c("gram", "gauge", 3, 3, 3, 3, ["metric": "ram"]),
                    c("meters", "meters", 0, 6, 6, 3), c("top", "topprocs", 0, 9, 6, 3, ["sort": "cpu"])]),
        Page(id: "procs", name: "GPU & processes",
             land: [c("gpu", "gpu", 0, 0, 4, 6), c("net", "chart", 4, 0, 8, 2, ["metrics": "down,up"]),
                    c("procs", "processes", 4, 2, 8, 4)],
             port: [c("gpu", "gpu", 0, 0, 6, 4), c("net", "chart", 0, 4, 6, 2, ["metrics": "down,up"]),
                    c("procs", "processes", 0, 6, 6, 6)]),
        Page(id: "claude", name: "Claude",
             land: [c("sessions", "sessions", 0, 0, 12, 6)],
             port: [c("sessions", "sessions", 0, 0, 6, 12)]),
        Page(id: "deck", name: "Deck",
             land: [c("deck", "shortcuts", 0, 0, 12, 6, ["columns": "4"])],
             port: [c("deck", "shortcuts", 0, 0, 6, 12, ["columns": "3"])]),
    ])
}

/// One layout per phone (`layouts/<deviceId>.json`); a phone without its own file gets the built-in pages.
public final class LayoutStore: @unchecked Sendable {
    private let paths: AgentPaths
    public init(paths: AgentPaths) { self.paths = paths }

    public func layout(for deviceId: String) -> Layout {
        let url = paths.layout(for: deviceId)
        if let data = try? Data(contentsOf: url), let l = try? JSONDecoder().decode(Layout.self, from: data) { return l }
        return DefaultLayouts.standard
    }

    public func save(_ layout: Layout, for deviceId: String) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: paths.layouts, withIntermediateDirectories: true)
        try e.encode(layout).write(to: paths.layout(for: deviceId), options: .atomic)
    }
}

// MARK: Control Deck

/// What a deck key does. One flat struct (rather than an enum) so the Settings editor can bind fields directly.
public struct DeckAction: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case openApp, openURL, newTerminal, keys, text, shell, macro, wait, builtin, midi, osc, sound
    }

    public var type: Kind
    /// openApp: app name, bundle ID or path. newTerminal: Terminal, iTerm or Ghostty.
    public var app: String?
    public var url: String?
    /// newTerminal: folder to start in (`~` allowed).
    public var dir: String?
    /// shell: the zsh command. newTerminal: a command to run in the new window.
    public var command: String?
    /// keys: e.g. `cmd+shift+4`.
    public var combo: String?
    public var text: String?
    /// shell: seconds before the command is stopped.
    public var timeout: Double?
    public var steps: [DeckAction]?
    public var waitMs: Int?
    /// builtin: see `ActionRunner.builtins`.
    public var name: String?
    /// midi: channel 1–16 and a note (with velocity) or a control change (with value).
    public var channel: Int?
    public var note: Int?
    public var cc: Int?
    public var velocity: Int?
    /// osc: UDP host, port, address (`/scene/1`) and space-separated arguments (numbers or text).
    public var host: String?
    public var port: Int?
    public var address: String?
    public var args: String?
    /// sound: an audio file to play on the Mac (soundboard).
    public var file: String?

    public init(type: Kind, app: String? = nil, url: String? = nil, dir: String? = nil, command: String? = nil,
                combo: String? = nil, text: String? = nil, timeout: Double? = nil, steps: [DeckAction]? = nil,
                waitMs: Int? = nil, name: String? = nil, channel: Int? = nil, note: Int? = nil, cc: Int? = nil,
                velocity: Int? = nil, host: String? = nil, port: Int? = nil, address: String? = nil,
                args: String? = nil, file: String? = nil) {
        self.type = type; self.app = app; self.url = url; self.dir = dir; self.command = command; self.combo = combo
        self.text = text; self.timeout = timeout; self.steps = steps; self.waitMs = waitMs; self.name = name
        self.channel = channel; self.note = note; self.cc = cc; self.velocity = velocity; self.host = host
        self.port = port; self.address = address; self.args = args; self.file = file
    }
}

public struct DeckItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String
    /// Icon name from DeckIcons; the phone draws it with Material Symbols.
    public var icon: String?
    /// Only on keys saved before icons existed and not matched by `Deck.withIcons()`.
    public var emoji: String?
    public var color: String?
    public var action: DeckAction

    public init(id: String, label: String, icon: String? = nil, emoji: String? = nil, color: String?, action: DeckAction) {
        self.id = id; self.label = label; self.icon = icon; self.emoji = emoji; self.color = color; self.action = action
    }

    /// What the phone sees: label and looks only, never the command.
    public var button: DeckButton {
        let kind: String
        switch action.type {
        case .newTerminal: kind = "terminal"
        case .openApp: kind = "app"
        case .openURL: kind = "url"
        case .keys, .text: kind = "keys"
        case .shell: kind = "shell"
        case .macro, .wait: kind = "macro"
        case .builtin: kind = action.name ?? "builtin"
        case .midi: kind = "midi"
        case .osc: kind = "osc"
        case .sound: kind = "sound"
        }
        return DeckButton(id: id, label: label, emoji: emoji, color: color, kind: kind, icon: icon)
    }
}

public struct Deck: Codable, Equatable, Sendable {
    public var items: [DeckItem]
    public init(items: [DeckItem]) { self.items = items }

    public static let starters = Deck(items: [
        DeckItem(id: "new-terminal", label: "New Terminal", icon: "terminal", color: "#2D6A4F",
                 action: DeckAction(type: .newTerminal, app: "Terminal", dir: "~")),
        DeckItem(id: "new-claude", label: "New Claude session", icon: "sparkle", color: "#B5543C",
                 action: DeckAction(type: .newTerminal, app: "Terminal", dir: "~", command: "claude")),
        DeckItem(id: "mission-control", label: "Mission Control", icon: "windows", color: "#3A5A8C",
                 action: DeckAction(type: .builtin, name: "missionControl")),
        DeckItem(id: "lock-screen", label: "Lock screen", icon: "lock", color: "#5A4A78",
                 action: DeckAction(type: .builtin, name: "lockScreen")),
        DeckItem(id: "screenshot", label: "Screenshot", icon: "screenshot", color: "#6B5B2E",
                 action: DeckAction(type: .keys, combo: "cmd+shift+5")),
        DeckItem(id: "mute", label: "Mute", icon: "mute", color: "#7A3B3B",
                 action: DeckAction(type: .builtin, name: "mute")),
        DeckItem(id: "play-pause", label: "Play / Pause", icon: "play_pause", color: "#2E5E6B",
                 action: DeckAction(type: .builtin, name: "playPause")),
        DeckItem(id: "sleep-display", label: "Display off", icon: "display_off", color: "#33415C",
                 action: DeckAction(type: .builtin, name: "sleepDisplay")),
        DeckItem(id: "next-track", label: "Next", icon: "next", color: "#2E5E6B",
                 action: DeckAction(type: .builtin, name: "next")),
        DeckItem(id: "show-desktop", label: "Desktop", icon: "desktop", color: "#3A5A8C",
                 action: DeckAction(type: .builtin, name: "showDesktop")),
        DeckItem(id: "app-expose", label: "App windows", icon: "stack", color: "#3A5A8C",
                 action: DeckAction(type: .builtin, name: "appExpose")),
        DeckItem(id: "space-left", label: "Space ←", icon: "left", color: "#33415C",
                 action: DeckAction(type: .builtin, name: "spaceLeft")),
        DeckItem(id: "space-right", label: "Space →", icon: "right", color: "#33415C",
                 action: DeckAction(type: .builtin, name: "spaceRight")),
        DeckItem(id: "minimize", label: "Minimize", icon: "minimize", color: "#4A4E69",
                 action: DeckAction(type: .builtin, name: "minimize")),
        DeckItem(id: "fullscreen", label: "Full screen", icon: "fullscreen", color: "#4A4E69",
                 action: DeckAction(type: .builtin, name: "fullscreen")),
        DeckItem(id: "mic-toggle", label: "Mic", icon: "mic", color: "#7A3B3B",
                 action: DeckAction(type: .builtin, name: "micToggle")),
        DeckItem(id: "meeting-mute", label: "Meeting mute", icon: "mic_off", color: "#7A3B3B",
                 action: DeckAction(type: .builtin, name: "meetingMute")),
        DeckItem(id: "meeting-video", label: "Meeting camera", icon: "video", color: "#6B5B2E",
                 action: DeckAction(type: .builtin, name: "meetingVideo")),
        DeckItem(id: "emergency-mute", label: "Mute all", icon: "hand", color: "#9B2226",
                 action: DeckAction(type: .builtin, name: "emergencyMute")),
        DeckItem(id: "brightness-up", label: "Brighter", icon: "brighter", color: "#6B5B2E",
                 action: DeckAction(type: .builtin, name: "brightnessUp")),
        DeckItem(id: "brightness-down", label: "Dimmer", icon: "dimmer", color: "#6B5B2E",
                 action: DeckAction(type: .builtin, name: "brightnessDown")),
        DeckItem(id: "sleep-mac", label: "Sleep", icon: "sleep", color: "#33415C",
                 action: DeckAction(type: .builtin, name: "sleep")),
        DeckItem(id: "git-status", label: "git status", icon: "branch", color: "#2D6A4F",
                 action: DeckAction(type: .shell, command: "cd ~ && git status -sb 2>&1 | head -20", timeout: 10)),
    ])
}

extension Deck {
    /// Emoji the earlier starter keys used, and the icon each became.
    static let emojiIcons: [String: String] = [
        "⌨️": "terminal",
        "✳️": "sparkle",
        "🪟": "windows",
        "🔒": "lock",
        "📸": "screenshot",
        "🔇": "mute",
        "⏯️": "play_pause",
        "🌙": "display_off",
        "⏭️": "next",
        "🖥️": "desktop",
        "🗂️": "stack",
        "⬅️": "left",
        "➡️": "right",
        "🔽": "minimize",
        "⛶": "fullscreen",
        "🎙️": "mic",
        "🔕": "mic_off",
        "📹": "video",
        "🛑": "hand",
        "🔆": "brighter",
        "🔅": "dimmer",
        "💤": "sleep",
        "🌿": "branch",
        "⭐️": "star",
    ]

    /// Keys saved before icons existed: emoji DockAssist itself chose turn into the matching icon; anything else
    /// someone typed stays as it is until they pick an icon.
    public func withIcons() -> Deck {
        var d = self
        for i in d.items.indices where d.items[i].icon == nil {
            if let e = d.items[i].emoji, let name = Self.emojiIcons[e] {
                d.items[i].icon = name
                d.items[i].emoji = nil
            }
        }
        return d
    }
}

