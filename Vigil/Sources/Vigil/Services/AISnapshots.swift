import Foundation
import VigilShared

/// Plain-text snapshots of each page for Ask AI. Short, labelled lines with
/// units, so any model can read them and quote the numbers back.
enum AISnapshot {
    private static func pct(_ f: Double) -> String { Format.percent(f) }
    private static func bytes(_ b: some BinaryInteger) -> String { Format.bytes(b) }

    static func machine() -> String {
        let hw = HardwareInfo.current
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        return "Mac: \(hw.chip), \(hw.physicalCores) cores"
            + (hw.performanceCores.map { " (\($0) performance" } ?? "")
            + (hw.efficiencyCores.map { ", \($0) efficiency)" } ?? (hw.performanceCores == nil ? "" : ")"))
            + ", \(bytes(ProcessInfo.processInfo.physicalMemory)) RAM, macOS \(os), up \(Format.duration(ProcessInfo.processInfo.systemUptime))"
    }

    static func vitals(_ m: SystemMonitor) -> [String] {
        var lines: [String] = []
        lines.append("CPU: \(pct(m.totalCPU)) (user \(pct(m.userCPU)), system \(pct(m.systemCPU)))"
                     + (m.totals.cpuAvgToday.map { ", average today \(pct($0))" } ?? ""))
        let mem = m.memory
        lines.append("Memory: \(bytes(mem.used)) of \(bytes(mem.total)) used (\(pct(mem.fraction))), pressure \(mem.pressure.rawValue), "
                     + "app \(bytes(mem.app)), wired \(bytes(mem.wired)), compressed \(bytes(mem.compressed)), swap used \(bytes(mem.swapUsed))")
        for g in m.gpus {
            lines.append("GPU \(g.name): " + (g.utilization.map(pct) ?? "no reading")
                         + (g.memoryInUse.map { ", memory in use \(bytes($0))" } ?? ""))
        }
        if let t = m.cpuDie { lines.append("CPU die temperature: \(Format.temperature(t))") }
        if let p = m.power {
            lines.append("Power: package \(Format.watts(p.package)) (CPU \(Format.watts(p.cpu)), GPU \(Format.watts(p.gpu)), "
                         + "Neural Engine \(Format.watts(p.ane)), memory \(Format.watts(p.dram)))")
        }
        for i in m.interfaces {
            lines.append("Network \(i.title): down \(Format.rate(i.bytesInPerSec)), up \(Format.rate(i.bytesOutPerSec))")
        }
        lines.append("Network data: today \(bytes(m.totals.netToday)), 7 days \(bytes(m.totals.net7d)), 30 days \(bytes(m.totals.net30d))")
        for v in m.volumes {
            let smart = m.diskHealth[v.url].map { ", SMART \($0.smartStatus)" } ?? ""
            lines.append("Disk \(v.name): \(bytes(v.available)) free of \(bytes(v.total)) (\(pct(v.fraction)) used)\(smart)")
        }
        for d in m.diskIO {
            lines.append("Disk I/O \(d.model.isEmpty ? d.name : d.model): read \(Format.rate(d.readPerSec)), write \(Format.rate(d.writePerSec))")
        }
        if let b = m.battery {
            lines.append("Battery: \(b.percent)%, " + (b.isCharging ? "charging" : b.onAC ? "on power adapter" : "on battery"))
        }
        lines.append("Processes: \(m.processes.count), threads: \(m.threadCount)"
                     + (m.usingHelper ? "" : " (helper off: some other users' processes may be hidden)"))
        return lines
    }

    static func topApps(_ m: SystemMonitor, limit: Int = 8) -> [String] {
        let apps = m.appUsage
        func row(_ a: AppUsage) -> String {
            "  - \(a.name): CPU \(String(format: "%.0f%%", a.cpu)), memory \(bytes(a.memory)), "
                + "energy \(Format.watts(a.watts)), disk \(Format.rate(a.diskPerSec)), \(a.pids.count) process(es)"
        }
        return ["Top apps by CPU:"] + apps.sorted { $0.cpu > $1.cpu }.prefix(limit).map(row)
            + ["Top apps by memory:"] + apps.sorted { $0.memory > $1.memory }.prefix(limit).map(row)
    }

