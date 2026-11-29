import Foundation

// Every frame is a JSON object whose "t" names the message. Each message is its own struct holding `t`, so
// encoding writes the tag and decoding checks it; ToMac / ToPhone pick the struct from the tag.

public protocol Message: Codable, Equatable, Sendable {
    static var tag: String { get }
}

// MARK: Phone → Mac

public struct PairMsg: Message {
    public static let tag = "pair"
    public var t = tag
    public var code: String
    public var device: DeviceInfo
    public init(code: String, device: DeviceInfo) { self.code = code; self.device = device }
}

public struct HelloMsg: Message {
    public static let tag = "hello"
    public var t = tag
    public var token: String
    public var deviceId: String
    public var proto: Int
    public var app: String
    public init(token: String, deviceId: String, proto: Int, app: String) {
        self.token = token; self.deviceId = deviceId; self.proto = proto; self.app = app
    }
}

public struct SubscribeMsg: Message {
    public static let tag = "subscribe"
    public var t = tag
    public var topics: [String]
    public init(topics: [String]) { self.topics = topics }
}

public struct RunMsg: Message {
    public static let tag = "run"
    public var t = tag
    public var req: Int
    public var id: String
    /// A number for keys that take one (a dial or slider), available to the action as {value}.
    public var value: Double?
    public init(req: Int, id: String, value: Double? = nil) { self.req = req; self.id = id; self.value = value }
}

public struct MediaCmdMsg: Message {
    public static let tag = "mediaCmd"
    public var t = tag
    public var req: Int
    /// play, pause, toggle, next, prev
    public var cmd: String
    public init(req: Int, cmd: String) { self.req = req; self.cmd = cmd }
}

public struct VolumeCmdMsg: Message {
    public static let tag = "volumeCmd"
    public var t = tag
    public var req: Int
    public var level: Double?
    public var mute: Bool?
    public var step: Int?
    public init(req: Int, level: Double? = nil, mute: Bool? = nil, step: Int? = nil) {
        self.req = req; self.level = level; self.mute = mute; self.step = step
    }
}

public struct KillMsg: Message {
    public static let tag = "kill"
    public var t = tag
    public var req: Int
    public var pid: Int32
    public init(req: Int, pid: Int32) { self.req = req; self.pid = pid }
}

public struct SessionDetailReqMsg: Message {
    public static let tag = "sessionDetailReq"
    public var t = tag
    public var req: Int
    public var id: String
    public init(req: Int, id: String) { self.req = req; self.id = id }
}

/// The phone's layout editor saves the whole layout; the Mac stores it per phone.
public struct LayoutSetMsg: Message {
    public static let tag = "layoutSet"
    public var t = tag
    public var req: Int
    public var layout: Layout
    public init(req: Int, layout: Layout) { self.req = req; self.layout = layout }
}

/// A widget action. `target` names the Mac service (obs, ha, docker, audio, …) and `op` what to do; the service
/// checks both against what the Mac allows. Arguments are names and IDs, never commands.
public struct ActMsg: Message {
    public static let tag = "act"
    public var t = tag
    public var req: Int
    public var target: String
    public var op: String
    public var args: [String: String]
    public init(req: Int, target: String, op: String, args: [String: String] = [:]) {
        self.req = req; self.target = target; self.op = op; self.args = args
    }
}

/// Trackpad input: `move` (dx, dy), `click`, `right`, `down`, `up`, `scroll` (dx, dy), `gesture` (name).
public struct PointerMsg: Message {
    public static let tag = "pointer"
    public var t = tag
    public var op: String
    public var dx: Double?
    public var dy: Double?
    public var name: String?
    public init(op: String, dx: Double? = nil, dy: Double? = nil, name: String? = nil) {
        self.op = op; self.dx = dx; self.dy = dy; self.name = name
    }
}

public enum ToMac: Equatable, Sendable {
    case pair(PairMsg)
    case hello(HelloMsg)
    case subscribe(SubscribeMsg)
    case run(RunMsg)
    case mediaCmd(MediaCmdMsg)
    case volumeCmd(VolumeCmdMsg)
    case kill(KillMsg)
    case sessionDetailReq(SessionDetailReqMsg)
    case layoutSet(LayoutSetMsg)
    case act(ActMsg)
    case pointer(PointerMsg)

    public static func decode(_ data: Data) throws -> ToMac {
        let d = JSONDecoder()
        switch try d.decode(Tag.self, from: data).t {
        case PairMsg.tag: return .pair(try d.decode(PairMsg.self, from: data))
        case HelloMsg.tag: return .hello(try d.decode(HelloMsg.self, from: data))
        case SubscribeMsg.tag: return .subscribe(try d.decode(SubscribeMsg.self, from: data))
        case RunMsg.tag: return .run(try d.decode(RunMsg.self, from: data))
        case MediaCmdMsg.tag: return .mediaCmd(try d.decode(MediaCmdMsg.self, from: data))
        case VolumeCmdMsg.tag: return .volumeCmd(try d.decode(VolumeCmdMsg.self, from: data))
        case KillMsg.tag: return .kill(try d.decode(KillMsg.self, from: data))
        case SessionDetailReqMsg.tag: return .sessionDetailReq(try d.decode(SessionDetailReqMsg.self, from: data))
        case LayoutSetMsg.tag: return .layoutSet(try d.decode(LayoutSetMsg.self, from: data))
        case ActMsg.tag: return .act(try d.decode(ActMsg.self, from: data))
        case PointerMsg.tag: return .pointer(try d.decode(PointerMsg.self, from: data))
        case let other: throw ProtocolError.unknownType(other)
        }
    }

