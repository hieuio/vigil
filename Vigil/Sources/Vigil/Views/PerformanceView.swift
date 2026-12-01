import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers
import VigilShared

/// Performance, laid out like the reference app: a grouped device list (Compute,
/// Storage, Network & power) where every row carries a live value and a
/// sparkline in its metric colour; the selected device's detail on the right.
struct PerformanceView: View {
    @EnvironmentObject var monitor: SystemMonitor
    @ObservedObject private var nav = Navigator.shared
    @State private var device: Device = .cpu
    @State private var window: ChartWindow = .five

    enum Device: Hashable {
        case cpu, memory, gpu, neuralEngine, disk(String), interface(String), power, thermals, battery
    }

    private let hw = HardwareInfo.current

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: L("Performance"),
                       subtitle: "\(hw.chip) · \(monitor.diskIO.count + monitor.gpus.count + monitor.interfaces.count + 4) devices")
                .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 12)

            HSplitView {
                deviceList
                    .tileSurface()
                    .padding(.leading, 24).padding(.trailing, 8).padding(.bottom, 16)
                    .frame(minWidth: 270, idealWidth: 300, maxWidth: 340)
                // Its own ScrollView, so the detail column scrolls independently (PERF-1).
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.gap) { detail }
                        .padding(24)
                        .frame(maxWidth: 1100, alignment: .leading)
                }
                .frame(minWidth: 520)
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Chart window", selection: $window) {
                    ForEach(ChartWindow.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("How much history the charts show")
            }
        }
        .aiContext(.performance) { AISnapshot.performance(monitor, focus: String(describing: device)) }
        .onAppear {
            if nav.focusVolume != nil, let d = monitor.diskIO.first { device = .disk(d.name) }
            nav.focusVolume = nil
        }
    }

    private var n: Int { monitor.sampleCount(for: window) }
    private var short: Int { max(n / 5, 20) }   // sparkline length in the list

    // MARK: Device list

    private var deviceList: some View {
        List(selection: $device) {
            Section("Compute") {
                deviceRow(L("CPU"), hw.chip.isEmpty ? "\(hw.logicalCores) CPUs" : "\(hw.chip) · \(hw.logicalCores) CPUs",
                          Format.percent(monitor.totalCPU), .cpu, monitor.cpuHistory, max: 1, tag: .cpu)
                deviceRow(L("Memory"), "\(Format.bytes(monitor.memory.used)) / \(Format.bytes(monitor.memory.total))",
                          Format.percent(monitor.memory.fraction), .memory, monitor.memoryHistory, max: 1, tag: .memory)
                ForEach(Array(monitor.gpus.enumerated()), id: \.offset) { i, g in
                    deviceRow("GPU \(i)", [g.name, g.cores.map { "\($0) cores" }].compactMap { $0 }.joined(separator: " · "),
                              g.utilization.map(Format.percent) ?? "—", .gpu, monitor.gpuHistory, max: 1, tag: .gpu)
                }
                if hw.isAppleSilicon {
                    deviceRow("NPU 0", "Apple Neural Engine", Format.watts(monitor.power?.ane), .power, monitor.aneHistory,
                              tag: .neuralEngine)
                }
            }
            Section("Storage") {
                ForEach(Array(monitor.diskIO.enumerated()), id: \.element.id) { i, d in
                    deviceRow("Disk \(i)", d.model,
                              "R \(Format.rate(d.readPerSec))  W \(Format.rate(d.writePerSec))", .disk,
                              monitor.diskHistories[d.name] ?? History(capacity: 1),
                              compactValue: Format.rate(d.readPerSec + d.writePerSec),
                              tag: .disk(d.name))
                }
            }
            Section("Network & power") {
                ForEach(monitor.interfaces) { i in
                    deviceRow(i.title, "↓ \(Format.rate(i.bytesInPerSec))  ↑ \(Format.rate(i.bytesOutPerSec))",
                              nil, .network, monitor.interfaceHistories[i.name] ?? History(capacity: 1),
                              tag: .interface(i.name))
                }
                deviceRow(L("Power"), "Thermals \(thermalPressure)", Format.watts(monitor.power?.package),
                          .power, monitor.powerHistory, tag: .power)
                deviceRow(L("Thermals"), "Thermal pressure \(thermalPressure)", Format.temperature(monitor.cpuDie),
                          .temperature, monitor.temperatureHistory, tag: .thermals)
                if let b = monitor.battery {
                    deviceRow(L("Battery"), b.isCharging ? "Charging" : b.onAC ? "On power adapter" : "On battery",
                              "\(b.percent)%", .power, History(capacity: 1), tag: .battery)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .accentColor(Theme.brand)
    }

    /// `compactValue` replaces `value` when the full string doesn't fit the row
    /// (e.g. combined disk throughput instead of separate read/write rates).
    private func deviceRow(_ title: String, _ subtitle: String, _ value: String?, _ metric: Theme.Metric,
                           _ history: History<Double>, max: Double? = nil, compactValue: String? = nil,
                           tag: Device) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.callout.weight(.semibold)).lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 4)
                    if let value {
                        ViewThatFits(in: .horizontal) {
                            Text(value).lineLimit(1).fixedSize()
                            if let compactValue { Text(compactValue).lineLimit(1).fixedSize() }
                            Text(compactValue ?? value).lineLimit(1)
                        }
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.inkSecondary)
                    }
                }
                Text(subtitle).font(.caption).foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            MiniSpark(values: Array(history.last(short)), maxValue: max, color: metric.color)
                .frame(width: 54, height: 24)
        }
        .padding(.vertical, 2)
        .tag(tag)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(device == tag ? Theme.brand.opacity(0.14) : Color.clear)
                .padding(.horizontal, 6)
        )
        .accessibilityElement(children: .combine)
    }

    private var thermalPressure: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "—"
        }
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        switch device {
        case .cpu: cpuDetail
        case .memory:
            header(L("Memory"), "\(Format.bytes(monitor.memory.total)) · pressure \(monitor.memory.pressure.rawValue.lowercased())",
                   stats: [("App", Format.bytes(monitor.memory.app)), ("Wired", Format.bytes(monitor.memory.wired)),
                           ("Compressed", Format.bytes(monitor.memory.compressed)), ("Swap", Format.bytes(monitor.memory.swapUsed))],
                   headline: ("Used", Format.bytes(monitor.memory.used)), metric: .memory)
            chartPanel(monitor.memoryHistory, .memory, max: 1)
            AppUseTable(title: "Memory use by app", rows: monitor.processes, value: { Double($0.memory) },
                        format: { Format.bytes(Int64($0)) }, color: Theme.Metric.memory.color)
        case .gpu:
            let g = monitor.gpus.first
            header("GPU", [g?.name, g?.cores.map { "\($0) cores" }].compactMap { $0 }.joined(separator: " · "),
                   stats: [("Memory", g?.memoryInUse.map { Format.bytes($0) } ?? "—"), ("Power", Format.watts(monitor.power?.gpu))],
                   headline: ("Utilization", g?.utilization.map(Format.percent) ?? "—"), metric: .gpu)
            chartPanel(monitor.gpuHistory, .gpu, max: 1)
            Text("macOS doesn't report GPU time per app, so apps are ranked by energy.")
                .font(.caption).foregroundStyle(Theme.inkSecondary)
            AppUseTable(title: "Energy use by app", rows: monitor.processes, value: { $0.watts },
                        format: { Format.watts($0) }, color: Theme.Metric.power.color)
        case .neuralEngine:
            header("Neural Engine", "Apple Neural Engine", stats: [],
                   headline: ("Power", Format.watts(monitor.power?.ane)), metric: .power)
            chartPanel(monitor.aneHistory, .power, format: { Format.watts($0) })
            Text("macOS reports Neural Engine activity as power, not as a percentage.")
                .font(.caption).foregroundStyle(Theme.inkSecondary)
        case .disk(let bsd):
            let d = monitor.diskIO.first { $0.name == bsd }
            header("Disk", [d?.model, bsd].compactMap { $0 }.joined(separator: " · "),
                   stats: [("Read", Format.rate(d?.readPerSec ?? 0)), ("Write", Format.rate(d?.writePerSec ?? 0))],
                   headline: nil, metric: .disk)
            chartPanel(monitor.diskHistories[bsd] ?? History(capacity: 1), .disk, format: Format.rate)
            volumesPanel
            AppUseTable(title: "Disk use by app", rows: monitor.processes,
                        value: { $0.diskReadPerSec + $0.diskWritePerSec }, format: Format.rate, color: Theme.Metric.disk.color)
        case .interface(let name):
            let i = monitor.interfaces.first { $0.name == name }
            header(i?.displayName ?? name, [name, i?.address].compactMap { $0 }.joined(separator: " · "),
                   stats: [("Download", Format.rate(i?.bytesInPerSec ?? 0)), ("Upload", Format.rate(i?.bytesOutPerSec ?? 0))],
                   headline: nil, metric: .network)
            chartPanel(monitor.interfaceHistories[name] ?? History(capacity: 1), .network, format: Format.rate)
            figures([("Today", Format.bytes(monitor.totals.netToday)), ("Last 7 days", Format.bytes(monitor.totals.net7d)),
                     ("Last 30 days", Format.bytes(monitor.totals.net30d))], note: "All interfaces")
        case .power:
            header(L("Power"), "Package · thermals \(thermalPressure)", stats: [],
                   headline: ("Total", Format.watts(monitor.power?.package)), metric: .power)
            chartPanel(monitor.powerHistory, .power, format: { Format.watts($0) })
            if let p = monitor.power {
                BreakdownBar(parts: [.init(name: "CPU", value: p.cpu), .init(name: "GPU", value: p.gpu),
                                     .init(name: "Neural Engine", value: p.ane), .init(name: "Memory", value: p.dram)],
                             format: { Format.watts($0) })
                    .padding(Theme.tilePadding).tileSurface()
            } else {
                Text("Power readings are only available on Apple silicon.").font(.caption).foregroundStyle(Theme.inkSecondary)
            }
            AppUseTable(title: "Energy use by app", rows: monitor.processes, value: { $0.watts },
                        format: { Format.watts($0) }, color: Theme.Metric.power.color)
        case .thermals:
            header(L("Thermals"), "Thermal pressure \(thermalPressure)", stats: [],
                   headline: ("CPU die", Format.temperature(monitor.cpuDie)), metric: .temperature)
            chartPanel(monitor.temperatureHistory, .temperature, format: { Format.temperature($0) }, filled: true)
            sensorList
        case .battery:
            if let b = monitor.battery {
                header(L("Battery"), b.isCharging ? "Charging" : b.onAC ? "On power adapter" : "On battery",
                       stats: [], headline: ("Charge", "\(b.percent)%"), metric: .power)
            }
            AppUseTable(title: "Energy use by app", rows: monitor.processes, value: { $0.watts },
                        format: { Format.watts($0) }, color: Theme.Metric.power.color)
        }
    }

    // MARK: CPU

    @ViewBuilder private var cpuDetail: some View {
        // Only show the P/E split when there are efficiency cores; "4 performance +
        // 0 efficiency" (Intel, VMs) adds nothing and pushed the header into truncation.
        let split = hw.performanceCores.flatMap { p in
            (hw.efficiencyCores ?? 0) > 0 ? "\(p)P + \(hw.efficiencyCores ?? 0)E" : nil
        }
        let spec = [hw.chip, "\(hw.logicalCores) logical CPUs", split]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        header(L("CPU"), spec,
               stats: [("User", Format.percent1(monitor.userCPU)), ("System", Format.percent1(monitor.systemCPU))],
               headline: ("Utilization", Format.percent1(monitor.totalCPU)), metric: .cpu)

        VStack(alignment: .leading, spacing: 10) {
            UserSystemChart(user: Array(monitor.userHistory.last(n)), system: Array(monitor.systemHistory.last(n)),
                            interval: monitor.profile.interval)
                .frame(height: 220)
        }
        .padding(Theme.tilePadding).tileSurface()

        VStack(alignment: .leading, spacing: 16) {
            Text("Core utilization").font(.headline)
            if let p = hw.performanceCores, let e = hw.efficiencyCores, p + e == monitor.cores.count {
                // Apple silicon lists efficiency cores first (cpu0…), then performance cores.
                coreGroup("Performance cores", Array(e..<(e + p)))
                coreGroup("Efficiency cores", Array(0..<e))
            } else {
                coreGroup("Cores", Array(monitor.cores.indices))
            }
        }
        .padding(Theme.tilePadding).tileSurface()

        AppUseTable(title: "CPU use by app", rows: monitor.processes, value: { $0.cpu },
                    format: { String(format: "%.1f%%", $0) }, color: Theme.Metric.cpu.color, barMax: 100)
    }

    private func coreGroup(_ title: String, _ indices: [Int]) -> some View {
        let valid = indices.filter { $0 < monitor.cores.count }
        let avg = valid.isEmpty ? 0 : valid.reduce(0) { $0 + monitor.cores[$1].total } / Double(valid.count)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title).font(.callout.weight(.semibold))
                Text("\(valid.count) cores · \(Format.percent(avg))").font(.caption).foregroundStyle(Theme.inkSecondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                ForEach(valid.sorted { monitor.cores[$0].total > monitor.cores[$1].total }, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Core \(i)").font(.caption).foregroundStyle(Theme.inkSecondary)
                            Spacer()
                            Text(Format.percent(monitor.cores[i].total)).font(.caption.weight(.semibold).monospacedDigit())
                        }
                        MiniSpark(values: i < monitor.coreHistories.count ? Array(monitor.coreHistories[i].last(short * 2)) : [],
                                  maxValue: 1, color: Theme.Metric.cpu.color, filled: true)
                            .frame(height: 30)
                    }
                    .padding(10)
                    .tileSurface()
                }
            }
        }
    }

    // MARK: Shared detail pieces

    /// Title + spec line, small stats, and one large headline figure in the metric colour.
    private func header(_ title: String, _ spec: String, stats: [(String, String)],
                        headline: (String, String)?, metric: Theme.Metric) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 22, weight: .bold)).layoutPriority(1)
                Text(spec).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle)
            }
            HStack(alignment: .lastTextBaseline, spacing: 28) {
                ForEach(stats, id: \.0) { k, v in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(k).font(.caption).foregroundStyle(Theme.inkSecondary)
                        Text(v).font(.title3.weight(.semibold).monospacedDigit())
                    }
                }
                if let h = headline {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.0).font(.caption).foregroundStyle(Theme.inkSecondary)
                        Text(h.1).font(.system(size: 30, weight: .semibold).monospacedDigit()).foregroundStyle(metric.color)
                    }
                }
            }
        }
    }

    private func chartPanel(_ h: History<Double>, _ metric: Theme.Metric, max: Double? = nil,
                            format: @escaping (Double) -> String = { String(format: "%.0f%%", $0 * 100) },
                            filled: Bool = false) -> some View {
        Sparkline(values: Array(h.last(n)), maxValue: max, interval: monitor.profile.interval, format: format,
                  showsAxis: true, color: metric.color, fillOpacity: filled ? 0.3 : 0.1)
            .frame(height: 220)
            .padding(Theme.tilePadding).tileSurface()
    }

    private func figures(_ rows: [(String, String)], note: String) -> some View {
        HStack(spacing: 28) {
            ForEach(rows, id: \.0) { k, v in
                VStack(alignment: .leading, spacing: 2) {
                    Text(k).font(.caption).foregroundStyle(Theme.inkSecondary)
                    Text(v).font(.title3.weight(.semibold).monospacedDigit())
                }
            }
            Spacer()
            Text(note).font(.caption).foregroundStyle(Theme.inkMuted)
        }
        .padding(Theme.tilePadding).tileSurface()
    }

    private var volumesPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Volumes").font(.headline)
            ForEach(monitor.volumes) { v in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(v.name).fontWeight(.medium)
                        if let h = monitor.diskHealth[v.url] {
                            Text("SMART \(h.smartStatus)").font(.caption)
                                .foregroundStyle(h.smartStatus == "Verified" ? Theme.brand : Theme.Status.critical.color)
                        }
                        Spacer()
                        Text("\(Format.bytes(v.available)) available of \(Format.bytes(v.total))")
                            .font(.caption.monospacedDigit()).foregroundStyle(Theme.inkSecondary)
                    }
                    UsageBar(fraction: v.fraction)
                }
            }
        }
        .padding(Theme.tilePadding).tileSurface()
    }

    private var sensorList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sensors").font(.headline)
            if monitor.temperatures.isEmpty {
                EmptyState(icon: "thermometer.medium.slash", title: "No sensors found",
                           message: "This Mac doesn't expose temperature sensors Vigil can read.")
                    .frame(height: 140)
            }
            ForEach(monitor.temperatures) { t in
                let status = Theme.Status.forTemperature(t.celsius)
                HStack {
                    Text(t.name)
                    Spacer()
                    if status != .good { StatusBadge(status: status) }
                    Text(Format.temperature(t.celsius)).monospacedDigit().frame(width: 80, alignment: .trailing)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(Theme.tilePadding).tileSurface()
    }
}

