import Foundation
import Network

/// TLS + WebSocket listener (Network.framework does both, no HTTP library needed), advertised over Bonjour as
/// `_dockassist._tcp`. TLS 1.2 is the floor because Android 6 has no TLS 1.3.
public final class Server: @unchecked Sendable {
    public static let serviceType = "_dockassist._tcp"

    public enum State: Equatable, Sendable { case stopped, starting, ready(port: UInt16), failed(String) }

    private let identity: Identity
    private let port: UInt16
    private let serviceName: String
    private let txt: [String: String]
    private let queue: DispatchQueue
    private var listener: NWListener?
    public var onConnection: ((PhoneConnection) -> Void)?
    public var onState: ((State) -> Void)?
    /// Advertise over Bonjour (tests turn this off).
    public var advertise = true

    public init(identity: Identity, port: UInt16, serviceName: String, txt: [String: String], queue: DispatchQueue) {
        self.identity = identity; self.port = port; self.serviceName = serviceName; self.txt = txt; self.queue = queue
    }

    public func start() throws {
        let tls = NWProtocolTLS.Options()
        guard let secId = sec_identity_create(identity.secIdentity) else { throw IdentityError.importFailed(-1) }
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, secId)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        tcp.noDelay = true
        let params = NWParameters(tls: tls, tcp: tcp)
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 4 << 20
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        params.allowLocalEndpointReuse = true

        let l = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port) ?? .any)
        if advertise {
            l.service = NWListener.Service(name: serviceName, type: Self.serviceType, domain: nil,
                                           txtRecord: NWTXTRecord(txt).data)
        }
        l.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .setup, .waiting: self.onState?(.starting)
            case .ready: self.onState?(.ready(port: l.port?.rawValue ?? self.port))
            case .failed(let e): self.onState?(.failed(Self.describe(e)))
            case .cancelled: self.onState?(.stopped)
            @unknown default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            let conn = PhoneConnection(c, queue: self.queue)
            self.onConnection?(conn)
            conn.start()
        }
        listener = l
        l.start(queue: queue)
    }

    public var boundPort: UInt16? { listener?.port?.rawValue }

    public func stop() { listener?.cancel(); listener = nil }

    static func describe(_ e: NWError) -> String {
        if case .posix(let code) = e, code == .EADDRINUSE { return "Port is already in use by another app." }
        return e.debugDescription
    }
}

/// One phone's WebSocket. Messages are JSON text frames.
public final class PhoneConnection: @unchecked Sendable, Hashable {
    private let nw: NWConnection
    private let queue: DispatchQueue
    public let id = UUID()
    public var onMessage: ((Data) -> Void)?
    public var onClose: (() -> Void)?
    private var closed = false

    // Session state, touched only on the hub queue.
    public var device: PairedDevice?
    public var topics: Set<String> = []

    init(_ nw: NWConnection, queue: DispatchQueue) { self.nw = nw; self.queue = queue }

    public var remote: String {
        if case .hostPort(let h, _) = nw.endpoint { return "\(h)" }
        return "\(nw.endpoint)"
    }

    func start() {
        nw.stateUpdateHandler = { [weak self] st in
            switch st {
            case .failed, .cancelled: self?.finish()
            default: break
            }
        }
        nw.start(queue: queue)
        receive()
    }

    private func receive() {
        nw.receiveMessage { [weak self] data, ctx, _, error in
            guard let self else { return }
            if error != nil { self.close(); return }
            if let meta = ctx?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                switch meta.opcode {
                case .text, .binary: if let data, !data.isEmpty { self.onMessage?(data) }
                case .close: self.close(); return
                default: break
                }
            }
            if !self.closed { self.receive() }
        }
    }

    public func send(_ msg: ToPhone) {
        guard let data = try? msg.encode() else { return }
        send(data: data)
    }

    public func send(data: Data) {
        guard !closed else { return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let ctx = NWConnection.ContentContext(identifier: "m", metadata: [meta])
        nw.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { [weak self] e in
            if e != nil { self?.close() }
        })
    }

    public func close() {
        guard !closed else { return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .close)
        meta.closeCode = .protocolCode(.normalClosure)
        let ctx = NWConnection.ContentContext(identifier: "close", metadata: [meta])
        nw.send(content: nil, contentContext: ctx, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.nw.cancel()
        })
        finish()
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        onClose?()
    }

    public static func == (a: PhoneConnection, b: PhoneConnection) -> Bool { a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(id) }
}

public enum LocalAddresses {
    /// IPv4 addresses a phone could reach: LAN (en*, bridge*) and Tailscale (utun* in 100.64/10).
    public static func current() -> [String] {
        var out: [String] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            defer { p = cur.pointee.ifa_next }
            guard let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: cur.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") || name.hasPrefix("utun") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let ip = String(cString: host)
            if HostRules.isAllowed(ip), !ip.hasPrefix("127."), !out.contains(ip) { out.append(ip) }
        }
        // LAN first, Tailscale after.
        return out.sorted { ($0.hasPrefix("100.") ? 1 : 0) < ($1.hasPrefix("100.") ? 1 : 0) }
    }

    /// en0's hardware address (`aa:bb:cc:dd:ee:ff`), for Wake-on-LAN.
    public static func hardwareAddress() -> String? {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return nil }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            defer { p = cur.pointee.ifa_next }
            guard let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_LINK),
                  String(cString: cur.pointee.ifa_name) == "en0" else { continue }
            return sa.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { dl -> String? in
                let d = dl.pointee
                guard d.sdl_alen == 6 else { return nil }
                var data = d.sdl_data
                let bytes = withUnsafeBytes(of: &data) { raw in Array(raw[Int(d.sdl_nlen)..<Int(d.sdl_nlen) + 6]) }
                return bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
            }
        }
        return nil
    }
}