    public func encode() throws -> Data {
        switch self {
        case .layoutSet(let m): return try encodeMessage(m)
        case .act(let m): return try encodeMessage(m)
        case .pointer(let m): return try encodeMessage(m)
        case .pair(let m): return try encodeMessage(m)
        case .hello(let m): return try encodeMessage(m)
        case .subscribe(let m): return try encodeMessage(m)
        case .run(let m): return try encodeMessage(m)
        case .mediaCmd(let m): return try encodeMessage(m)
        case .volumeCmd(let m): return try encodeMessage(m)
        case .kill(let m): return try encodeMessage(m)
        case .sessionDetailReq(let m): return try encodeMessage(m)
        }
    }
}

// MARK: Mac → Phone

public struct PairedMsg: Message {
    public static let tag = "paired"
    public var t = tag
    public var token: String
    public var mac: MacInfo
    public init(token: String, mac: MacInfo) { self.token = token; self.mac = mac }
}

public struct WelcomeMsg: Message {
    public static let tag = "welcome"
    public var t = tag
    public var proto: Int
    public var mac: MacInfo
    public var caps: Caps
    public var layout: Layout
    public var deck: [DeckButton]
    public init(proto: Int, mac: MacInfo, caps: Caps, layout: Layout, deck: [DeckButton]) {
        self.proto = proto; self.mac = mac; self.caps = caps; self.layout = layout; self.deck = deck
    }
}

public struct ErrorMsg: Message {
    public static let tag = "error"
    public var t = tag
    public var req: Int?
    /// unauthorized, bad_code, expired, bad_request, unsupported, proto
    public var code: String
    public var message: String
    public init(req: Int? = nil, code: String, message: String) { self.req = req; self.code = code; self.message = message }
}

public struct StatsMsg: Message {
    public static let tag = "stats"
    public var t = tag
    public var s: StatsSample
    public init(s: StatsSample) { self.s = s }
}

public struct HistoryMsg: Message {
    public static let tag = "history"
    public var t = tag
    public var samples: [StatsSample]
    public init(samples: [StatsSample]) { self.samples = samples }
}

public struct ProcsMsg: Message {
    public static let tag = "procs"
    public var t = tag
    public var list: [Proc]
    public init(list: [Proc]) { self.list = list }
}

public struct MediaMsg: Message {
    public static let tag = "media"
    public var t = tag
    public var now: NowPlaying?
    public var volume: VolumeState?
    public init(now: NowPlaying?, volume: VolumeState?) { self.now = now; self.volume = volume }
}

public struct ArtworkMsg: Message {
    public static let tag = "artwork"
    public var t = tag
    public var id: String
    public var mime: String
    /// Base64 image bytes.
    public var data: String
    public init(id: String, mime: String, data: String) { self.id = id; self.mime = mime; self.data = data }
}

public struct SessionsMsg: Message {
    public static let tag = "sessions"
    public var t = tag
    public var list: [Session]
    public init(list: [Session]) { self.list = list }
}

public struct SessionDetailMsg: Message {
    public static let tag = "sessionDetail"
    public var t = tag
    public var req: Int
    public var session: Session
    public var tools: [ToolCount]
    /// Empty unless the Mac allows the conversation to be shown on the phone.
    public var messages: [ChatLine]
    public init(req: Int, session: Session, tools: [ToolCount], messages: [ChatLine]) {
        self.req = req; self.session = session; self.tools = tools; self.messages = messages
    }
}

public struct DeckMsg: Message {
    public static let tag = "deck"
    public var t = tag
    public var buttons: [DeckButton]
    public init(buttons: [DeckButton]) { self.buttons = buttons }
}

public struct LayoutMsg: Message {
    public static let tag = "layout"
    public var t = tag
    public var layout: Layout
    public init(layout: Layout) { self.layout = layout }
}

public struct AckMsg: Message {
    public static let tag = "ack"
    public var t = tag
    public var req: Int
    public var ok: Bool
    public var output: String?
    public var error: String?
    public init(req: Int, ok: Bool, output: String? = nil, error: String? = nil) {
        self.req = req; self.ok = ok; self.output = output; self.error = error
    }
}

public struct ToastMsg: Message {
    public static let tag = "toast"
    public var t = tag
    public var text: String
    /// info or error
    public var level: String
    public init(text: String, level: String) { self.text = text; self.level = level }
}

/// The value of one data topic (quotas, github, obs, push, command:<id>, …). Sent when it changes.
public struct DataMsg: Message {
    public static let tag = "data"
    public var t = tag
    public var topic: String
    public var value: JSONValue
    public init(topic: String, value: JSONValue) { self.topic = topic; self.value = value }
}

