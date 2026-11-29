import Foundation
import Security

/// Every integration and data source, created by the hub and registered with it.
public final class Services: @unchecked Sendable {
    unowned let hub: Hub
    public let otherSessions = OtherSessions()
    public let quotas: QuotaService
    public let github: GitHubService
    public let docker: DockerService
    public let steam: SteamService
    public let push: PushStore
    public let prompts: PromptService
    public let rules: RulesEngine
    public let webhooks: WebhookServer
    public let obs: OBSService
    public let ha: HomeAssistantService
    public let discord: DiscordService
    public let mqtt: MQTTService
    public let audio: AudioService
    public let radio: RadioService
    public let sounds: SoundService
    public let feeds: FeedsService
    public let photos: PhotosService
    public let cameras: CameraService
    public let spectrum: SpectrumService
    public let onAir: OnAirService
    public let trackpad: Trackpad
    public let usb: USBService
    public let care: BatteryCareService
    public let agenda: AgendaService

    init(hub: Hub) {
        self.hub = hub
        let s = { hub.settings.value }
        quotas = QuotaService(settings: s)
        github = GitHubService(settings: s)
        docker = DockerService(settings: s)
        steam = SteamService(settings: s)
        push = PushStore(url: hub.paths.root.appendingPathComponent("push.json"))
        prompts = PromptService(hub: hub)
        rules = RulesEngine(hub: hub)
        webhooks = WebhookServer(hub: hub)
        obs = OBSService(settings: s)
        ha = HomeAssistantService(settings: s)
        discord = DiscordService(settings: s, tokenURL: hub.paths.root.appendingPathComponent("discord-token.json"))
        mqtt = MQTTService(hub: hub)
        audio = AudioService(profilesURL: hub.paths.root.appendingPathComponent("audio-profiles.json"))
        radio = RadioService(settings: s)
        sounds = SoundService(folder: hub.paths.root.appendingPathComponent("sounds"))
        feeds = FeedsService(settings: s)
        photos = PhotosService(settings: s)
        cameras = CameraService(settings: s)
        spectrum = SpectrumService()
        onAir = OnAirService(obs: obs)
        trackpad = Trackpad()
        usb = USBService(hub: hub)
        care = BatteryCareService(hub: hub)
        agenda = AgendaService()

        let rest: [DataProvider] = [quotas, github, docker, steam, push, prompts, rules, obs, ha, discord, mqtt, audio,
                                    radio, sounds, feeds, photos, cameras, spectrum, onAir, care, agenda,
                                    CommandProvider(hub: hub), AppConsoleProvider(hub: hub), LlamaSwapProvider(settings: s),
                                    BatteriesProvider(), PushInboxProvider(store: push), usb]
        rest.forEach(hub.register)
        let targets: [ActionTarget] = [docker, steam, push, prompts, rules, obs, ha, discord, audio, radio, sounds, feeds,
                                       care, TypingTarget(hub: hub), PowerTarget(hub: hub)]
        targets.forEach { hub.register(target: $0) }
        hub.register(blobs: steam)
        hub.register(blobs: photos)
        spectrum.hub = hub
        cameras.hub = hub
        push.onInbox = { [weak hub, weak push] in
            guard let hub, let push else { return }
            hub.push("inbox", push.inboxSnapshot())
        }
        hub.backgroundNeeds = { [weak rules, weak mqtt] in (rules?.needs ?? []).union(mqtt?.needs ?? []) }
        push.onChange = { [weak hub, weak push] in
            guard let hub, let push else { return }
            hub.push("push", push.snapshot())
        }
    }

    func start() {
        ToolLocator.loadShellPath()
        webhooks.start()
        rules.start()
        mqtt.start()
        usb.start()
        prompts.start()
        discord.start()
    }

    func stop() {
        webhooks.stop()
        rules.stop()
        mqtt.stop()
        usb.stop()
        radio.stopPlayback()
        cameras.wanted([])
        spectrum.wanted([])
    }
}

public func randomHex(_ bytes: Int) -> String {
    var b = [UInt8](repeating: 0, count: bytes)
    _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
    return b.map { String(format: "%02x", $0) }.joined()
}

/// Checks a layout from the phone's editor before it is stored.
public enum LayoutCheck {
    public static func problem(_ l: Layout) -> String? {
        if l.pages.isEmpty { return "A layout needs at least one page." }
        if l.pages.count > 40 { return "At most 40 pages." }
        var ids = Set<String>()
        for p in l.pages {
            if !ids.insert(p.id).inserted { return "Two pages share the id “\(p.id)”." }
            for (cells, cols, rows) in [(p.land, 12, 6), (p.port, 6, 12)] {
                if cells.count > 60 { return "Page “\(p.name)” has too many widgets." }
                for c in cells {
                    if c.w < 1 || c.h < 1 || c.x < 0 || c.y < 0 || c.x + c.w > cols || c.y + c.h > rows {
                        return "“\(c.type)” on page “\(p.name)” doesn't fit the grid."
                    }
                    if (c.children?.count ?? 0) > 12 { return "A Smart Stack holds at most 12 widgets." }
                }
            }
        }
        if let d = try? JSONEncoder().encode(l), d.count > 1_500_000 { return "The layout is too large." }
        return nil
    }
}

/// Parses `A | B | C` lines from a settings text field, skipping blanks and `#` comments.
public func settingLines(_ text: String) -> [[String]] {
    text.split(whereSeparator: \.isNewline).compactMap { line in
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t.hasPrefix("#") { return nil }
        return t.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

/// Glob match for `light.*`-style patterns (only `*`).
public func globMatch(_ pattern: String, _ s: String) -> Bool {
    let parts = pattern.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
    if parts.count == 1 { return pattern == s }
    var rest = Substring(s)
    for (i, part) in parts.enumerated() {
        if part.isEmpty { continue }
        if i == 0 {
            guard rest.hasPrefix(part) else { return false }
            rest = rest.dropFirst(part.count)
        } else if i == parts.count - 1 {
            return rest.hasSuffix(part)
        } else {
            guard let r = rest.range(of: part) else { return false }
            rest = rest[r.upperBound...]
        }
    }
    return true
}

/// Simple HTTP JSON helper for integrations (Home Assistant, GitHub API fallbacks, llama-swap, quotas).
public enum HTTP {
    public static func json(_ url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil,
                            timeout: TimeInterval = 10, insecureLoopback: Bool = false) async -> (Int, JSONValue?)? {
        guard let (code, data) = await data(url, method: method, headers: headers, body: body, timeout: timeout,
                                            insecureLoopback: insecureLoopback) else { return nil }
        return (code, JSONValue.parse(data))
    }

    public static func data(_ url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil,
                            timeout: TimeInterval = 10, insecureLoopback: Bool = false) async -> (Int, Data)? {
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.httpMethod = method
        r.httpBody = body
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        if body != nil, headers["Content-Type"] == nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let session = insecureLoopback ? loopbackSession : URLSession.shared
        guard let (d, resp) = try? await session.data(for: r), let h = resp as? HTTPURLResponse else { return nil }
        return (h.statusCode, d)
    }

    /// Accepts self-signed certificates for 127.0.0.1 / localhost only.
    static let loopbackSession = URLSession(configuration: .ephemeral, delegate: LoopbackTrust(), delegateQueue: nil)

    final class LoopbackTrust: NSObject, URLSessionDelegate {
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let host = challenge.protectionSpace.host
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
               host == "127.0.0.1" || host == "localhost", let t = challenge.protectionSpace.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: t))
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
        }
    }
}
