import CryptoKit
import Foundation

/// The QR payload: `dockassist://pair?v=1&id=…&name=…&fp=…&code=…&port=…&hosts=a,b`.
public struct PairLink: Equatable, Sendable {
    public var macId: String
    public var name: String
    /// Lowercase hex SHA-256 of the agent certificate's DER bytes.
    public var fingerprint: String
    public var code: String
    public var port: Int
    public var hosts: [String]

    public init(macId: String, name: String, fingerprint: String, code: String, port: Int, hosts: [String]) {
        self.macId = macId; self.name = name; self.fingerprint = fingerprint; self.code = code; self.port = port
        self.hosts = hosts
    }

    public var url: String {
        var c = URLComponents()
        c.scheme = "dockassist"
        c.host = "pair"
        c.queryItems = [
            URLQueryItem(name: "v", value: "1"),
            URLQueryItem(name: "id", value: macId),
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "fp", value: fingerprint),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "hosts", value: hosts.joined(separator: ",")),
        ]
        // URLComponents leaves "+" alone in queries; encode it so names like "A+B" survive.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.string ?? ""
    }

    public static func parse(_ s: String) -> PairLink? {
        guard let c = URLComponents(string: s.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme == "dockassist", c.host == "pair" else { return nil }
        var q: [String: String] = [:]
        for item in c.queryItems ?? [] { q[item.name] = item.value ?? "" }
        guard q["v"] == "1", let id = q["id"], !id.isEmpty, let name = q["name"],
              let fp = q["fp"]?.lowercased(), fp.count == 64, fp.allSatisfy(\.isHexDigit),
              let code = q["code"], !code.isEmpty,
              let port = Int(q["port"] ?? ""), (1...65535).contains(port) else { return nil }
        let hosts = (q["hosts"] ?? "").split(separator: ",").map(String.init).filter(HostRules.isAllowed)
        return PairLink(macId: id, name: name, fingerprint: fp, code: code, port: port, hosts: hosts)
    }
}

/// The 8-character check code shown on both screens: the fingerprint's first 8 hex digits as `A1B2 C3D4`.
public func checkCode(fingerprint: String) -> String {
    let p = fingerprint.uppercased().prefix(8)
    return "\(p.prefix(4)) \(p.suffix(4))"
}

public enum HostRules {
    /// Hosts a pairing link may name: private IPv4, Tailscale (100.64/10) and loopback.
    public static func isAllowed(_ host: String) -> Bool {
        let parts = host.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4, host.split(separator: ".").count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (127, _), (192, 168): return true
        case (172, let b): return (16...31).contains(b)
        case (100, let b): return (64...127).contains(b)
        default: return false
        }
    }
}

/// One-time pairing codes: single use, valid for five minutes.
public final class OneTimeCodes: @unchecked Sendable {
    private var codes: [String: Date] = [:]
    private let lock = NSLock()
    private let lifetime: TimeInterval
    private let now: () -> Date

    public init(lifetime: TimeInterval = 300, now: @escaping () -> Date = Date.init) {
        self.lifetime = lifetime; self.now = now
    }

    /// A fresh code like `K7Q2-9FXA-M3TD` (60 bits from an alphabet without look-alike characters).
    public func issue() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var rng = SystemRandomNumberGenerator()
        let raw = (0..<12).map { _ in alphabet[Int(rng.next(upperBound: UInt32(alphabet.count)))] }
        let code = "\(String(raw[0..<4]))-\(String(raw[4..<8]))-\(String(raw[8..<12]))"
        lock.withLock {
            codes = codes.filter { now().timeIntervalSince($0.value) < lifetime }
            codes[code] = now()
        }
        return code
    }

    public enum Outcome: Equatable { case ok, unknown, expired }

    /// Consumes the code: a second claim of the same code fails.
    public func claim(_ code: String) -> Outcome {
        lock.withLock {
            guard let issued = codes.removeValue(forKey: code.uppercased()) else { return .unknown }
            return now().timeIntervalSince(issued) < lifetime ? .ok : .expired
        }
    }
}

public struct PairedDevice: Codable, Equatable, Sendable {
    public var device: DeviceInfo
    /// Hex SHA-256 of the token; the token itself is never stored on the Mac.
    public var tokenHash: String
    public var pairedAt: Date
    public var lastSeen: Date?
}

/// Paired phones, persisted as JSON (0600) in the agent's data folder.
public final class DeviceStore: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var devices: [String: PairedDevice] = [:]

    public init(url: URL) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder.iso.decode([PairedDevice].self, from: data) {
            devices = Dictionary(list.map { ($0.device.id, $0) }, uniquingKeysWith: { $1 })
        }
    }

    public var all: [PairedDevice] { lock.withLock { devices.values.sorted { $0.pairedAt < $1.pairedAt } } }

    /// Registers (or re-pairs) a device and returns its new token.
    public func add(_ device: DeviceInfo, now: Date = Date()) -> String {
        let token = Self.newToken()
        lock.withLock {
            devices[device.id] = PairedDevice(device: device, tokenHash: Self.hash(token), pairedAt: now, lastSeen: now)
            save()
        }
        return token
    }

    public func authenticate(deviceId: String, token: String, now: Date = Date()) -> PairedDevice? {
        lock.withLock {
            guard var d = devices[deviceId], constantTimeEqual(d.tokenHash, Self.hash(token)) else { return nil }
            d.lastSeen = now
            devices[deviceId] = d
            save()
            return d
        }
    }

    public func remove(_ deviceId: String) { lock.withLock { devices[deviceId] = nil; save() } }
    public func removeAll() { lock.withLock { devices = [:]; save() } }

    private func save() {
        guard let data = try? JSONEncoder.iso.encode(Array(devices.values)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func newToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
    }

    static func hash(_ token: String) -> String { sha256Hex(Data(token.utf8)) }
}

public func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func constantTimeEqual(_ a: String, _ b: String) -> Bool {
    let x = Array(a.utf8), y = Array(b.utf8)
    guard x.count == y.count else { return false }
    var diff: UInt8 = 0
    for i in 0..<x.count { diff |= x[i] ^ y[i] }
    return diff == 0
}

extension JSONDecoder {
    static let iso: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}

extension JSONEncoder {
    static let iso: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
}
