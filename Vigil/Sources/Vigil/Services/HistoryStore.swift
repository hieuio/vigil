import Foundation
import SQLite3

enum UsageMetric: String, CaseIterable, Identifiable {
    case network, cpu, memory, energy, disk
    var id: String { rawValue }

    var title: String {
        switch self {
        case .network: return L("Network")
        case .cpu: return L("CPU")
        case .memory: return L("Memory")
        case .energy: return L("Energy")
        case .disk: return L("Disk")
        }
    }

    /// SQL aggregate. CPU and memory are averaged; the rest are totals.
    var aggregate: String {
        switch self {
        case .network: return "SUM(net)"
        case .cpu: return "AVG(cpu)"
        case .memory: return "AVG(memory)"
        case .energy: return "SUM(energy)"
        case .disk: return "SUM(disk)"
        }
    }

    func format(_ v: Double) -> String {
        switch self {
        case .network, .disk: return Format.bytes(Int64(v))
        case .cpu: return String(format: "%.1f%%", v)
        case .memory: return Format.bytes(Int64(v))
        case .energy: return String(format: "%.1f Wh", v / 3600)
        }
    }
}

enum HistoryRange: Int, CaseIterable, Identifiable {
    case hour = 3600, day = 86_400, week = 604_800, month = 2_592_000
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .hour: return L("1 hour")
        case .day: return L("24 hours")
        case .week: return L("7 days")
        case .month: return L("30 days")
        }
    }
}

struct RankedApp: Identifiable {
    let bundlePath: String
    let name: String
    let value: Double
    var id: String { bundlePath }
}

struct HistoryPoint: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