    // MARK: Pages

    static func summary(_ m: SystemMonitor) -> String {
        ([machine()] + vitals(m) + topApps(m)).joined(separator: "\n")
    }

    static func performance(_ m: SystemMonitor, focus: String) -> String {
        var lines = [machine(), "Selected device: \(focus)"] + vitals(m)
        lines.append("Per-core usage: " + m.cores.enumerated().map { "\($0.offset + 1): \(pct($0.element.total))" }.joined(separator: ", "))
        if !m.temperatures.isEmpty {
            lines.append("Temperature sensors:")
            lines += m.temperatures.sorted { $0.celsius > $1.celsius }.prefix(20)
                .map { "  - \($0.name): \(Format.temperature($0.celsius))" }
        }
        lines += topApps(m, limit: 10)
        let energy = m.appUsage.sorted { $0.watts > $1.watts }.prefix(8)
        lines.append("Top apps by energy:")
        lines += energy.map { "  - \($0.name): \(Format.watts($0.watts))" }
        return lines.joined(separator: "\n")
    }

    static func processes(_ m: SystemMonitor, selected: pid_t?) -> String {
        let ps = m.processes
        func row(_ p: ProcessRow) -> String {
            let app = p.isApp ? ", app" : ""
            let cpu = String(format: "%.1f%%", p.cpu)
            let wakes = String(format: "%.0f", p.wakeupsPerSec)
            let status = p.isStopped ? "Stopped" : p.status
            let access = p.noAccess ? ", no access" : ""
            return "  - \(p.name) (pid \(p.pid), user \(p.user)\(app)): CPU \(cpu), "
                + "memory \(bytes(p.memory)), threads \(p.threads), energy \(Format.watts(p.watts)), "
                + "wakeups \(wakes)/s, CPU time \(Format.cpuTime(p.cpuTimeSeconds)), "
                + "status \(status)\(access)"
        }
        var lines = [machine()] + Array(vitals(m).prefix(2))
        lines.append("\(ps.count) processes, \(ps.filter(\.isApp).count) apps, \(ps.filter(\.noAccess).count) with no access")
        lines.append("Top 20 by CPU:")
        lines += ps.sorted { $0.cpu > $1.cpu }.prefix(20).map { row($0) }
        lines.append("Top 20 by memory:")
        lines += ps.sorted { $0.memory > $1.memory }.prefix(20).map { row($0) }
        lines.append("Top 10 by wakeups:")
        lines += ps.sorted { $0.wakeupsPerSec > $1.wakeupsPerSec }.prefix(10).map { row($0) }
        let stopped = ps.filter(\.isStopped)
        if !stopped.isEmpty {
            lines.append("Stopped (paused) processes:")
            lines += stopped.map { row($0) }
        }
        if let pid = selected, let p = ps.first(where: { $0.pid == pid }) {
            lines.append("Selected process: " + row(p).trimmingCharacters(in: .whitespacesAndNewlines)
                         + ", parent pid \(p.ppid), started \(p.started.formatted()), path \(p.path)")
        }
        return lines.joined(separator: "\n")
    }

    static func apps(_ apps: [InstalledApp], startup: [StartupItem], tab: String) -> String {
        let total = apps.reduce(Int64(0)) { $0 + $1.size }
        var lines = [machine(), "Showing tab: \(tab)", "\(apps.count) apps installed, \(bytes(total)) in total"]
        lines.append("Largest 15 apps:")
        lines += apps.sorted { $0.size > $1.size }.prefix(15).map {
            "  - \($0.name) \($0.version) (\($0.source), \($0.developer)): \(bytes($0.size)), last opened "
                + ($0.lastOpened.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "never/unknown")
        }
        let cutoff = Date().addingTimeInterval(-90 * 86_400)
        let stale = apps.filter { ($0.lastOpened ?? .distantPast) < cutoff }.sorted { $0.size > $1.size }
        lines.append("Not opened in 90+ days: \(stale.count) apps, \(bytes(stale.reduce(Int64(0)) { $0 + $1.size }))")
        lines += stale.prefix(15).map { "  - \($0.name): \(bytes($0.size))" }
        lines.append("Startup items (\(startup.count), \(startup.filter(\.isEnabled).count) on):")
        lines += startup.prefix(60).map {
            "  - [\($0.isEnabled ? "on" : "off")] \($0.kind.rawValue): \($0.label)"
                + ($0.appName.map { " (from \($0))" } ?? " (no owning app found)")
                + ($0.canToggle ? "" : ", can't be switched in Vigil")
        }
        return lines.joined(separator: "\n")
    }

