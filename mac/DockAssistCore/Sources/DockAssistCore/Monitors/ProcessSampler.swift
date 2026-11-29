import Darwin
import Foundation

/// The user's heaviest apps. Processes inside one `.app` bundle (helpers, renderers) are grouped under that app.
/// Processes of other users (root daemons) can't be read without privileges and are skipped.
public final class ProcessSampler: @unchecked Sendable {
    private var last: [Int32: UInt64] = [:]
    private var lastAt: UInt64 = 0
    private let timebase: (numer: UInt32, denom: UInt32) = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return (tb.numer, tb.denom)
    }()

    public init() {}

    public func sample(limit: Int = 40) -> [Proc] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard n > 0 else { return [] }
        let nowTicks = mach_absolute_time()
        let wallNs = lastAt == 0 ? 0 : Double(nowTicks - lastAt) * Double(timebase.numer) / Double(timebase.denom)
        var current: [Int32: UInt64] = [:]
        struct Group { var pid: Int32; var leaderMem: Int64; var cpu: Double; var mem: Int64; var count: Int }
        var groups: [String: Group] = [:]
        for pid in pids.prefix(Int(n)) where pid > 0 {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            let ticks = info.pti_total_user + info.pti_total_system
            current[pid] = ticks
            var cpu = 0.0
            if wallNs > 0, let prev = last[pid], ticks >= prev {
                // pti_total_* are Mach absolute-time units on Apple silicon; convert to ns.
                let ns = Double(ticks - prev) * Double(timebase.numer) / Double(timebase.denom)
                cpu = ns / wallNs * 100
            }
            let name = Self.displayName(pid: pid)
            let mem = Int64(info.pti_resident_size)
            var g = groups[name] ?? Group(pid: pid, leaderMem: mem, cpu: 0, mem: 0, count: 0)
            if mem > g.leaderMem { g.pid = pid; g.leaderMem = mem }
            g.cpu += cpu; g.mem += mem; g.count += 1
            groups[name] = g
        }
        last = current
        lastAt = nowTicks
        return groups.map { Proc(pid: $0.value.pid, name: $0.key, cpu: round1($0.value.cpu), mem: $0.value.mem,
                                 count: $0.value.count) }
            .sorted { $0.cpu != $1.cpu ? $0.cpu > $1.cpu : $0.mem > $1.mem }
            .prefix(limit).map { $0 }
    }

    static func displayName(pid: Int32) -> String {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        if proc_pidpath(pid, &path, UInt32(path.count)) > 0 {
            let p = String(cString: path)
            if let r = p.range(of: ".app/") {
                let bundle = p[..<r.lowerBound]
                if let slash = bundle.lastIndex(of: "/") { return String(bundle[bundle.index(after: slash)...]) }
            }
            return (p as NSString).lastPathComponent
        }
        var name = [CChar](repeating: 0, count: 256)
        proc_name(pid, &name, UInt32(name.count))
        return String(cString: name)
    }

    /// Asks the process to quit (SIGTERM). Only processes of the same user can be signalled.
    public static func terminate(pid: Int32) -> ActionResult {
        guard pid > 1 else { return .failure("Not a valid process.") }
        if kill(pid, SIGTERM) == 0 { return .success("Asked \(displayName(pid: pid)) to quit") }
        return .failure(errno == EPERM ? "That process belongs to another user." : "That process is not running.")
    }
}