// MARK: - Components used by Performance

/// Tiny axis-less sparkline for list rows and core tiles (no hover; the detail chart has that).
struct MiniSpark: View {
    let values: [Double]
    var maxValue: Double? = nil
    var color: Color
    var filled = false

    var body: some View {
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                if filled {
                    AreaMark(x: .value("i", i), y: .value("v", v)).foregroundStyle(color.opacity(0.25))
                }
                LineMark(x: .value("i", i), y: .value("v", v))
                    .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 1.5))
            }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
        .chartXScale(domain: 0...max(values.count - 1, 1))
        .chartYScale(domain: 0...max(maxValue ?? (values.max() ?? 1) * 1.15, 0.0001))
        .accessibilityHidden(true)
    }
}

/// CPU history as two series, User and System, on one 0–100% axis, with a legend
/// (two series → legend always present) and a hover tooltip.
struct UserSystemChart: View {
    let user: [Double]
    let system: [Double]
    var interval: Double

    @State private var hover: Int?
    @State private var hoverY: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                legend("User", Theme.Metric.user.color)
                legend("System", Theme.Metric.system.color)
                Spacer()
            }
            Chart {
                ForEach(Array(user.enumerated()), id: \.offset) { i, v in
                    LineMark(x: .value("Sample", i), y: .value("Percent", v), series: .value("Series", "User"))
                        .foregroundStyle(Theme.Metric.user.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                ForEach(Array(system.enumerated()), id: \.offset) { i, v in
                    LineMark(x: .value("Sample", i), y: .value("Percent", v), series: .value("Series", "System"))
                        .foregroundStyle(Theme.Metric.system.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if let h = hover, user.indices.contains(h) {
                    RuleMark(x: .value("Sample", h)).foregroundStyle(Theme.baseline)
                }
            }
            .chartXScale(domain: 0...max(user.count - 1, 1))
            .chartYScale(domain: 0...1)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: [0, 0.25, 0.5, 0.75, 1]) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Theme.gridline)
                    AxisValueLabel { if let d = v.as(Double.self) { Text("\(Int(d * 100))%").font(.caption2) } }
                }
            }
            .chartLegend(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    let plot = geo[proxy.plotAreaFrame]
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case .active(let loc) = phase,
                                   let i: Int = proxy.value(atX: loc.x - plot.origin.x) {
                                    hover = min(max(i, 0), max(user.count - 1, 0))
                                    hoverY = loc.y
                                } else { hover = nil }
                            }
                        // Drawn inside the plot, below the cursor, so it never covers the
                        // legend row above the chart (an `.annotation(position: .top)` did).
                        if let h = hover, user.indices.contains(h), let x = proxy.position(forX: h) {
                            tooltip(h)
                                .fixedSize()
                                .position(x: min(max(plot.minX + x, plot.minX + Self.tipSize.width / 2),
                                                 plot.maxX - Self.tipSize.width / 2),
                                          y: min(max(hoverY + 14 + Self.tipSize.height / 2,
                                                     plot.minY + Self.tipSize.height / 2),
                                                 plot.maxY - Self.tipSize.height / 2))
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("CPU history, user and system")
        .accessibilityValue("User \(Format.percent1(user.last ?? 0)), system \(Format.percent1(system.last ?? 0))")
    }

    /// Approximate tooltip footprint, used to keep it inside the plot area.
    private static let tipSize = CGSize(width: 120, height: 44)

    private func tooltip(_ h: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("User \(Format.percent1(user[h]))")
            if system.indices.contains(h) { Text("System \(Format.percent1(system[h]))") }
        }
        .font(.caption.monospacedDigit())
        .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
    }

    private func legend(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1).fill(c).frame(width: 12, height: 3)
            Text(t).font(.caption).foregroundStyle(Theme.inkSecondary)
        }
    }
}

