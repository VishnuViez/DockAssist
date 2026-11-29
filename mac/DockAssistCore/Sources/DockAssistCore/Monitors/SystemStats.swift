import Darwin
import Foundation
import IOKit
import IOKit.ps

/// Samples the Mac once per call. CPU and network are rates, so the first call reports zero for them.
public final class SystemStats: @unchecked Sendable {
    private var lastCPU: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)] = []
    private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?
    private let temps = TemperatureSensors()
    public let ping: Pinger
    public let gpuName: String?

    public init(pingHost: String = "1.1.1.1") {
        ping = Pinger(host: pingHost)
        gpuName = sysctlString("machdep.cpu.brand_string")
    }

    public var hasTemps: Bool { temps.available }
    public var hasBattery: Bool { Self.battery() != nil }
    public var hasGPU: Bool { Self.gpuUtilization() != nil }

    public func sample(now: Date = Date()) -> StatsSample {
        let (cpu, cores) = cpuLoad()
        let (rx, tx) = Self.netBytes()
        var down = 0.0, up = 0.0
        if let l = lastNet {
            let dt = now.timeIntervalSince(l.at)
            if dt > 0, rx >= l.rx, tx >= l.tx { down = Double(rx - l.rx) / dt; up = Double(tx - l.tx) / dt }
        }
        lastNet = (rx, tx, now)
        let mem = Self.memory()
        return StatsSample(
            ts: Int64(now.timeIntervalSince1970 * 1000), cpu: cpu, cores: cores, gpu: Self.gpuUtilization(),
            gpuName: gpuName, memUsed: mem.used, memTotal: mem.total, swapUsed: Self.swapUsed(),
            netDown: down, netUp: up, ping: ping.latest, cpuTemp: temps.cpuTemperature(), battery: Self.battery(),
            uptime: Self.uptime(now: now), disks: Self.disks())
    }

    // MARK: CPU

    private func cpuLoad() -> (Double, [Double]) {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return (0, []) }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var now: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)] = []
        for i in 0..<Int(count) {
            let base = Int(CPU_STATE_MAX) * i
            now.append((UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])),
                        UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])),
                        UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])),
                        UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))))
        }
        defer { lastCPU = now }
        guard lastCPU.count == now.count else { return (0, Array(repeating: 0, count: now.count)) }
        var cores: [Double] = []
        var busyAll = 0.0, totalAll = 0.0
        for (a, b) in zip(lastCPU, now) {
            let busy = Double(b.user &- a.user) + Double(b.system &- a.system) + Double(b.nice &- a.nice)
            let total = busy + Double(b.idle &- a.idle)
            cores.append(total > 0 ? round1(busy / total * 100) : 0)
            busyAll += busy; totalAll += total
        }
        return (totalAll > 0 ? round1(busyAll / totalAll * 100) : 0, cores)
    }

    // MARK: Memory

    static func memory() -> (used: Int64, total: Int64) {
        var total: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &total, &size, nil, 0)
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return (0, Int64(total)) }
        let page = Int64(vm_kernel_page_size)
        // Activity Monitor's "Memory Used": app memory (internal − purgeable) + wired + compressed.
        let app = Int64(stats.internal_page_count) - Int64(stats.purgeable_count)
        let used = (max(app, 0) + Int64(stats.wire_count) + Int64(stats.compressor_page_count)) * page
        return (used, Int64(total))
    }

    static func swapUsed() -> Int64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? Int64(usage.xsu_used) : 0
    }

    // MARK: Disks

    static func disks() -> [Disk] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey,
                                      .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
                                      .volumeIsBrowsableKey, .volumeIsLocalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsBrowsable == true,
                  v.volumeIsLocal == true, let total = v.volumeTotalCapacity, total > 0 else { return nil }
            let free = v.volumeAvailableCapacityForImportantUsage ?? Int64(v.volumeAvailableCapacity ?? 0)
            return Disk(name: v.volumeName ?? url.lastPathComponent, used: Int64(total) - free, total: Int64(total))
        }
    }

    // MARK: Network

    /// Total bytes in and out of physical interfaces (en*, bridge*), 64-bit counters from NET_RT_IFLIST2.
    static func netBytes() -> (UInt64, UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return (0, 0) }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return (0, 0) }
        var rx: UInt64 = 0, tx: UInt64 = 0
        var offset = 0
        buf.withUnsafeBytes { raw in
            while offset + MemoryLayout<if_msghdr>.size <= len {
                let hdr = raw.load(fromByteOffset: offset, as: if_msghdr.self)
                if Int32(hdr.ifm_type) == RTM_IFINFO2 {
                    let m = raw.load(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(m.ifm_index), &name) != nil {
                        let n = String(cString: name)
                        if (n.hasPrefix("en") || n.hasPrefix("bridge")) && (m.ifm_flags & IFF_LOOPBACK) == 0 {
                            rx += m.ifm_data.ifi_ibytes; tx += m.ifm_data.ifi_obytes
                        }
                    }
                }
                guard hdr.ifm_msglen > 0 else { break }
                offset += Int(hdr.ifm_msglen)
            }
        }
        return (rx, tx)
    }

    // MARK: GPU

    /// "Device Utilization %" of the first IOAccelerator (Apple silicon and most Intel/AMD GPUs).
    static func gpuUtilization() -> Double? {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iter) }
        var entry = IOIteratorNext(iter)
        while entry != 0 {
            defer { IOObjectRelease(entry); entry = IOIteratorNext(iter) }
            guard let cf = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue(), let stats = cf as? [String: Any] else { continue }
            if let u = (stats["Device Utilization %"] ?? stats["GPU Activity(%)"]) as? NSNumber {
                return Double(truncating: u)
            }
        }
        return nil
    }

    // MARK: Battery, uptime

    static func battery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return Battery(pct: Int((Double(cur) / Double(max) * 100).rounded()),
                           charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                           plugged: (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
        }
        return nil
    }

    static func uptime(now: Date) -> Int64 {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 else { return 0 }
        return Int64(now.timeIntervalSince1970) - Int64(tv.tv_sec)
    }
}

