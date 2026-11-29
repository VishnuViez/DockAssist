import Darwin
import Foundation

/// USB connections, so a phone on a cable works without Wi-Fi:
/// - Android: `adb reverse tcp:<port> tcp:<port>` for every authorized device; the phone then reaches the Mac at
///   127.0.0.1. Needs adb (Android platform tools) and USB debugging.
/// - iPhone: usbmuxd tunnels. The iOS app listens on 127.0.0.1:8771 while open; the Mac connects to that port
///   through usbmuxd and relays the bytes to its own server. TLS still runs end to end between phone and Mac.
public final class USBService: DataProvider, @unchecked Sendable {
    public let name = "usb"
    unowned let hub: Hub
    private let queue = DispatchQueue(label: "dockassist.usb")
    private var timer: DispatchSourceTimer?
    private var reversed = Set<String>()
    private var iosDevices: [Int: String] = [:]
    private var tunnels: [Int: Int] = [:]
    private var listenFD: Int32 = -1
    public static let iosPort: UInt16 = 8771

    init(hub: Hub) { self.hub = hub }
    public func interval(_ topic: String) -> TimeInterval { 5 }

    public func sample(_ topic: String) async -> JSONValue? {
        let adb = Self.adbPath(hub.settings.value.adbPath) != nil
        return queue.sync {
            ["android": .array(reversed.sorted().map(JSONValue.string)),
             "ios": .array(iosDevices.values.sorted().map(JSONValue.string)),
             "adb": .bool(adb)]
        }
    }

