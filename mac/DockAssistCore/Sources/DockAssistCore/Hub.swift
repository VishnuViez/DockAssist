import Foundation

/// The agent: owns the stores, samplers and server, authenticates phones and routes their messages.
/// All mutable state lives on `queue`.
public final class Hub: @unchecked Sendable {
    public let paths: AgentPaths
    public let devices: DeviceStore
    public let deck: FileBacked<Deck>
    public let settings: FileBacked<AgentSettings>
    public let layouts: LayoutStore
    public let codes = OneTimeCodes()
    public let macInfo: MacInfo
    public private(set) var identity: Identity
    public let runner = ActionRunner()

    let queue = DispatchQueue(label: "dockassist.hub")
    private var server: Server?
    private var connections = Set<PhoneConnection>()
    private let stats: SystemStats
    private let procs = ProcessSampler()
    private let sessions: ClaudeSessions
    private let media: MediaService
    private var timer: DispatchSourceTimer?
    private var tick = 0
    private var history: [StatsSample] = []
    private var lastSent: [String: Data] = [:]
    private var lastVolume: VolumeState?
    private var sentArtwork: [UUID: String] = [:]
    // Data providers and action targets (see Provider.swift and Services.swift).
    private var providers: [String: DataProvider] = [:]
    private var targets: [String: ActionTarget] = [:]
    private var blobSources: [BlobSource] = []
    private var due: [String: Date] = [:]
    private var inFlight = Set<String>()
    private var activeByProvider: [String: Set<String>] = [:]
    /// The latest sample, sessions and media, for rules.
    public private(set) var latestStats: StatsSample?
    public private(set) var latestSessions: [Session] = []
    public var latestMedia: NowPlaying? { media.now }
    /// Every integration service, created once.
    public private(set) var services: Services!

    /// Called on the hub queue whenever connections, pairing or server state change (for the menu-bar UI).
    public var onChange: (@Sendable () -> Void)?
    public private(set) var serverState: Server.State = .stopped
    /// Advertise over Bonjour; tests turn this off.
    public var advertise = true

    public init(paths: AgentPaths = .standard, adapter: MediaService.Adapter? = nil,
                claudeDir: URL? = nil) throws {
        self.paths = paths
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        devices = DeviceStore(url: paths.devices)
        let deckFile = FileBacked(url: paths.deck, default: { Deck.starters })
        let withIcons = deckFile.value.withIcons()
        if withIcons != deckFile.value { deckFile.update { $0 = withIcons } }
        deck = deckFile
        settings = FileBacked(url: paths.settings, default: { AgentSettings() })
        layouts = LayoutStore(paths: paths)
        identity = try Identity.loadOrCreate(paths: paths)
        macInfo = MacInfo(id: MacIdentity.macId(paths: paths), name: MacIdentity.computerName, model: MacIdentity.modelName)
        stats = SystemStats(pingHost: settings.value.pingHost)
        sessions = claudeDir.map { ClaudeSessions(claudeDir: $0) } ?? ClaudeSessions()
        media = MediaService(adapter: adapter)
        media.onChange = { [weak self] in self?.queue.async { self?.broadcastMedia() } }
        runner.adapterSend = { [weak self] cmd in self?.media.send(command: cmd) ?? false }
        deck.observe { [weak self] d in
            self?.queue.async { self?.broadcast(.deck(DeckMsg(buttons: d.items.map(\.button))), authenticatedOnly: true) }
        }
        if settings.value.webhookKey.isEmpty { settings.update { $0.webhookKey = randomHex(16) } }
        services = Services(hub: self)
        settings.observe { [weak self] _ in self?.queue.async { self?.sendCapsToAll() } }
    }

    // MARK: Providers

    public func register(_ p: DataProvider) { queue.async { self.providers[p.name] = p } }
    public func register(target t: ActionTarget) { queue.async { self.targets[t.target] = t } }
    public func register(blobs b: BlobSource) { queue.async { self.blobSources.append(b) } }

    /// Publishes a topic's value now (push-style sources: webhooks, OBS events, prompts).
    public func push(_ topic: String, _ value: JSONValue) {
        queue.async { self.publishData(topic, value) }
    }

    /// Drops a topic's cached value and samples it again for phones that show it.
    public func refresh(_ topic: String? = nil) {
        queue.async {
            if let topic { self.due[topic] = .distantPast } else { self.due.removeAll() }
        }
    }