func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }

// MARK: Temperature (private IOHIDEventSystem API, loaded at runtime; absent → nil)

final class TemperatureSensors: @unchecked Sendable {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias FloatValueFn = @convention(c) (AnyObject, Int32) -> Double

    private var client: AnyObject?
    private var copyServices: CopyServicesFn?
    private var copyProperty: CopyPropertyFn?
    private var copyEvent: CopyEventFn?
    private var floatValue: FloatValueFn?

    init() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let c = dlsym(h, "IOHIDEventSystemClientCreate"), let m = dlsym(h, "IOHIDEventSystemClientSetMatching"),
              let s = dlsym(h, "IOHIDEventSystemClientCopyServices"), let p = dlsym(h, "IOHIDServiceClientCopyProperty"),
              let e = dlsym(h, "IOHIDServiceClientCopyEvent"), let f = dlsym(h, "IOHIDEventGetFloatValue")
        else { return }
        let create = unsafeBitCast(c, to: CreateFn.self)
        guard let cl = create(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        let matching = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5] as CFDictionary
        _ = unsafeBitCast(m, to: SetMatchingFn.self)(cl, matching)
        client = cl
        copyServices = unsafeBitCast(s, to: CopyServicesFn.self)
        copyProperty = unsafeBitCast(p, to: CopyPropertyFn.self)
        copyEvent = unsafeBitCast(e, to: CopyEventFn.self)
        floatValue = unsafeBitCast(f, to: FloatValueFn.self)
    }

    var available: Bool { cpuTemperature() != nil }

    /// Average of the CPU-cluster sensors (Apple silicon "ACC MTR" / "tdie"), in °C.
    func cpuTemperature() -> Double? {
        guard let client, let copyServices, let copyProperty, let copyEvent, let floatValue,
              let services = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return nil }
        let typeTemperature: Int64 = 15
        var cpu: [Double] = []
        var dies: [Double] = []
        for svc in services {
            guard let name = copyProperty(svc, "Product" as CFString)?.takeRetainedValue() as? String,
                  let ev = copyEvent(svc, typeTemperature, 0, 0)?.takeRetainedValue() else { continue }
            let v = floatValue(ev, Int32(typeTemperature << 16))
            guard v > 0, v < 130 else { continue }
            if name.contains("ACC MTR") { cpu.append(v) } else if name.contains("tdie") { dies.append(v) }
        }
        let pick = cpu.isEmpty ? dies : cpu
        return pick.isEmpty ? nil : round1(pick.reduce(0, +) / Double(pick.count))
    }
}

// MARK: Ping (unprivileged ICMP datagram socket)

public final class Pinger: @unchecked Sendable {
    private let host: String
    private let lock = NSLock()
    private var value: Double?
    private var timer: DispatchSourceTimer?
    private var seq: UInt16 = 0

    public init(host: String) { self.host = host }

    public var latest: Double? { lock.withLock { value } }

    public func start(every interval: TimeInterval = 3) {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        t.schedule(deadline: .now(), repeating: interval)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let r = self.once()
            self.lock.withLock { self.value = r }
        }
        t.resume()
        timer = t
    }

    public func stop() { timer?.cancel(); timer = nil; lock.withLock { value = nil } }

    func once(timeoutMs: Int32 = 1500) -> Double? {
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return nil }
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        seq &+= 1
        let ident = UInt16(truncatingIfNeeded: getpid())
        var packet: [UInt8] = [8, 0, 0, 0, UInt8(ident >> 8), UInt8(ident & 0xFF), UInt8(seq >> 8), UInt8(seq & 0xFF)]
        packet += Array(repeating: 0x61, count: 24)
        let sum = Self.checksum(packet)
        packet[2] = UInt8(sum >> 8); packet[3] = UInt8(sum & 0xFF)
        let start = DispatchTime.now()
        let sent = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard sent == packet.count else { return nil }
        var buf = [UInt8](repeating: 0, count: 1500)
        var remaining = timeoutMs
        while remaining > 0 {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let t0 = DispatchTime.now()
            guard poll(&pfd, 1, remaining) > 0 else { return nil }
            let n = recv(fd, &buf, buf.count, 0)
            guard n > 0 else { return nil }
            // macOS delivers the IPv4 header with datagram ICMP replies.
            let ihl = (buf[0] >> 4) == 4 ? Int(buf[0] & 0x0F) * 4 : 0
            if n >= ihl + 8, buf[ihl] == 0,
               UInt16(buf[ihl + 6]) << 8 | UInt16(buf[ihl + 7]) == seq {
                let ns = DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
                return round1(Double(ns) / 1_000_000)
            }
            remaining -= Int32((DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1_000_000)
        }
        return nil
    }

    static func checksum(_ data: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < data.count { sum += UInt32(data[i]) << 8 | UInt32(data[i + 1]); i += 2 }
        if i < data.count { sum += UInt32(data[i]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return ~UInt16(sum)
    }
}