    func start() {
        queue.async { [self] in
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 2, repeating: 5)
            t.setEventHandler { [weak self] in self?.poll() }
            t.resume()
            timer = t
        }
        if hub.settings.value.usbIOS { DispatchQueue.global().async { [weak self] in self?.listenForDevices() } }
    }

    func stop() {
        queue.async { [self] in
            timer?.cancel(); timer = nil
            if listenFD >= 0 { close(listenFD); listenFD = -1 }
        }
    }

    /// The adb to use. `setting` is the path from Settings: adb itself, its platform-tools folder or the SDK folder.
    /// Empty means find it: the login shell's PATH and the usual folders, then ANDROID_HOME / ANDROID_SDK_ROOT and
    /// Android Studio's default SDK. A set path that has no adb gives nil rather than quietly using another copy.
    public static func adbPath(_ setting: String) -> String? {
        let fm = FileManager.default
        let set = (setting.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        if !set.isEmpty {
            return [set, set + "/adb", set + "/platform-tools/adb"].first {
                var dir: ObjCBool = false
                return fm.fileExists(atPath: $0, isDirectory: &dir) && !dir.boolValue && fm.isExecutableFile(atPath: $0)
            }
        }
        let env = ProcessInfo.processInfo.environment
        let sdks = [env["ANDROID_HOME"], env["ANDROID_SDK_ROOT"], NSHomeDirectory() + "/Library/Android/sdk"].compactMap { $0 }
        return ToolLocator.find("adb") ?? sdks.map { $0 + "/platform-tools/adb" }.first { fm.isExecutableFile(atPath: $0) }
    }

    private func poll() {
        let s = hub.settings.value
        if s.usbAndroid, let adb = Self.adbPath(s.adbPath) { pollAndroid(adb, port: s.port) }
        if s.usbIOS { for (id, _) in iosDevices where tunnels[id, default: 0] == 0 { openTunnel(device: id) } }
    }

    private func pollAndroid(_ adb: String, port: Int) {
        Task {
            guard let r = await runTool(adb, ["devices"], timeout: 8), r.status == 0 else { return }
            let serials = String(decoding: r.out, as: UTF8.self).split(separator: "\n").dropFirst().compactMap { line -> String? in
                let p = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
                return p.count >= 2 && p[1] == "device" ? String(p[0]) : nil
            }
            var now = Set<String>()
            for serial in serials {
                // Check every time: a reconnect or an adb restart drops the reverse without changing the serial.
                if let l = await runTool(adb, ["-s", serial, "reverse", "--list"], timeout: 8),
                   String(decoding: l.out, as: UTF8.self).contains("tcp:\(port)") { now.insert(serial); continue }
                if let rr = await runTool(adb, ["-s", serial, "reverse", "tcp:\(port)", "tcp:\(port)"], timeout: 8), rr.status == 0 {
                    now.insert(serial)
                }
            }
            self.queue.async { self.reversed = now }
        }
    }

    // MARK: usbmuxd

    private static func muxSocket() -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutablePointer(to: &addr.sun_path) { p in
            "/var/run/usbmuxd".withCString { strncpy(UnsafeMutableRawPointer(p).assumingMemoryBound(to: CChar.self), $0, 103) }
        }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if ok != 0 { close(fd); return nil }
        return fd
    }

    private static func send(_ fd: Int32, _ dict: [String: Any], tag: UInt32) -> Bool {
        guard let body = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0) else { return false }
        var header = Data(count: 16)
        header.withUnsafeMutableBytes { p in
            p.storeBytes(of: UInt32(16 + body.count).littleEndian, toByteOffset: 0, as: UInt32.self)
            p.storeBytes(of: UInt32(1).littleEndian, toByteOffset: 4, as: UInt32.self)
            p.storeBytes(of: UInt32(8).littleEndian, toByteOffset: 8, as: UInt32.self)
            p.storeBytes(of: tag.littleEndian, toByteOffset: 12, as: UInt32.self)
        }
        let all = header + body
        return all.withUnsafeBytes { write(fd, $0.baseAddress, all.count) } == all.count
    }

    private static func readExact(_ fd: Int32, _ n: Int) -> Data? {
        var d = Data(count: n), got = 0
        while got < n {
            let r = d.withUnsafeMutableBytes { read(fd, $0.baseAddress! + got, n - got) }
            if r <= 0 { return nil }
            got += r
        }
        return d
    }

    private static func receive(_ fd: Int32) -> [String: Any]? {
        guard let h = readExact(fd, 16) else { return nil }
        let len = Int(h.withUnsafeBytes { $0.load(as: UInt32.self).littleEndian })
        guard len >= 16, len < 1 << 20, let body = readExact(fd, len - 16) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: body, format: nil)) as? [String: Any]
    }

    private func listenForDevices() {
        while true {
            guard let fd = Self.muxSocket() else { sleep(10); continue }
            queue.sync { listenFD = fd }
            _ = Self.send(fd, ["MessageType": "Listen", "ClientVersionString": "DockAssist", "ProgName": "DockAssist"], tag: 1)
            while let msg = Self.receive(fd) {
                guard let type = msg["MessageType"] as? String else { continue }
                let id = msg["DeviceID"] as? Int ?? -1
                if type == "Attached", let props = msg["Properties"] as? [String: Any],
                   props["ConnectionType"] as? String == "USB" {
                    let serial = props["SerialNumber"] as? String ?? "\(id)"
                    queue.async { self.iosDevices[id] = serial; self.openTunnel(device: id) }
                } else if type == "Detached" {
                    queue.async { self.iosDevices[id] = nil; self.tunnels[id] = nil }
                }
            }
            close(fd)
            sleep(5)
        }
    }

    /// Keeps one idle tunnel open per iPhone, so the app can connect the moment it starts.
    private func openTunnel(device id: Int) {
        guard tunnels[id, default: 0] == 0 else { return }
        tunnels[id] = 1
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            defer { self.queue.async { self.tunnels[id] = 0 } }
            guard let fd = Self.muxSocket() else { return }
            let port = Self.iosPort
            let swapped = Int((port & 0xFF) << 8 | (port >> 8))
            guard Self.send(fd, ["MessageType": "Connect", "DeviceID": id, "PortNumber": swapped,
                                 "ClientVersionString": "DockAssist", "ProgName": "DockAssist"], tag: 2),
                  let r = Self.receive(fd), r["Number"] as? Int == 0 else { close(fd); return }
            // Connected to the app. Connect to the local server only once the phone starts talking (TLS),
            // so an idle tunnel doesn't trip the server's hello timeout.
            var first = [UInt8](repeating: 0, count: 65536)
            let n = read(fd, &first, first.count)
            guard n > 0 else { close(fd); return }
            guard let local = Self.connectLocal(port: UInt16(self.hub.settings.value.port)) else { close(fd); return }
            _ = first.withUnsafeBytes { write(local, $0.baseAddress, n) }
            self.queue.async { self.tunnels[id] = 0; self.openTunnel(device: id) }
            Self.pipe(fd, local)
        }
    }

    static func connectLocal(port: UInt16) -> Int32? {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { return nil }
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if ok != 0 { close(s); return nil }
        return s
    }

    /// Copies bytes both ways until either side closes.
    static func pipe(_ a: Int32, _ b: Int32) {
        let g = DispatchGroup()
        for (from, to) in [(a, b), (b, a)] {
            g.enter()
            DispatchQueue.global().async {
                var buf = [UInt8](repeating: 0, count: 65536)
                while true {
                    let n = read(from, &buf, buf.count)
                    if n <= 0 { break }
                    var off = 0
                    while off < n {
                        let w = buf.withUnsafeBytes { write(to, $0.baseAddress! + off, n - off) }
                        if w <= 0 { break }
                        off += w
                    }
                    if off < n { break }
                }
                shutdown(to, SHUT_WR)
                g.leave()
            }
        }
        g.wait()
        close(a); close(b)
    }
}