/// "CPU use by app": apps with their helper processes rolled up, the top ten,
/// then everything else as one "Other processes" row.
struct AppUseTable: View {
    let title: String
    let rows: [ProcessRow]
    let value: (ProcessRow) -> Double
    let format: (Double) -> String
    var color: Color
    /// Bar scale; nil = relative to the top row.
    var barMax: Double? = nil

    @ObservedObject private var nav = Navigator.shared

    private struct AppGroup: Identifiable {
        let key: String
        let name: String
        let icon: NSImage
        var processes = 0
        var value = 0.0
        var threads = 0
        var cpuTime = 0.0
        var id: String { key }
    }

    private var groups: (top: [AppGroup], other: AppGroup?) {
        var byKey: [String: AppGroup] = [:]
        for r in rows {
            let key = r.appBundlePath ?? "pid:\(r.name)"
            var g = byKey[key] ?? AppGroup(
                key: key,
                name: r.appBundlePath.map(AppDisplayName.name(forBundlePath:)) ?? r.name,
                icon: r.appBundlePath.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .unixExecutable))
            g.processes += 1
            g.value += value(r)
            g.threads += Int(r.threads)
            g.cpuTime += r.cpuTimeSeconds
            byKey[key] = g
        }
        let sorted = byKey.values.sorted { $0.value > $1.value }
        let top = Array(sorted.prefix(10))
        let rest = sorted.dropFirst(10)
        guard !rest.isEmpty else { return (top, nil) }
        var other = AppGroup(key: "other", name: "Other processes", icon: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil) ?? NSImage())
        for g in rest { other.processes += g.processes; other.value += g.value; other.threads += g.threads; other.cpuTime += g.cpuTime }
        return (top, other)
    }

    var body: some View {
        let (top, other) = groups
        let scale = barMax ?? max(top.first?.value ?? 1, 0.0001)
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            HStack {
                Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                Text("Value").frame(width: 200, alignment: .leading)
                Text("Threads").frame(width: 70, alignment: .trailing)
                Text("CPU time").frame(width: 100, alignment: .trailing)
            }
            .font(.caption).foregroundStyle(Theme.inkMuted)
            Divider()
            ForEach(top + (other.map { [$0] } ?? [])) { g in
                Button {
                    if g.key.hasSuffix(".app") { nav.showDetails(forBundlePath: g.key) }
                } label: {
                    HStack {
                        HStack(spacing: 8) {
                            Image(nsImage: g.icon).resizable().frame(width: 18, height: 18)
                            Text(g.name).lineLimit(1)
                            Text("\(g.processes) process\(g.processes == 1 ? "" : "es")").font(.caption).foregroundStyle(Theme.inkSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 8) {
                            Text(format(g.value)).monospacedDigit().frame(width: 72, alignment: .trailing)
                            BarTrack(fraction: g.value / scale, color: color)
                        }
                        .frame(width: 200)
                        Text("\(g.threads)").monospacedDigit().frame(width: 70, alignment: .trailing)
                        Text(Format.cpuTime(g.cpuTime)).monospacedDigit().frame(width: 100, alignment: .trailing)
                    }
                    .font(.callout)
                    .padding(.vertical, 4).padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowButtonStyle())
            }
        }
        .padding(Theme.tilePadding).tileSurface()
    }
}
