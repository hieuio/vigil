import AppKit
import Darwin
import VigilShared

/// Process actions. Tries directly first; if the process belongs to someone
/// else (EPERM) and the helper is installed, retries as root.
enum ProcessActions {
    static func send(_ signal: Int32, to pid: pid_t) {
        if kill(pid, signal) == 0 { return }
        if errno == EPERM { HelperClient.shared.sendSignal(signal, to: pid) }
    }

    static func quit(_ pid: pid_t) {
        if let app = NSRunningApplication(processIdentifier: pid), app.terminate() { return }
        send(SIGTERM, to: pid)
    }

    static func forceQuit(_ pid: pid_t) { send(SIGKILL, to: pid) }
    static func pause(_ pid: pid_t) { send(SIGSTOP, to: pid) }
    static func resume(_ pid: pid_t) { send(SIGCONT, to: pid) }

    /// Quits the process and every descendant, children first.
    static func quitTree(_ pid: pid_t, in rows: [ProcessRow]) {
        for child in rows where child.ppid == pid { quitTree(child.pid, in: rows) }
        send(SIGTERM, to: pid)
    }

    static func setPriority(_ nice: Int32, for pid: pid_t) {
        if setpriority(PRIO_PROCESS, id_t(pid), nice) == 0 { return }
        // Raising priority (negative nice) always needs root.
        HelperClient.shared.setPriority(nice, for: pid)
    }

    /// Runs /usr/bin/sample for 3 seconds and opens the report.
    static func sample(_ pid: pid_t) {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("sample-\(pid).txt")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        task.arguments = ["\(pid)", "3", "-file", out.path]
        task.terminationHandler = { _ in DispatchQueue.main.async { NSWorkspace.shared.open(out) } }
        try? task.run()
    }
}

/// Adds what only the GUI session knows: which processes are apps, and their display names.
enum ProcessEnricher {
    static func enrich(_ rows: [ProcessRow]) -> [ProcessRow] {
        let running = NSWorkspace.shared.runningApplications
        let apps = Dictionary(running.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        return rows.map { row in
            var r = row
            if let app = apps[row.pid] {
                r.isApp = app.activationPolicy == .regular
                if let name = app.localizedName { r.name = name }
            }
            return r
        }
    }
}

/// Cached Launch Services display names. `displayName(atPath:)` is far too
/// expensive to call for every app on every sample tick.
enum AppDisplayName {
    private static let lock = NSLock()
    private static var cache: [String: String] = [:]

    static func name(forBundlePath path: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[path] { return hit }
        let name = FileManager.default.displayName(atPath: path)
            .replacingOccurrences(of: ".app", with: "")
        cache[path] = name
        return name
    }
}

/// Usage summed per app: an app plus every helper process inside its bundle.
struct AppUsage: Identifiable {
    let bundlePath: String
    let name: String
    var cpu: Double = 0
    var memory: UInt64 = 0
    var watts: Double = 0
    var diskPerSec: Double = 0
    var pids: [pid_t] = []
    var id: String { bundlePath }

    static func group(_ rows: [ProcessRow]) -> [AppUsage] {
        var byApp: [String: AppUsage] = [:]
        for r in rows {
            guard let bundle = r.appBundlePath else { continue }
            var u = byApp[bundle] ?? AppUsage(bundlePath: bundle, name: AppDisplayName.name(forBundlePath: bundle))
            u.cpu += r.cpu
            u.memory += r.memory
            u.watts += r.watts
            u.diskPerSec += r.diskReadPerSec + r.diskWritePerSec
            u.pids.append(r.pid)
            byApp[bundle] = u
        }
        return Array(byApp.values)
    }
}
