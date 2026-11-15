import Combine
import Foundation
import VigilShared

/// Owns all samplers. Samples on a background queue at the profile's interval
/// and publishes on the main thread. Expensive sources (processes, sensors)
/// only run while a page that shows them is visible, except for one cheap
/// process pass per minute that feeds the 30-day history.
///
/// Sample fields are plain properties (not `@Published`) so each tick sends a
/// single `objectWillChange` — fifteen separate publishes were freezing the UI.
final class SystemMonitor: ObservableObject {
    private(set) var cores: [CoreSample] = []
    private(set) var coreHistories: [History<Double>] = []
    private(set) var cpuHistory = History<Double>(capacity: 1800)
    private(set) var userHistory = History<Double>(capacity: 1800)
    private(set) var systemHistory = History<Double>(capacity: 1800)
    private(set) var memory = MemoryStats()
    private(set) var memoryHistory = History<Double>(capacity: 1800)
    private(set) var interfaces: [InterfaceRate] = []
    private(set) var interfaceHistories: [String: History<Double>] = [:]
    private(set) var networkHistory = History<Double>(capacity: 1800)
    private(set) var volumes: [VolumeInfo] = []
    private(set) var diskIO: [DiskIORate] = []
    private(set) var diskHistory = History<Double>(capacity: 1800)
    private(set) var diskHistories: [String: History<Double>] = [:]
    private(set) var diskHealth: [URL: DiskHealth] = [:]
    private(set) var processes: [ProcessRow] = []
    private(set) var battery: BatteryInfo?
    private(set) var power: IOReportPower.Reading?
    private(set) var powerHistory = History<Double>(capacity: 1800)
    private(set) var gpus: [GPUSampler.Reading] = []
    private(set) var gpuHistory = History<Double>(capacity: 1800)
    private(set) var aneHistory = History<Double>(capacity: 1800)
    private(set) var temperatures: [TemperatureReading] = []
    private(set) var temperatureHistory = History<Double>(capacity: 1800)
    private(set) var totals = HistoryStore.SystemTotals()
    private(set) var usingHelper = false

    @Published var profile: MonitoringProfile = MonitoringProfile(rawValue:
        UserDefaults.standard.string(forKey: "profile") ?? "") ?? .normal {
        didSet { UserDefaults.standard.set(profile.rawValue, forKey: "profile"); restart() }
    }

    /// Set by views so we only pay for what is on screen.
    var wantsProcesses = false { didSet { let v = wantsProcesses; queue.async { self.liveProcesses = v } } }
    var wantsSensors = false { didSet { let v = wantsSensors; queue.async { self.liveSensors = v } } }
    var saveHistory = UserDefaults.standard.object(forKey: "saveHistory") as? Bool ?? true {
        didSet { UserDefaults.standard.set(saveHistory, forKey: "saveHistory"); let v = saveHistory; queue.async { self.recordHistory = v } }
    }

    var coreUsage: [Double] { cores.map(\.total) }
    var totalCPU: Double { cores.isEmpty ? 0 : cores.reduce(0) { $0 + $1.total } / Double(cores.count) }
    var userCPU: Double { cores.isEmpty ? 0 : cores.reduce(0) { $0 + $1.user } / Double(cores.count) }
    var systemCPU: Double { cores.isEmpty ? 0 : cores.reduce(0) { $0 + $1.system } / Double(cores.count) }
    var threadCount: Int { processes.reduce(0) { $0 + Int($1.threads) } }
    var appUsage: [AppUsage] { AppUsage.group(processes) }
    var cpuDie: Double? { ThermalSampler.cpuDie(temperatures) }
    var diskRead: Double { diskIO.reduce(0) { $0 + $1.readPerSec } }
    var diskWrite: Double { diskIO.reduce(0) { $0 + $1.writePerSec } }

    // Accessed only on `queue`.
    private let cpu = CPUSampler()
    private let network = NetworkSampler()
    private let disks = DiskIOSampler()
    private let procs = ProcessSampler()
    private let netTop = NetTopSampler()
    private lazy var ioReport = IOReportPower()
    private lazy var thermal = ThermalSampler()
    private var liveProcesses = false
    private var liveSensors = false
    private var recordHistory = true
    private var lastHistoryPass = Date.distantPast
    private var lastHealthCheck = Date.distantPast
    private var lastTotals = Date.distantPast

    private let queue = DispatchQueue(label: "vigil.sampler", qos: .utility)
    private var timer: DispatchSourceTimer?
    /// True while a main-thread publish is outstanding; skips ticks so we never
    /// queue UI updates faster than SwiftUI can render them.
    private var pendingPublish = false

    init() { recordHistory = saveHistory }

    func start() {
        guard timer == nil else { return }
        restart()
    }

