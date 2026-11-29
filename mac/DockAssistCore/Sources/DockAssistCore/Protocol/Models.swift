import Foundation

/// Protocol version spoken by this agent. Bump on breaking changes; the phone refuses newer majors.
public let protocolVersion = 1

public struct DeviceInfo: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var model: String
    public var platform: String
    public var os: String
    public var app: String

    public init(id: String, name: String, model: String, platform: String, os: String, app: String) {
        self.id = id; self.name = name; self.model = model; self.platform = platform; self.os = os; self.app = app
    }
}

public struct MacInfo: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var model: String

    public init(id: String, name: String, model: String) { self.id = id; self.name = name; self.model = model }
}

public struct Caps: Codable, Equatable, Sendable {
    public var kill: Bool
    public var media: Bool
    public var temps: Bool
    public var gpu: Bool
    public var battery: Bool
    /// What else the Mac allows or has set up: mouse, typing, power, obs, ha, docker, steam, prompts, discord,
    /// mqtt, spectrum, agenda, camera, radio. Widgets for a missing feature explain how to turn it on.
    public var features: [String]?
    /// The Mac's Ethernet/Wi-Fi hardware address, for Wake-on-LAN from the Computers widget.
    public var wake: String?

    public init(kill: Bool, media: Bool, temps: Bool, gpu: Bool, battery: Bool, features: [String]? = nil,
                wake: String? = nil) {
        self.kill = kill; self.media = media; self.temps = temps; self.gpu = gpu; self.battery = battery
        self.features = features; self.wake = wake
    }
}

public struct Battery: Codable, Equatable, Sendable {
    public var pct: Int
    public var charging: Bool
    public var plugged: Bool

    public init(pct: Int, charging: Bool, plugged: Bool) { self.pct = pct; self.charging = charging; self.plugged = plugged }
}

public struct Disk: Codable, Equatable, Sendable {
    public var name: String
    public var used: Int64
    public var total: Int64

    public init(name: String, used: Int64, total: Int64) { self.name = name; self.used = used; self.total = total }
}

public struct StatsSample: Codable, Equatable, Sendable {
    public var ts: Int64
    public var cpu: Double
    public var cores: [Double]
    public var gpu: Double?
    public var gpuName: String?
    public var memUsed: Int64
    public var memTotal: Int64
    public var swapUsed: Int64
    public var netDown: Double
    public var netUp: Double
    public var ping: Double?
    public var cpuTemp: Double?
    public var battery: Battery?
    public var uptime: Int64
    public var disks: [Disk]

    public init(ts: Int64, cpu: Double, cores: [Double], gpu: Double?, gpuName: String?, memUsed: Int64, memTotal: Int64,
                swapUsed: Int64, netDown: Double, netUp: Double, ping: Double?, cpuTemp: Double?, battery: Battery?,
                uptime: Int64, disks: [Disk]) {
        self.ts = ts; self.cpu = cpu; self.cores = cores; self.gpu = gpu; self.gpuName = gpuName
        self.memUsed = memUsed; self.memTotal = memTotal; self.swapUsed = swapUsed; self.netDown = netDown
        self.netUp = netUp; self.ping = ping; self.cpuTemp = cpuTemp; self.battery = battery; self.uptime = uptime
        self.disks = disks
    }
}

public struct Proc: Codable, Equatable, Sendable {
    public var pid: Int32
    public var name: String
    public var cpu: Double
    public var mem: Int64
    public var count: Int

    public init(pid: Int32, name: String, cpu: Double, mem: Int64, count: Int) {
        self.pid = pid; self.name = name; self.cpu = cpu; self.mem = mem; self.count = count
    }
}

public struct NowPlaying: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String?
    public var album: String?
    public var app: String?
    public var bundleId: String?
    public var playing: Bool
    public var duration: Double?
    /// Elapsed seconds at `at` (epoch ms); the phone extrapolates while `playing`.
    public var elapsed: Double?
    public var at: Int64
    public var artwork: String?

    public init(title: String, artist: String?, album: String?, app: String?, bundleId: String?, playing: Bool,
                duration: Double?, elapsed: Double?, at: Int64, artwork: String?) {
        self.title = title; self.artist = artist; self.album = album; self.app = app; self.bundleId = bundleId
        self.playing = playing; self.duration = duration; self.elapsed = elapsed; self.at = at; self.artwork = artwork
    }
}

public struct VolumeState: Codable, Equatable, Sendable {
    public var level: Double
    public var muted: Bool
    public var device: String?

    public init(level: Double, muted: Bool, device: String?) { self.level = level; self.muted = muted; self.device = device }
}

