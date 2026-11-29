import AppKit
import Foundation

// MARK: News feeds

/// RSS and Atom feeds from Settings › Feeds, fetched by the Mac. Topic `feeds`.
public final class FeedsService: DataProvider, ActionTarget, @unchecked Sendable {
    public let name = "feeds"
    public let target = "feeds"
    private let settings: () -> AgentSettings
    private var lastURLs = Set<String>()
    init(settings: @escaping () -> AgentSettings) { self.settings = settings }
    public func interval(_ topic: String) -> TimeInterval { 900 }

    struct Feed { var category: String; var name: String; var url: URL }

    var feeds: [Feed] {
        settingLines(settings().feeds).compactMap { p in
            switch p.count {
            case 2: return URL(string: p[1]).map { Feed(category: "", name: p[0], url: $0) }
            case 3...: return URL(string: p[2]).map { Feed(category: p[0], name: p[1], url: $0) }
            case 1: return URL(string: p[0]).map { Feed(category: "", name: $0.host ?? "Feed", url: $0) }
            default: return nil
            }
        }.filter { ["http", "https"].contains($0.url.scheme?.lowercased() ?? "") }
    }

    public func sample(_ topic: String) async -> JSONValue? {
        let list = feeds
        guard !list.isEmpty else { return ["error": "Add news feeds in DockAssist › Settings › Integrations on the Mac."] }
        var items: [JSONValue] = []
        var urls = Set<String>()
        await withTaskGroup(of: [JSONValue].self) { g in
            for f in list.prefix(40) {
                g.addTask {
                    guard let (code, data) = await HTTP.data(f.url, headers: ["User-Agent": "DockAssist feed reader"], timeout: 15),
                          code == 200 else { return [] }
                    return FeedParser.parse(data).prefix(30).map { it in
                        ["feed": .string(f.name), "category": .string(f.category), "title": .string(it.title),
                         "url": .string(it.link), "ts": it.date.map { .number($0.timeIntervalSince1970 * 1000) } ?? .null]
                    }
                }
            }
            for await part in g { items += part }
        }
        items.sort { ($0["ts"]?.number ?? 0) > ($1["ts"]?.number ?? 0) }
        for i in items { if let u = i["url"]?.string { urls.insert(u) } }
        lastURLs = urls
        return ["items": .array(Array(items.prefix(200))), "openOnMac": .bool(settings().feedsOpenOnMac),
                "categories": .array(Array(Set(list.map(\.category).filter { !$0.isEmpty })).sorted().map(JSONValue.string))]
    }

    public func act(op: String, args: [String: String], device: PairedDevice) async -> ActionResult {
        guard op == "open", settings().feedsOpenOnMac else { return .failure("Opening articles on the Mac is turned off.") }
        // Only links the Mac itself fetched can be opened.
        guard let s = args["url"], lastURLs.contains(s), let url = URL(string: s) else { return .failure("Unknown article.") }
        let ok = await MainActor.run { NSWorkspace.shared.open(url) }
        return ok ? .success("Opened on the Mac") : .failure("Couldn't open the article.")
    }
}

/// Minimal RSS 2.0 / Atom reader.
final class FeedParser: NSObject, XMLParserDelegate {
    struct Item { var title = ""; var link = ""; var date: Date? }
    private var items: [Item] = []
    private var cur: Item?
    private var text = ""