    public func notify(_ n: NotifyMsg) { queue.async { self.broadcast(.notify(n), authenticatedOnly: true) } }

    /// Switches phones' pages (all phones, or the ones listed).
    public func goto(_ g: GotoMsg, devices ids: Set<String>? = nil) {
        queue.async {
            guard let d = try? ToPhone.goto(g).encode() else { return }
            for c in self.authenticated where ids == nil || ids!.contains(c.device?.device.id ?? "") { c.send(data: d) }
        }
    }

    /// Every topic some connected phone shows right now.
    public var wantedTopics: Set<String> { queue.sync { allWanted } }

    private var allWanted: Set<String> { authenticated.reduce(into: Set<String>()) { $0.formUnion($1.topics) } }

    private func publishData(_ topic: String, _ value: JSONValue) {
        guard let d = try? ToPhone.data(DataMsg(topic: topic, value: value)).encode() else { return }
        if lastSent[topic] == d { return }
        lastSent[topic] = d
        for c in authenticated where c.topics.contains(topic) { c.send(data: d) }
    }

    private func sampleProviders(force: Set<String> = []) {
        let now = Date()
        for t in allWanted {
            guard let p = providers[topicName(t)], !inFlight.contains(t) else { continue }
            let every = p.interval(t)
            if every <= 0, !force.contains(t), lastSent[t] != nil { continue }
            if !force.contains(t), let next = due[t], next > now { continue }
            inFlight.insert(t)
            Task { [weak self] in
                let v = await p.sample(t)
                guard let self else { return }
                self.queue.async {
                    self.inFlight.remove(t)
                    self.due[t] = Date().addingTimeInterval(every > 0 ? every : 30)
                    if let v { self.publishData(t, v) }
                }
            }
        }
    }

    public func caps() -> Caps {
        let s = settings.value
        var f: [String] = []
        if s.allowMouse { f.append("mouse") }
        if s.allowTyping { f.append("typing") }
        if s.allowPower { f.append("power") }
        if s.allowDocker { f.append("docker") }
        if s.allowSteamLaunch { f.append("steam") }
        if s.prompts { f.append("prompts") }
        if s.obsEnabled { f.append("obs") }
        if !s.haURL.isEmpty, !s.haToken.isEmpty { f.append("ha") }
        if s.discordEnabled { f.append("discord") }
        if s.mqttEnabled { f.append("mqtt") }
        if !s.cameras.isEmpty { f.append("camera") }
        if !s.feeds.isEmpty { f.append("feeds") }
        return Caps(kill: s.allowKill, media: true, temps: stats.hasTemps, gpu: stats.hasGPU, battery: stats.hasBattery,
                    features: f, wake: LocalAddresses.hardwareAddress())
    }

    private func sendCapsToAll() {
        // Caps travel in welcome; a settings change re-sends welcome so widgets update without reconnecting.
        for c in authenticated { if let d = c.device { sendWelcome(c, d) } }
    }

    private func sendWelcome(_ c: PhoneConnection, _ d: PairedDevice) {
        c.send(.welcome(WelcomeMsg(proto: protocolVersion, mac: macInfo, caps: caps(),
                                   layout: layouts.layout(for: d.device.id), deck: deck.value.items.map(\.button))))
    }

    // MARK: Lifecycle