/// Asks the phone to show a page (`next`, `prev`, an id or a 1-based number), after an on-screen countdown.
public struct GotoMsg: Message {
    public static let tag = "goto"
    public var t = tag
    public var page: String
    public var countdown: Int
    public var reason: String?
    /// Return to the previous page after this many seconds (rules that last only while their condition holds).
    public var hold: Int?
    public init(page: String, countdown: Int = 3, reason: String? = nil, hold: Int? = nil) {
        self.page = page; self.countdown = countdown; self.reason = reason; self.hold = hold
    }
}

/// A notification for the phone's inbox: toast, optional vibration, optional page switch.
public struct NotifyMsg: Message {
    public static let tag = "notify"
    public var t = tag
    public var id: String
    public var title: String
    public var text: String?
    public var level: String
    public var vibrate: Bool
    public var seconds: Int?
    public var wake: Bool
    public var ts: Int64
    public init(id: String, title: String, text: String?, level: String, vibrate: Bool = true, seconds: Int? = nil,
                wake: Bool = false, ts: Int64) {
        self.id = id; self.title = title; self.text = text; self.level = level; self.vibrate = vibrate
        self.seconds = seconds; self.wake = wake; self.ts = ts
    }
}

public enum ToPhone: Equatable, Sendable {
    case paired(PairedMsg)
    case welcome(WelcomeMsg)
    case error(ErrorMsg)
    case stats(StatsMsg)
    case history(HistoryMsg)
    case procs(ProcsMsg)
    case media(MediaMsg)
    case artwork(ArtworkMsg)
    case sessions(SessionsMsg)
    case sessionDetail(SessionDetailMsg)
    case deck(DeckMsg)
    case layout(LayoutMsg)
    case ack(AckMsg)
    case toast(ToastMsg)
    case data(DataMsg)
    case goto(GotoMsg)
    case notify(NotifyMsg)

    public static func decode(_ data: Data) throws -> ToPhone {
        let d = JSONDecoder()
        switch try d.decode(Tag.self, from: data).t {
        case PairedMsg.tag: return .paired(try d.decode(PairedMsg.self, from: data))
        case WelcomeMsg.tag: return .welcome(try d.decode(WelcomeMsg.self, from: data))
        case ErrorMsg.tag: return .error(try d.decode(ErrorMsg.self, from: data))
        case StatsMsg.tag: return .stats(try d.decode(StatsMsg.self, from: data))
        case HistoryMsg.tag: return .history(try d.decode(HistoryMsg.self, from: data))
        case ProcsMsg.tag: return .procs(try d.decode(ProcsMsg.self, from: data))
        case MediaMsg.tag: return .media(try d.decode(MediaMsg.self, from: data))
        case ArtworkMsg.tag: return .artwork(try d.decode(ArtworkMsg.self, from: data))
        case SessionsMsg.tag: return .sessions(try d.decode(SessionsMsg.self, from: data))
        case SessionDetailMsg.tag: return .sessionDetail(try d.decode(SessionDetailMsg.self, from: data))
        case DeckMsg.tag: return .deck(try d.decode(DeckMsg.self, from: data))
        case LayoutMsg.tag: return .layout(try d.decode(LayoutMsg.self, from: data))
        case AckMsg.tag: return .ack(try d.decode(AckMsg.self, from: data))
        case ToastMsg.tag: return .toast(try d.decode(ToastMsg.self, from: data))
        case DataMsg.tag: return .data(try d.decode(DataMsg.self, from: data))
        case GotoMsg.tag: return .goto(try d.decode(GotoMsg.self, from: data))
        case NotifyMsg.tag: return .notify(try d.decode(NotifyMsg.self, from: data))
        case let other: throw ProtocolError.unknownType(other)
        }
    }

    public func encode() throws -> Data {
        switch self {
        case .paired(let m): return try encodeMessage(m)
        case .welcome(let m): return try encodeMessage(m)
        case .error(let m): return try encodeMessage(m)
        case .stats(let m): return try encodeMessage(m)
        case .history(let m): return try encodeMessage(m)
        case .procs(let m): return try encodeMessage(m)
        case .media(let m): return try encodeMessage(m)
        case .artwork(let m): return try encodeMessage(m)
        case .sessions(let m): return try encodeMessage(m)
        case .sessionDetail(let m): return try encodeMessage(m)
        case .deck(let m): return try encodeMessage(m)
        case .layout(let m): return try encodeMessage(m)
        case .ack(let m): return try encodeMessage(m)
        case .toast(let m): return try encodeMessage(m)
        case .data(let m): return try encodeMessage(m)
        case .goto(let m): return try encodeMessage(m)
        case .notify(let m): return try encodeMessage(m)
        }
    }
}

public enum ProtocolError: Error, Equatable {
    case unknownType(String)
}

private struct Tag: Decodable { let t: String }

private func encodeMessage<M: Message>(_ m: M) throws -> Data {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try e.encode(m)
}
