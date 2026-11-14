import Darwin
import Foundation

public struct ProcessRow: Identifiable, Hashable, Codable {
    public let pid: pid_t
    public let ppid: pid_t
    public var name: String
    public let user: String
    public let uid: uid_t
    public let path: String
    public var cpu: Double            // percent of one core
    public var memory: UInt64         // physical footprint, bytes
    public var threads: Int32
    public var diskReadPerSec: Double
    public var diskWritePerSec: Double
    public var watts: Double
    public var wakeupsPerSec: Double
    public var isStopped: Bool
    /// Process start time.
    public var started: Date = .distantPast
    /// Total CPU time used since start, in seconds.
    public var cpuTimeSeconds: Double = 0
    /// Scheduler state from proc_bsdinfo: Running, Sleeping, Stopped, Zombie.
    public var status: String = "Sleeping"
    /// True when macOS refused usage data (another user's process without the helper).
    public var noAccess = false
    /// Set by the app layer, which can ask NSWorkspace about running apps.
    public var isApp: Bool = false
    public var id: pid_t { pid }

    /// The enclosing .app bundle, so helpers and XPC services count toward their app.
    public var appBundlePath: String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }
}

/// Samples every visible process via libproc. Run as a normal user it sees
/// limited data for other users' processes; the privileged helper runs the
/// same code as root and returns complete rows over XPC.
public final class ProcessSampler {
    private struct Prev { let cpuTime: UInt64; let read: UInt64; let write: UInt64; let energy: UInt64; let wakeups: UInt64 }
    private var previous: [pid_t: Prev] = [:]
    private var lastTime = Date()
    private var userCache: [uid_t: String] = [:]
    private let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    public init() {}

    public func sample() -> [ProcessRow] {
        let now = Date()
        let dt = max(now.timeIntervalSince(lastTime), 0.001)
        lastTime = now

        var rows: [ProcessRow] = []
        var next: [pid_t: Prev] = [:]

        for pid in Self.allPIDs() where pid > 0 {
            var bsd = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { continue }

            var task = proc_taskinfo()
            let hasTask = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, Int32(MemoryLayout<proc_taskinfo>.size)) > 0

            var usage = rusage_info_v4()
            let hasUsage = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) == 0
                }
            }

            let cpuTime = hasUsage ? UInt64(Double(usage.ri_user_time + usage.ri_system_time) * timebase) : 0
            let cur = Prev(cpuTime: cpuTime,
                           read: usage.ri_diskio_bytesread,
                           write: usage.ri_diskio_byteswritten,
                           energy: usage.ri_billed_energy,
                           wakeups: usage.ri_pkg_idle_wkups + usage.ri_interrupt_wkups)
            next[pid] = cur
            let old = previous[pid]

            func rate(_ a: UInt64, _ b: UInt64?) -> Double {
                guard let b, a >= b else { return 0 }
                return Double(a - b) / dt
            }

            let path = Self.path(pid: pid)
            var row = ProcessRow(
                pid: pid,
                ppid: pid_t(bsd.pbi_ppid),
                name: Self.shortName(bsd: bsd, path: path),
                user: userName(uid: bsd.pbi_uid),
                uid: bsd.pbi_uid,
                path: path,
                cpu: rate(cur.cpuTime, old?.cpuTime) / 1e9 * 100,
                memory: hasUsage ? usage.ri_phys_footprint : (hasTask ? task.pti_resident_size : 0),
                threads: hasTask ? task.pti_threadnum : 0,
                diskReadPerSec: rate(cur.read, old?.read),
                diskWritePerSec: rate(cur.write, old?.write),
                watts: rate(cur.energy, old?.energy) / 1e9,   // nanojoules/s → W
                wakeupsPerSec: rate(cur.wakeups, old?.wakeups),
                isStopped: bsd.pbi_status == UInt32(SSTOP))
            row.started = Date(timeIntervalSince1970: Double(bsd.pbi_start_tvsec) + Double(bsd.pbi_start_tvusec) / 1e6)
            row.cpuTimeSeconds = Double(cpuTime) / 1e9
            row.noAccess = !hasUsage && !hasTask
            // A process that used CPU this interval is effectively running.
            row.status = bsd.pbi_status == UInt32(SSTOP) ? "Stopped"
                : bsd.pbi_status == UInt32(SZOMB) ? "Zombie"
                : row.cpu > 0.5 ? "Running" : "Sleeping"
            rows.append(row)
        }

        previous = next
        return rows
    }

    // MARK: - Helpers

    public static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Array(pids.prefix(Int(max(n, 0))))
    }

    public static func path(pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
    }

    static func shortName(bsd: proc_bsdinfo, path: String) -> String {
        if !path.isEmpty { return (path as NSString).lastPathComponent }
        var bsd = bsd
        return withUnsafePointer(to: &bsd.pbi_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) * 2) { String(cString: $0) }
        }
    }

    func userName(uid: uid_t) -> String {
        if let cached = userCache[uid] { return cached }
        let name = getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? "\(uid)"
        userCache[uid] = name
        return name
    }
}