    private func restart() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: profile.interval, leeway: .milliseconds(250))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    private func tick() {
        // Skip this interval if the previous publish is still outstanding —
        // otherwise ticks stack up and the main thread never recovers.
        guard !pendingPublish else { return }
        pendingPublish = true

        let interval = profile.interval
        let coreSamples = cpu.sample()
        let mem = MemorySampler.sample()
        let net = network.sample()
        let netDelta = network.lastDelta
        let io = disks.sample()
        let vols = DiskSampler.volumes()
        let batt = BatteryInfo.current()

        // History needs process data once a minute even when nothing is on screen.
        let historyDue = recordHistory && Date().timeIntervalSince(lastHistoryPass) >= 60
        var rows: [ProcessRow]?
        var viaHelper = false
        if liveProcesses || historyDue {
            if let rootRows = HelperClient.shared.sampleProcesses() { rows = rootRows; viaHelper = true }
            else { rows = procs.sample() }
            rows = rows.map(ProcessEnricher.enrich)
        }
        if historyDue, let rows {
            lastHistoryPass = Date()
            let perPID = netTop.sample()
            var perApp: [String: UInt64] = [:]
            for r in rows { if let b = r.appBundlePath, let bytes = perPID[r.pid] { perApp[b, default: 0] += bytes } }
            // Record as if the minute's usage equalled this sample, when sampling only once a minute.
            HistoryStore.shared.record(AppUsage.group(rows), network: perApp,
                                       interval: liveProcesses ? interval : 60)
        } else if recordHistory, liveProcesses, let rows {
            HistoryStore.shared.record(AppUsage.group(rows), network: [:], interval: interval)
        }
        let avgCPU = coreSamples.isEmpty ? 0 : coreSamples.reduce(0) { $0 + $1.total } / Double(coreSamples.count)
        if recordHistory { HistoryStore.shared.recordSystem(netBytes: netDelta, cpu: avgCPU) }

        let pw = ioReport.sample()   // cheap; keeps Summary's power reading live
        let gpu = GPUSampler.sample()
        let temps = liveSensors || profile == .diagnostic ? thermal.sample() : nil

        var health: [URL: DiskHealth]?
        if Date().timeIntervalSince(lastHealthCheck) > 600 {
            lastHealthCheck = Date()
            health = Dictionary(vols.compactMap { v in DiskHealthSampler.health(forVolume: v.url).map { (v.url, $0) } },
                                uniquingKeysWith: { a, _ in a })
        }
        let totalsDue = Date().timeIntervalSince(lastTotals) >= 30
        if totalsDue { lastTotals = Date() }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer { self.queue.async { self.pendingPublish = false } }

            self.objectWillChange.send()
            self.cores = coreSamples
            if self.coreHistories.count != coreSamples.count {
                self.coreHistories = coreSamples.map { _ in History<Double>(capacity: 1800) }
            }
            for (i, c) in coreSamples.enumerated() { self.coreHistories[i].append(c.total) }
            self.cpuHistory.append(self.totalCPU)
            self.userHistory.append(self.userCPU)
            self.systemHistory.append(self.systemCPU)
            self.memory = mem
            self.memoryHistory.append(mem.fraction)
            self.interfaces = net
            for i in net {
                self.interfaceHistories[i.name, default: History<Double>(capacity: 1800)]
                    .append(i.bytesInPerSec + i.bytesOutPerSec)
            }
            self.networkHistory.append(net.reduce(0) { $0 + $1.bytesInPerSec + $1.bytesOutPerSec })
            self.diskIO = io
            for d in io {
                self.diskHistories[d.name, default: History<Double>(capacity: 1800)]
                    .append(d.readPerSec + d.writePerSec)
            }
            self.diskHistory.append(io.reduce(0) { $0 + $1.readPerSec + $1.writePerSec })
            self.volumes = vols
            self.battery = batt
            self.gpus = gpu
            self.gpuHistory.append(gpu.compactMap(\.utilization).max() ?? 0)
            if let pw { self.power = pw; self.powerHistory.append(pw.package); self.aneHistory.append(pw.ane) }
            if let temps {
                self.temperatures = temps
                if let die = ThermalSampler.cpuDie(temps) { self.temperatureHistory.append(die) }
            }
            if let health { self.diskHealth = health }
            if let rows, self.wantsProcesses || self.processes.isEmpty { self.processes = rows; self.usingHelper = viaHelper }
            if totalsDue {
                HistoryStore.shared.systemTotals { [weak self] t in
                    guard let self else { return }
                    self.objectWillChange.send()
                    self.totals = t
                }
            }
        }
    }

    /// Number of samples that covers a chart window at the current profile.
    func sampleCount(for window: ChartWindow) -> Int {
        Int(Double(window.rawValue * 60) / profile.interval)
    }

    /// Average and peak of a history over the last `seconds`.
    func stats(_ h: History<Double>, seconds: Double) -> (avg: Double, peak: Double) {
        let slice = h.last(max(Int(seconds / profile.interval), 1))
        guard !slice.isEmpty else { return (0, 0) }
        return (slice.reduce(0, +) / Double(slice.count), slice.max() ?? 0)
    }
}
