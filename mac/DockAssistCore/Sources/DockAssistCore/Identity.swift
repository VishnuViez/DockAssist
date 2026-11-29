import Foundation
import IOKit
import Security

/// Where the agent keeps its files. Tests point this at a temporary folder.
public struct AgentPaths: Sendable {
    public var root: URL

    public init(root: URL) { self.root = root }

    public static var standard: AgentPaths {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AgentPaths(root: base.appendingPathComponent("DockAssist", isDirectory: true))
    }

    public var identityP12: URL { root.appendingPathComponent("identity.p12") }
    public var identityPass: URL { root.appendingPathComponent("identity.pass") }
    public var macId: URL { root.appendingPathComponent("mac-id") }
    public var devices: URL { root.appendingPathComponent("devices.json") }
    public var deck: URL { root.appendingPathComponent("deck.json") }
    public var settings: URL { root.appendingPathComponent("settings.json") }
    public var layouts: URL { root.appendingPathComponent("layouts", isDirectory: true) }
    public func layout(for deviceId: String) -> URL {
        let safe = deviceId.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return layouts.appendingPathComponent("\(safe.isEmpty ? "default" : safe).json")
    }
}

public enum IdentityError: Error, CustomStringConvertible {
    case openssl(String)
    case importFailed(OSStatus)

    public var description: String {
        switch self {
        case .openssl(let s): return "Creating the certificate failed: \(s)"
        case .importFailed(let s): return "Loading the certificate failed (OSStatus \(s))"
        }
    }
}

/// The agent's TLS identity: a P-256 key and a 10-year self-signed certificate, made once with the system's
/// LibreSSL and kept as a PKCS#12 file (0600). It is imported in memory only, so the login keychain is never
/// touched and rebuilt, re-signed copies of the app never trigger keychain prompts.
public final class Identity: @unchecked Sendable {
    public let secIdentity: SecIdentity
    public let certificateDER: Data
    /// Lowercase hex SHA-256 of the certificate DER — what phones pin.
    public let fingerprint: String

    init(secIdentity: SecIdentity, certificateDER: Data) {
        self.secIdentity = secIdentity
        self.certificateDER = certificateDER
        self.fingerprint = sha256Hex(certificateDER)
    }

    public static func loadOrCreate(paths: AgentPaths) throws -> Identity {
        let fm = FileManager.default
        if !fm.fileExists(atPath: paths.identityP12.path) || !fm.fileExists(atPath: paths.identityPass.path) {
            try create(paths: paths)
        }
        let pass = try String(contentsOf: paths.identityPass, encoding: .utf8)
        return try load(p12: Data(contentsOf: paths.identityP12), password: pass)
    }

    /// Deletes the identity so the next start makes a new one (every phone must pair again).
    public static func reset(paths: AgentPaths) {
        try? FileManager.default.removeItem(at: paths.identityP12)
        try? FileManager.default.removeItem(at: paths.identityPass)
    }

    static func create(paths: AgentPaths) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.root, withIntermediateDirectories: true)
        let tmp = fm.temporaryDirectory.appendingPathComponent("dockassist-id-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: tmp) }
        let key = tmp.appendingPathComponent("key.pem").path
        let cert = tmp.appendingPathComponent("cert.pem").path
        let pass = DeviceStore.newToken()
        let host = Host.current().localizedName ?? "Mac"
        try openssl(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", key])
        try openssl(["req", "-x509", "-new", "-key", key, "-subj", "/CN=DockAssist \(sanitize(host))",
                     "-days", "3650", "-sha256", "-out", cert])
        try openssl(["pkcs12", "-export", "-inkey", key, "-in", cert, "-out", paths.identityP12.path,
                     "-passout", "pass:\(pass)", "-name", "DockAssist"])
        try pass.write(to: paths.identityPass, atomically: true, encoding: .utf8)
        for p in [paths.identityP12.path, paths.identityPass.path] {
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p)
        }
    }

    static func load(p12: Data, password: String) throws -> Identity {
        var items: CFArray?
        let opts: [String: Any] = [kSecImportExportPassphrase as String: password,
                                   kSecImportToMemoryOnly as String: true]
        let status = SecPKCS12Import(p12 as CFData, opts as CFDictionary, &items)
        guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first,
              let idRef = first[kSecImportItemIdentity as String] else { throw IdentityError.importFailed(status) }
        let identity = idRef as! SecIdentity
        var certRef: SecCertificate?
        let cs = SecIdentityCopyCertificate(identity, &certRef)
        guard cs == errSecSuccess, let certRef else { throw IdentityError.importFailed(cs) }
        return Identity(secIdentity: identity, certificateDER: SecCertificateCopyData(certRef) as Data)
    }

    private static func openssl(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw IdentityError.openssl(msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func sanitize(_ s: String) -> String {
        String(s.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }.prefix(40))
    }
}

public enum MacIdentity {
    /// A random, stable ID for this Mac, created on first use.
    public static func macId(paths: AgentPaths) -> String {
        if let s = try? String(contentsOf: paths.macId, encoding: .utf8), !s.isEmpty {
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let id = "m-" + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(12)
        try? FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        try? id.write(to: paths.macId, atomically: true, encoding: .utf8)
        return id
    }

    public static var computerName: String { Host.current().localizedName ?? "Mac" }

    /// Marketing name such as "MacBook Air (M2, 2022)", from the device tree; falls back to hw.model.
    public static var modelName: String {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        defer { if entry != 0 { IOObjectRelease(entry) } }
        if entry != 0, let cf = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue(), let data = cf as? Data {
            let s = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
            if !s.isEmpty { return s }
        }
        return sysctlString("hw.model") ?? "Mac"
    }
}

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
    return String(cString: buf)
}