    static func bluetooth(_ bt: BluetoothManager) -> String {
        func row(_ d: BluetoothDevice) -> String {
            let battery: String
            if let l = d.battery.left, let r = d.battery.right { battery = "left \(l)%, right \(r)%" + (d.battery.caseLevel.map { ", case \($0)%" } ?? "") }
            else if let b = d.battery.main { battery = "\(b)%" } else { battery = "not reported" }
            return "  - \(d.name) (\(bt.typeLabel(d)), \(d.transport.rawValue)): signal "
                + (d.rssi.map { "\($0) dBm" } ?? "no reading") + ", battery \(battery)"
        }
        var lines = [machine(), "Bluetooth is \(bt.poweredOn ? "on" : "off")"]
        lines.append("Connected (\(bt.connected.count)):"); lines += bt.connected.map(row)
        lines.append("Paired, not connected (\(bt.notConnected.count)):"); lines += bt.notConnected.map(row)
        lines.append("Nearby from last scan: \(bt.nearby.count)"); lines += bt.nearby.prefix(10).map(row)
        lines.append("Signal guide: above -55 dBm excellent, -55 to -67 good, -67 to -80 weak, below -80 poor.")
        return lines.joined(separator: "\n")
    }

    static func cleanup(_ items: [CleanupItem], selected: Set<URL>, scanned: Bool) -> String {
        guard scanned || !items.isEmpty else { return machine() + "\nCleanup hasn't scanned yet. No results to analyse." }
        var lines = [machine()]
        let total = items.reduce(Int64(0)) { $0 + $1.size }
        let picked = items.filter { selected.contains($0.url) }.reduce(Int64(0)) { $0 + $1.size }
        lines.append("Found \(items.count) items, \(bytes(total)); selected for cleaning: \(bytes(picked))")
        for c in CleanupItem.Category.allCases {
            let group = items.filter { $0.category == c }
            guard !group.isEmpty else { continue }
            lines.append("\(c.rawValue)\(c.reviewOnly ? " (review only, never cleaned automatically)" : ""): "
                         + "\(group.count) items, \(bytes(group.reduce(Int64(0)) { $0 + $1.size }))")
            lines += group.sorted { $0.size > $1.size }.prefix(5).map {
                "  - \($0.url.path): \(bytes($0.size))" + ($0.note.map { " (\($0))" } ?? "")
                    + ($0.ownerBundleID.map { ", needs \($0) to quit" } ?? "")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func diskSpace(root: DiskNode?, current: DiskNode?, volumes: [VolumeInfo]) -> String {
        var lines = [machine()]
        lines += volumes.map { "Disk \($0.name): \(bytes($0.available)) free of \(bytes($0.total)) (\(pct($0.fraction)) used)" }
        guard let root else { return (lines + ["No folder scanned yet."]).joined(separator: "\n") }
        let node = current ?? root
        lines.append("Scanned \(root.url.path): \(bytes(root.size))")
        lines.append("Looking at \(node.url.path): \(bytes(node.size)). Largest items inside:")
        lines += node.children.sorted { $0.size > $1.size }.prefix(25).map {
            "  - \($0.name)\($0.isDirectory ? "/" : ""): \(bytes($0.size)) (\(node.size > 0 ? pct(Double($0.size) / Double(node.size)) : "—"))"
        }
        return lines.joined(separator: "\n")
    }
}