/// Per-minute usage per app, kept for 30 days in
/// ~/Library/Application Support/Vigil/history.sqlite. Never leaves the Mac.
final class HistoryStore {
    static let shared = HistoryStore()
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "vigil.history")

    struct MinuteRow { var name: String; var cpu = 0.0; var memory = 0.0; var energy = 0.0; var disk = 0.0; var net = 0.0; var samples = 0 }

    private var minute = HistoryStore.currentMinute()
    private var pending: [String: MinuteRow] = [:]

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Vigil", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard sqlite3_open(dir.appendingPathComponent("history.sqlite").path, &db) == SQLITE_OK else { return }
        exec("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS app_usage(
                minute INTEGER NOT NULL, bundle TEXT NOT NULL, name TEXT NOT NULL,
                cpu REAL, memory REAL, energy REAL, disk REAL, net REAL,
                PRIMARY KEY(minute, bundle));
            CREATE INDEX IF NOT EXISTS app_usage_bundle ON app_usage(bundle, minute);
            CREATE TABLE IF NOT EXISTS daily_system(
                day INTEGER PRIMARY KEY, net_bytes INTEGER NOT NULL DEFAULT 0,
                cpu_sum REAL NOT NULL DEFAULT 0, cpu_samples INTEGER NOT NULL DEFAULT 0);
            """)
        prune()
    }

    static func currentMinute() -> Int { Int(Date().timeIntervalSince1970) / 60 }

    /// Called every sample tick from the sampler queue.
    /// `interval` converts watts and byte rates into joules and bytes.
    func record(_ apps: [AppUsage], network: [String: UInt64], interval: TimeInterval) {
        queue.async { [self] in
            let now = Self.currentMinute()
            if now != minute { flush(); minute = now }
            for a in apps {
                var row = pending[a.bundlePath] ?? MinuteRow(name: a.name)
                row.cpu += a.cpu
                row.memory += Double(a.memory)
                row.energy += a.watts * interval
                row.disk += a.diskPerSec * interval
                row.net += Double(network[a.bundlePath] ?? 0)
                row.samples += 1
                pending[a.bundlePath] = row
            }
        }
    }

    private func flush() {
        guard !pending.isEmpty else { return }
        var stmt: OpaquePointer?
        let sql = "INSERT OR REPLACE INTO app_usage VALUES(?,?,?,?,?,?,?,?)"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        exec("BEGIN")
        for (bundle, r) in pending {
            let n = Double(max(r.samples, 1))
            sqlite3_bind_int64(stmt, 1, Int64(minute))
            sqlite3_bind_text(stmt, 2, bundle, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 3, r.name, -1, SQLITE_TRANSIENT)
            sqlite3_bind_double(stmt, 4, r.cpu / n)
            sqlite3_bind_double(stmt, 5, r.memory / n)
            sqlite3_bind_double(stmt, 6, r.energy)
            sqlite3_bind_double(stmt, 7, r.disk)
            sqlite3_bind_double(stmt, 8, r.net)
            sqlite3_step(stmt)
            sqlite3_reset(stmt)
        }
        exec("COMMIT")
        pending = [:]
    }

    func prune() {
        queue.async { [self] in
            exec("DELETE FROM app_usage WHERE minute < \(Self.currentMinute() - 30 * 24 * 60)")
            exec("DELETE FROM daily_system WHERE day < \(Self.currentDay() - 31)")
        }
    }

    // MARK: System-wide daily totals (network bytes, CPU average)

    /// Local-calendar day number, so "today" resets at local midnight.
    static func currentDay(_ date: Date = Date()) -> Int {
        let offset = TimeZone.current.secondsFromGMT(for: date)
        return (Int(date.timeIntervalSince1970) + offset) / 86_400
    }

    private var pendingNet: UInt64 = 0
    private var pendingCPU: (sum: Double, n: Int) = (0, 0)
    private var lastSystemFlush = Date()

    /// Called every tick; batched to disk every 30 s.
    func recordSystem(netBytes: UInt64, cpu: Double) {
        queue.async { [self] in
            pendingNet += netBytes
            pendingCPU.sum += cpu
            pendingCPU.n += 1
            if Date().timeIntervalSince(lastSystemFlush) >= 30 { flushSystem() }
        }
    }

    private func flushSystem() {
        lastSystemFlush = Date()
        guard pendingCPU.n > 0 || pendingNet > 0 else { return }
        exec("""
            INSERT INTO daily_system(day, net_bytes, cpu_sum, cpu_samples)
            VALUES(\(Self.currentDay()), \(pendingNet), \(pendingCPU.sum), \(pendingCPU.n))
            ON CONFLICT(day) DO UPDATE SET net_bytes = net_bytes + excluded.net_bytes,
                cpu_sum = cpu_sum + excluded.cpu_sum, cpu_samples = cpu_samples + excluded.cpu_samples
            """)
        pendingNet = 0
        pendingCPU = (0, 0)
    }

    struct SystemTotals { var netToday: UInt64 = 0; var net7d: UInt64 = 0; var net30d: UInt64 = 0; var cpuAvgToday: Double? }

    func systemTotals(completion: @escaping (SystemTotals) -> Void) {
        queue.async { [self] in
            flushSystem()
            let today = Self.currentDay()
            var t = SystemTotals()
            query("""
                SELECT COALESCE(SUM(CASE WHEN day = \(today) THEN net_bytes END), 0),
                       COALESCE(SUM(CASE WHEN day > \(today - 7) THEN net_bytes END), 0),
                       COALESCE(SUM(net_bytes), 0),
                       MAX(CASE WHEN day = \(today) AND cpu_samples > 0 THEN cpu_sum / cpu_samples END)
                FROM daily_system WHERE day > \(today - 30)
                """) { s in
                t.netToday = UInt64(sqlite3_column_int64(s, 0))
                t.net7d = UInt64(sqlite3_column_int64(s, 1))
                t.net30d = UInt64(sqlite3_column_int64(s, 2))
                if sqlite3_column_type(s, 3) != SQLITE_NULL { t.cpuAvgToday = sqlite3_column_double(s, 3) }
            }
            DispatchQueue.main.async { completion(t) }
        }
    }

    func clearAll() {
        queue.async { [self] in
            pending = [:]; pendingNet = 0; pendingCPU = (0, 0)
            exec("DELETE FROM app_usage"); exec("DELETE FROM daily_system")
        }
    }

    func topApps(by metric: UsageMetric, range: HistoryRange, limit: Int = 10,
                 completion: @escaping ([RankedApp]) -> Void) {
        queue.async { [self] in
            flush()
            let since = Self.currentMinute() - range.rawValue / 60
            let sql = """
                SELECT bundle, MAX(name), \(metric.aggregate) AS v FROM app_usage
                WHERE minute >= \(since) GROUP BY bundle ORDER BY v DESC LIMIT \(limit)
                """
            var out: [RankedApp] = []
            query(sql) { s in
                out.append(RankedApp(bundlePath: Self.text(s, 0), name: Self.text(s, 1), value: sqlite3_column_double(s, 2)))
            }
            DispatchQueue.main.async { completion(out) }
        }
    }

    /// One point per bucket so 30 days stays ~300 points.
    func series(bundle: String, metric: UsageMetric, range: HistoryRange,
                completion: @escaping ([HistoryPoint]) -> Void) {
        queue.async { [self] in
            flush()
            let since = Self.currentMinute() - range.rawValue / 60
            let bucket = max(range.rawValue / 60 / 300, 1)
            let sql = """
                SELECT (minute / \(bucket)) * \(bucket) AS b, \(metric.aggregate) FROM app_usage
                WHERE bundle = ? AND minute >= \(since) GROUP BY b ORDER BY b
                """
            var out: [HistoryPoint] = []
            query(sql, bind: [bundle]) { s in
                out.append(HistoryPoint(date: Date(timeIntervalSince1970: Double(sqlite3_column_int64(s, 0)) * 60),
                                        value: sqlite3_column_double(s, 1)))
            }
            DispatchQueue.main.async { completion(out) }
        }
    }

    // MARK: SQLite helpers

    private func exec(_ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

    private func query(_ sql: String, bind: [String] = [], row: (OpaquePointer) -> Void) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in bind.enumerated() { sqlite3_bind_text(stmt, Int32(i + 1), value, -1, SQLITE_TRANSIENT) }
        while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
    }

    private static func text(_ s: OpaquePointer, _ i: Int32) -> String {
        sqlite3_column_text(s, i).map { String(cString: $0) } ?? ""
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