public struct Session: Codable, Equatable, Sendable {
    public var id: String
    public var tool: String
    public var name: String
    public var project: String
    public var cwd: String
    /// `busy`, `idle` or `waiting` (Claude Code's own words).
    public var status: String
    public var waitingFor: String?
    public var since: Int64
    public var startedAt: Int64
    public var pid: Int32?
    public var model: String?
    public var tokensIn: Int64?
    public var tokensOut: Int64?
    public var cacheRead: Int64?
    public var cacheWrite: Int64?
    public var context: Int64?
    public var contextWindow: Int64?
    public var lastTool: String?

    public init(id: String, tool: String, name: String, project: String, cwd: String, status: String,
                waitingFor: String? = nil, since: Int64, startedAt: Int64, pid: Int32? = nil, model: String? = nil,
                tokensIn: Int64? = nil, tokensOut: Int64? = nil, cacheRead: Int64? = nil, cacheWrite: Int64? = nil,
                context: Int64? = nil, contextWindow: Int64? = nil, lastTool: String? = nil) {
        self.id = id; self.tool = tool; self.name = name; self.project = project; self.cwd = cwd; self.status = status
        self.waitingFor = waitingFor; self.since = since; self.startedAt = startedAt; self.pid = pid; self.model = model
        self.tokensIn = tokensIn; self.tokensOut = tokensOut; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite
        self.context = context; self.contextWindow = contextWindow; self.lastTool = lastTool
    }
}

public struct ToolCount: Codable, Equatable, Sendable {
    public var name: String
    public var count: Int
    public init(name: String, count: Int) { self.name = name; self.count = count }
}

public struct ChatLine: Codable, Equatable, Sendable {
    public var role: String
    public var text: String
    public var ts: Int64
    public init(role: String, text: String, ts: Int64) { self.role = role; self.text = text; self.ts = ts }
}

public struct DeckButton: Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var emoji: String?
    public var color: String?
    public var kind: String
    /// Icon name from design/glyphs/glyphs.json (see DeckIcons). `emoji` is only left on keys made before icons.
    public var icon: String?

    public init(id: String, label: String, emoji: String?, color: String?, kind: String, icon: String? = nil) {
        self.id = id; self.label = label; self.emoji = emoji; self.color = color; self.kind = kind; self.icon = icon
    }
}

/// One widget placed on a page's grid. Landscape grids are 12 × 6, portrait grids 6 × 12.
public struct Cell: Codable, Equatable, Sendable {
    public var id: String
    public var type: String
    public var x: Int
    public var y: Int
    public var w: Int
    public var h: Int
    public var opts: [String: String]
    /// Appearance overrides for this widget (radius, pad, surface, …).
    public var style: [String: String]?
    /// Smart Stack cards.
    public var children: [Cell]?

    public init(id: String, type: String, x: Int, y: Int, w: Int, h: Int, opts: [String: String] = [:],
                style: [String: String]? = nil, children: [Cell]? = nil) {
        self.id = id; self.type = type; self.x = x; self.y = y; self.w = w; self.h = h; self.opts = opts
        self.style = style; self.children = children
    }

    /// This cell and the cards of a Smart Stack.
    public var flattened: [Cell] { [self] + (children ?? []).flatMap(\.flattened) }
}

public struct Page: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var land: [Cell]
    public var port: [Cell]
    /// Appearance overrides for this page.
    public var style: [String: String]?
    /// Page options: hidden, stay (seconds before returning home; 0 = for good), template.
    public var opts: [String: String]?

    public init(id: String, name: String, land: [Cell], port: [Cell], style: [String: String]? = nil,
                opts: [String: String]? = nil) {
        self.id = id; self.name = name; self.land = land; self.port = port; self.style = style; self.opts = opts
    }

    public var allCells: [Cell] { (land + port).flatMap(\.flattened) }
}

public struct Layout: Codable, Equatable, Sendable {
    public var version: Int
    public var pages: [Page]
    /// Global appearance (preset, radius, gap, pad, border, shadow, font, theme, accent).
    public var style: [String: String]?
    /// Panel settings (home page, idle return, night screen, burn-in protection, page bar, language, city).
    public var settings: [String: String]?

    public init(version: Int = 1, pages: [Page], style: [String: String]? = nil, settings: [String: String]? = nil) {
        self.version = version; self.pages = pages; self.style = style; self.settings = settings
    }

    public var allCells: [Cell] { pages.flatMap(\.allCells) }
}

/// The built-in data topics. Others are served by data providers (see `DataProvider`): `quotas`, `github`,
/// `command:<key id>`, … The agent samples only the union of what visible pages need.
public enum Topic {
    public static let stats = "stats"
    public static let procs = "procs"
    public static let media = "media"
    public static let sessions = "sessions"
}