    static func parse(_ data: Data) -> [Item] {
        let p = FeedParser()
        let x = XMLParser(data: data)
        x.delegate = p
        x.parse()
        return p.items
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        text = ""
        if name == "item" || name == "entry" { cur = Item() }
        if name == "link", cur != nil, let href = attributes["href"], attributes["rel"] ?? "alternate" == "alternate" {
            cur?.link = href
        }
    }

    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ parser: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard cur != nil else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "title": cur?.title = t
        case "link": if !t.isEmpty, cur?.link.isEmpty == true { cur?.link = t }
        case "pubDate", "published", "updated", "dc:date": if cur?.date == nil { cur?.date = Self.date(t) }
        case "item", "entry": if let c = cur, !c.title.isEmpty { items.append(c) }; cur = nil
        default: break
        }
    }

    static func date(_ s: String) -> Date? {
        if let ms = isoMs(s) { return Date(timeIntervalSince1970: ms / 1000) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}

// MARK: Photo frame

/// Photos from a folder on the Mac, sent downscaled as blobs `photo-<hash>`. Topic `photos`: the list of ids.
public final class PhotosService: DataProvider, BlobSource, @unchecked Sendable {
    public let name = "photos"
    public let blobPrefix = "photo-"
    private let settings: () -> AgentSettings
    private var byId: [String: URL] = [:]
    init(settings: @escaping () -> AgentSettings) { self.settings = settings }
    public func interval(_ topic: String) -> TimeInterval { 300 }

    public func sample(_ topic: String) async -> JSONValue? {
        let folder = URL(fileURLWithPath: Quoting.expandTilde(settings().photosFolder))
        let exts = Set(["jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "webp"])
        let found = Self.list(folder, exts)
        guard !found.isEmpty else {
            return ["error": .string("No photos in \(folder.path). Pick a folder in DockAssist › Settings › Integrations.")]
        }
        var map: [String: URL] = [:]
        for f in found { map[blobPrefix + String(sha256Hex(Data(f.path.utf8)).prefix(16))] = f }
        byId = map
        return ["ids": .array(map.keys.sorted().map(JSONValue.string)), "folder": .string(folder.lastPathComponent)]
    }

    static func list(_ folder: URL, _ exts: Set<String>) -> [URL] {
        var found: [URL] = []
        if let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let f as URL in e where exts.contains(f.pathExtension.lowercased()) {
                found.append(f)
                if found.count >= 2000 { break }
            }
        }
        return found
    }

    public func blob(_ id: String) async -> ArtworkMsg? {
        guard let f = byId[id], let jpeg = Thumbnail.jpeg(f, maxPixel: 1280, quality: 0.75) else { return nil }
        return ArtworkMsg(id: id, mime: "image/jpeg", data: jpeg.base64EncodedString())
    }
}

// MARK: IP cameras

/// `camera:<name>`: frames from an RTSP camera, pulled by ffmpeg only while a phone shows it (at most 4 at once).
/// Each frame is pushed as `{mime, data}`.
public final class CameraService: DataProvider, @unchecked Sendable {
    public let name = "camera"
    weak var hub: Hub?
    private let settings: () -> AgentSettings
    private var running: [String: Process] = [:]
    private let lock = NSLock()
    init(settings: @escaping () -> AgentSettings) { self.settings = settings }
    public func interval(_ topic: String) -> TimeInterval { 0 }

    struct Cam { var name: String; var url: String; var udp: Bool; var fps: Int }

    var cameras: [Cam] {
        settingLines(settings().cameras).compactMap { p in
            guard p.count >= 2, p[1].lowercased().hasPrefix("rtsp") else { return nil }
            let udp = p.dropFirst(2).contains { $0.lowercased() == "udp" }
            let fps = p.dropFirst(2).compactMap { Int($0) }.first ?? 5
            return Cam(name: p[0], url: p[1], udp: udp, fps: min(10, max(1, fps)))
        }
    }

    public func sample(_ topic: String) async -> JSONValue? {
        let n = topicArgument(topic) ?? ""
        if n.isEmpty || n == "list" { return ["cameras": .array(cameras.map { .string($0.name) })] }
        if cameras.first(where: { $0.name == n }) == nil {
            return ["error": .string("No camera “\(n)”. Add cameras in DockAssist › Settings › Integrations.")]
        }
        return ffmpeg == nil ? ["error": "Install ffmpeg on the Mac (brew install ffmpeg) for cameras."] : nil
    }

    var ffmpeg: String? {
        let p = settings().ffmpegPath
        return !p.isEmpty && FileManager.default.isExecutableFile(atPath: p) ? p : ToolLocator.find("ffmpeg")
    }

    public func wanted(_ topics: Set<String>) {
        let names = Set(topics.compactMap(topicArgument).filter { $0 != "list" && !$0.isEmpty }.prefix(4))
        lock.withLock {
            for (n, p) in running where !names.contains(n) { p.terminate(); running[n] = nil }
        }
        for n in names where lock.withLock({ running[n] == nil }) {
            guard let cam = cameras.first(where: { $0.name == n }), let ffmpeg else { continue }
            start(cam, ffmpeg)
        }
    }

    private func start(_ cam: Cam, _ ffmpeg: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = ["-nostdin", "-loglevel", "error", "-rtsp_transport", cam.udp ? "udp" : "tcp", "-i", cam.url,
                       "-vf", "fps=\(cam.fps),scale='min(960,iw)':-2", "-q:v", "7", "-f", "image2pipe", "-vcodec", "mjpeg", "-"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        var buffer = Data()
        let topic = "camera:\(cam.name)"
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            buffer.append(d)
            // Split the MJPEG stream at JPEG end markers (FF D9).
            while let end = buffer.range(of: Data([0xFF, 0xD9])) {
                let frame = buffer[buffer.startIndex..<end.upperBound]
                buffer.removeSubrange(buffer.startIndex..<end.upperBound)
                if let start = frame.range(of: Data([0xFF, 0xD8])) {
                    let jpeg = frame[start.lowerBound...]
                    self?.hub?.push(topic, ["mime": "image/jpeg", "data": .string(Data(jpeg).base64EncodedString()),
                                            "ts": .number(Double(nowMs()))])
                }
            }
            if buffer.count > 4_000_000 { buffer.removeAll() }
        }
        p.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.lock.withLock { if self.running[cam.name] === p { self.running[cam.name] = nil } }
            self.hub?.push(topic, ["error": .string("The camera “\(cam.name)” stopped streaming.")])
        }
        do {
            try p.run()
            lock.withLock { running[cam.name] = p }
        } catch {
            hub?.push(topic, ["error": .string("ffmpeg didn't start: \(error.localizedDescription)")])
        }
    }
}