    public func start() throws {
        try queue.sync {
            let s = Server(identity: identity, port: UInt16(settings.value.port), serviceName: macInfo.name,
                           txt: ["id": macInfo.id, "v": String(protocolVersion)], queue: queue)
            s.advertise = advertise
            s.onState = { [weak self] st in self?.serverState = st; self?.onChange?() }
            s.onConnection = { [weak self] c in self?.accept(c) }
            try s.start()
            server = s
            services.start()
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 1, repeating: 1)
            t.setEventHandler { [weak self] in self?.onTick() }
            t.resume()
            timer = t
        }
    }

    public func stop() {
        queue.sync {
            timer?.cancel(); timer = nil
            connections.forEach { $0.close() }
            connections.removeAll()
            server?.stop(); server = nil
            media.stop(); stats.ping.stop()
        }
        services.stop()
    }

    public var boundPort: UInt16? { queue.sync { server?.boundPort } }
    public var fingerprint: String { identity.fingerprint }

    /// Paired phones that are connected right now.
    public var connectedDeviceIds: Set<String> {
        queue.sync { Set(connections.compactMap { $0.device?.device.id }) }
    }

    public func newPairLink() -> PairLink {
        PairLink(macId: macInfo.id, name: macInfo.name, fingerprint: identity.fingerprint, code: codes.issue(),
                 port: Int(boundPort ?? UInt16(settings.value.port)), hosts: LocalAddresses.current())
    }

    public func forget(deviceId: String) {
        devices.remove(deviceId)
        queue.async { [self] in
            for c in connections where c.device?.device.id == deviceId {
                c.send(.error(ErrorMsg(code: "unauthorized", message: "This phone was removed on the Mac.")))
                c.close()
            }
            onChange?()
        }
    }

    /// New certificate; every phone has to pair again. Restarts the listener.
    public func resetIdentity() throws {
        stop()
        Identity.reset(paths: paths)
        devices.removeAll()
        identity = try Identity.loadOrCreate(paths: paths)
        try start()
    }

    // MARK: Connections

    private func accept(_ c: PhoneConnection) {
        connections.insert(c)
        c.onMessage = { [weak self, weak c] data in
            guard let self, let c else { return }
            self.handle(data, from: c)
        }
        c.onClose = { [weak self, weak c] in
            guard let self, let c else { return }
            self.connections.remove(c)
            self.sentArtwork[c.id] = nil
            self.updateSampling()
            self.onChange?()
        }
        // A connection that hasn't said hello or pair within 15 s is dropped.
        queue.asyncAfter(deadline: .now() + 15) { [weak c] in
            if let c, c.device == nil { c.close() }
        }
    }

    private func handle(_ data: Data, from c: PhoneConnection) {
        let msg: ToMac
        do { msg = try ToMac.decode(data) } catch {
            c.send(.error(ErrorMsg(code: "bad_request", message: "Unreadable message.")))
            return
        }
        switch msg {
        case .pair(let m): pair(m, c)
        case .hello(let m): hello(m, c)
        default:
            guard let device = c.device else {
                c.send(.error(ErrorMsg(code: "unauthorized", message: "Say hello first.")))
                c.close()
                return
            }
            route(msg, c, device)
        }
    }

    private func pair(_ m: PairMsg, _ c: PhoneConnection) {
        switch codes.claim(m.code) {
        case .ok:
            let token = devices.add(m.device)
            c.send(.paired(PairedMsg(token: token, mac: macInfo)))
            onChange?()
        case .expired:
            c.send(.error(ErrorMsg(code: "expired", message: "That pairing code expired. Show a new QR code on the Mac.")))
            c.close()
        case .unknown:
            c.send(.error(ErrorMsg(code: "bad_code", message: "That pairing code is not valid. Show a new QR code on the Mac.")))
            c.close()
        }
    }

    private func hello(_ m: HelloMsg, _ c: PhoneConnection) {
        guard m.proto == protocolVersion else {
            c.send(.error(ErrorMsg(code: "proto", message: "Update DockAssist: the Mac speaks protocol \(protocolVersion).")))
            c.close()
            return
        }
        guard let d = devices.authenticate(deviceId: m.deviceId, token: m.token) else {
            c.send(.error(ErrorMsg(code: "unauthorized", message: "This phone is not paired with this Mac any more.")))
            c.close()
            return
        }
        c.device = d
        sendWelcome(c, d)
        if !history.isEmpty { c.send(.history(HistoryMsg(samples: history))) }
        updateSampling()
        onChange?()
    }

    private func route(_ msg: ToMac, _ c: PhoneConnection, _ device: PairedDevice) {
        switch msg {
        case .subscribe(let m):
            let new = Set(m.topics.prefix(64).filter { $0.count <= 200 })
            let added = new.subtracting(c.topics)
            c.topics = new
            updateSampling()
            var fresh = Set<String>()
            for t in added {
                if t == Topic.media { sendMedia(to: c, force: true) } else if let d = lastSent[t] { c.send(data: d) }
                else { fresh.insert(t) }
            }
            if added.contains(Topic.sessions), lastSent[Topic.sessions] == nil { pollSessions(force: true) }
            if added.contains(Topic.procs), lastSent[Topic.procs] == nil { pollProcs() }
            if !fresh.isEmpty { sampleProviders(force: fresh) }
        case .run(let m):
            guard let item = deck.value.items.first(where: { $0.id == m.id }) else {
                c.send(.ack(AckMsg(req: m.req, ok: false, error: "That key no longer exists on the Mac.")))
                return
            }
            Task { [weak self, weak c] in
                guard let self else { return }
                let r = await self.runner.run(item.action, value: m.value)
                self.queue.async { c?.send(.ack(AckMsg(req: m.req, ok: r.ok, output: r.output, error: r.error))) }
            }
        case .layoutSet(let m):
            if let problem = LayoutCheck.problem(m.layout) {
                c.send(.ack(AckMsg(req: m.req, ok: false, error: problem)))
                return
            }
            do {
                try layouts.save(m.layout, for: device.device.id)
                c.send(.ack(AckMsg(req: m.req, ok: true)))
                for other in authenticated where other !== c && other.device?.device.id == device.device.id {
                    other.send(.layout(LayoutMsg(layout: m.layout)))
                }
                onChange?()
            } catch {
                c.send(.ack(AckMsg(req: m.req, ok: false, error: "Could not save the layout: \(error.localizedDescription)")))
            }
        case .act(let m):
            if m.target == "blob" {
                let id = m.args["id"] ?? ""
                let sources = blobSources
                Task { [weak self, weak c] in
                    let src = sources.first { id.hasPrefix($0.blobPrefix) }
                    let art = await src?.blob(id)
                    self?.queue.async {
                        if let art { c?.send(.artwork(art)) }
                        c?.send(.ack(AckMsg(req: m.req, ok: art != nil, error: art == nil ? "Not found." : nil)))
                    }
                }
                return
            }
            guard let t = targets[m.target] else {
                c.send(.ack(AckMsg(req: m.req, ok: false, error: "This Mac doesn't support “\(m.target)”.")))
                return
            }
            Task { [weak self, weak c] in
                let r = await t.act(op: m.op, args: m.args, device: device)
                self?.queue.async { c?.send(.ack(AckMsg(req: m.req, ok: r.ok, output: r.output, error: r.error))) }
                self?.refresh()
            }
        case .pointer(let m):
            guard settings.value.allowMouse else { return }
            services.trackpad.handle(m)
        case .mediaCmd(let m):
            let req = m.req, cmd = m.cmd
            DispatchQueue.global().async { [weak self, weak c] in
                guard let self else { return }
                let r = self.runner.media(cmd)
                self.queue.async { c?.send(.ack(AckMsg(req: req, ok: r.ok, output: r.output, error: r.error))) }
            }
        case .volumeCmd(let m):
            var ok = true
            if let level = m.level { ok = SystemVolume.set(level: level) && ok }
            if let mute = m.mute { ok = SystemVolume.set(muted: mute) && ok }
            if let step = m.step, let v = SystemVolume.read() {
                ok = SystemVolume.set(level: v.level + Double(step) * 0.0625) && ok
            }
            c.send(.ack(AckMsg(req: m.req, ok: ok, error: ok ? nil : "This output device has no volume control.")))
            broadcastMedia()
        case .kill(let m):
            guard settings.value.allowKill else {
                c.send(.ack(AckMsg(req: m.req, ok: false,
                                   error: "Ending processes from the phone is turned off on the Mac.")))
                return
            }
            let r = ProcessSampler.terminate(pid: m.pid)
            c.send(.ack(AckMsg(req: m.req, ok: r.ok, output: r.output, error: r.error)))
        case .sessionDetailReq(let m):
            let show = settings.value.showConversation
            DispatchQueue.global().async { [weak self, weak c] in
                guard let self else { return }
                let d = self.sessions.detail(id: m.id, showConversation: show)
                self.queue.async {
                    if let (s, tools, lines) = d {
                        c?.send(.sessionDetail(SessionDetailMsg(req: m.req, session: s, tools: tools, messages: lines)))
                    } else {
                        c?.send(.error(ErrorMsg(req: m.req, code: "not_found", message: "That session has ended.")))
                    }
                }
            }
        case .pair, .hello:
            break
        }
    }

    /// Runs a deck key from the Mac side (rules, webhooks, MQTT).
    public func runKey(_ id: String, value: Double? = nil) async -> ActionResult {
        guard let item = deck.value.items.first(where: { $0.id == id }) else { return .failure("No key “\(id)”.") }
        return await runner.run(item.action, value: value)
    }

    // MARK: Sampling

    private var authenticated: [PhoneConnection] { connections.filter { $0.device != nil } }
    private func wants(_ t: String) -> Bool { authenticated.contains { $0.topics.contains(t) } }
    /// Rules and MQTT read media and sessions even when no page shows them.
    public var backgroundNeeds: () -> Set<String> = { [] }

    private func updateSampling() {
        let bg = backgroundNeeds()
        if wants(Topic.stats) || bg.contains(Topic.stats) { stats.ping.start() } else { stats.ping.stop() }
        if wants(Topic.media) || bg.contains(Topic.media) { media.start() } else { media.stop() }
        var byProvider: [String: Set<String>] = [:]
        for t in allWanted where providers[topicName(t)] != nil { byProvider[topicName(t), default: []].insert(t) }
        for (name, p) in providers where (activeByProvider[name] ?? []) != (byProvider[name] ?? []) {
            p.wanted(byProvider[name] ?? [])
        }
        activeByProvider = byProvider
    }

    /// Phones currently connected, with what they show (for the menu bar and USB).
    public var connectedPhones: [(device: DeviceInfo, topics: Set<String>)] {
        queue.sync { authenticated.compactMap { c in c.device.map { ($0.device, c.topics) } } }
    }

    private func onTick() {
        tick += 1
        let bg = backgroundNeeds()
        if tick % 5 == 0 { updateSampling() }
        guard !authenticated.isEmpty || !bg.isEmpty else { return }
        // Stats are sampled while any phone is connected so charts have history the moment a page shows them.
        let s = stats.sample()
        latestStats = s
        history.append(s)
        if history.count > 90 { history.removeFirst(history.count - 90) }
        if wants(Topic.stats), let d = try? ToPhone.stats(StatsMsg(s: s)).encode() {
            for c in authenticated where c.topics.contains(Topic.stats) { c.send(data: d) }
        }
        if tick % 2 == 0, wants(Topic.procs) { pollProcs() }
        if tick % 2 == 1, wants(Topic.sessions) || bg.contains(Topic.sessions) { pollSessions(force: false) }
        if wants(Topic.media), let v = SystemVolume.read(), v != lastVolume { broadcastMedia() }
        sampleProviders()
    }

    private func pollProcs() {
        let list = procs.sample()
        publish(Topic.procs, .procs(ProcsMsg(list: list)), force: true)
    }

    private func pollSessions(force: Bool) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let list = (self.sessions.list() + self.services.otherSessions.list())
                .sorted { ($0.status == "waiting" ? 0 : 1, -$0.since) < ($1.status == "waiting" ? 0 : 1, -$1.since) }
            self.queue.async {
                self.latestSessions = list
                self.publish(Topic.sessions, .sessions(SessionsMsg(list: list)), force: force)
            }
        }
    }

    private func publish(_ topic: String, _ msg: ToPhone, force: Bool) {
        guard let d = try? msg.encode() else { return }
        if !force, lastSent[topic] == d { return }
        lastSent[topic] = d
        for c in authenticated where c.topics.contains(topic) { c.send(data: d) }
    }

    private func broadcastMedia() {
        for c in authenticated where c.topics.contains(Topic.media) { sendMedia(to: c, force: false) }
    }

    private func sendMedia(to c: PhoneConnection, force: Bool) {
        let v = SystemVolume.read()
        lastVolume = v
        if let art = media.artwork, media.now?.artwork == art.id, sentArtwork[c.id] != art.id {
            c.send(.artwork(art))
            sentArtwork[c.id] = art.id
        }
        c.send(.media(MediaMsg(now: media.now, volume: v)))
    }

    private func broadcast(_ msg: ToPhone, authenticatedOnly: Bool) {
        guard let d = try? msg.encode() else { return }
        for c in (authenticatedOnly ? authenticated : Array(connections)) { c.send(data: d) }
    }

    /// Re-sends each phone its layout (after an edit on the Mac).
    public func layoutsChanged() {
        queue.async { [self] in
            for c in authenticated { if let id = c.device?.device.id {
                c.send(.layout(LayoutMsg(layout: layouts.layout(for: id))))
            } }
        }
    }
}
