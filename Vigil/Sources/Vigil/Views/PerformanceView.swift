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
                       subtitle: hw.chip.isEmpty ? "Temperature \(ThermalWords.current)" : "\(hw.chip) · Temperature \(ThermalWords.current)",
                       page: .performance)
                .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 12)

            HSplitView {
                deviceList
                    .tileSurface()
                    .glassAppear(2)
                    .padding(.leading, 24).padding(.trailing, 8).padding(.bottom, 16)
                    .frame(minWidth: 270, idealWidth: 300, maxWidth: 340)
                // Fits the window: no scrolling (see "Detail" below).
                fittedDetail
                    .padding(24)
                    .frame(maxWidth: 1100, maxHeight: .infinity, alignment: .topLeading)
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
                deviceRow(L("Power"), "Power the chip draws", Format.watts(monitor.power?.package),
                          .power, monitor.powerHistory, tag: .power)
                deviceRow(L("Thermals"), "Running \(ThermalWords.current)", Format.temperature(monitor.cpuDie),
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


    // MARK: Detail
    //
    // The detail column fits the window instead of scrolling. Every device is built
    // from the same four parts: a header, the history chart, one side panel (cores,
    // volumes, sensors…), and a "top apps" table. The layout picks how to show them:
    //
    //   roomy  →  header / [chart | side] / table (as many rows as fit)
    //   narrow →  header / chart with a History ⇄ side switch / table
    //   short  →  header / one panel with History ⇄ side ⇄ Top apps
    //
    // Nothing is dropped in the smaller layouts; it moves behind a chip.

    private struct DetailParts {
        var header: AnyView
        var chart: AnyView?
        var side: AnyView?
        var sideTitle = ""
        var table: ((Int) -> AnyView)?
    }

    enum DetailPane: Hashable { case history, side, apps }
    @State private var pane: DetailPane = .history

    private var fittedDetail: some View {
        let parts = detailParts
        return GeometryReader { geo in
            let headerH: CGFloat = 92
            let avail = geo.size.height - headerH - Theme.gap
            let tableMin: CGFloat = 116 + 3 * 30          // chrome + 3 rows
            let topMin: CGFloat = 170
            let hasTop = parts.chart != nil || parts.side != nil
            let wide = geo.size.width >= 820 || parts.chart == nil || parts.side == nil
            let cramped = parts.table != nil && hasTop && avail < topMin + tableMin + Theme.gap

            VStack(alignment: .leading, spacing: Theme.gap) {
                parts.header.frame(height: headerH, alignment: .topLeading)
                if cramped {
                    switcher(parts, panes: [.history, .side, .apps].filter { has($0, parts) },
                             tableRows: max(3, Int((avail - 116 - 40) / 30)))
                } else {
                    let topH = parts.table == nil ? avail : hasTop ? max(topMin, avail * 0.5) : 0
                    let tableH = max(0, avail - topH - (hasTop ? Theme.gap : 0))
                    if hasTop {
                        Group {
                            if wide {
                                HStack(spacing: Theme.gap) {
                                    if let c = parts.chart { c.frame(maxWidth: .infinity, maxHeight: .infinity) }
                                    if let s = parts.side {
                                        s.frame(width: parts.chart == nil ? nil : 300)
                                            .frame(maxWidth: parts.chart == nil ? .infinity : 300, maxHeight: .infinity)
                                    }
                                }
                            } else {
                                switcher(parts, panes: [.history, .side], tableRows: 0)
                            }
                        }
                        .frame(height: topH)
                    }
                    if let t = parts.table {
                        t(max(3, min(12, Int((tableH - 116) / 30)))).frame(height: tableH, alignment: .top)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: device) { _ in pane = .history }
    }

    private func has(_ p: DetailPane, _ parts: DetailParts) -> Bool {
        switch p {
        case .history: return parts.chart != nil
        case .side: return parts.side != nil
        case .apps: return parts.table != nil
        }
    }

    /// One panel with chips to flip between the parts that didn't fit side by side.
    @ViewBuilder
    private func switcher(_ parts: DetailParts, panes: [DetailPane], tableRows: Int) -> some View {
        let shown = panes.contains(pane) ? pane : (panes.first ?? .history)
        VStack(alignment: .leading, spacing: 10) {
            ChipPicker(items: panes.map { p in
                (p, p == .history ? "History" : p == .side ? parts.sideTitle : "Top apps")
            }, selection: $pane)
            .fixedSize()
            Group {
                switch shown {
                case .history: parts.chart
                case .side: parts.side
                case .apps: parts.table?(tableRows)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .id(shown)
            .transition(.opacity)
        }
        .animation(.easeOut(duration: 0.18), value: shown)
    }

    private func table(_ title: String, value: @escaping (ProcessRow) -> Double, format: @escaping (Double) -> String,
                       color: Color, barMax: Double? = nil) -> (Int) -> AnyView {
        let rows = monitor.processes
        return { limit in
            AnyView(AppUseTable(title: title, rows: rows, value: value, format: format,
                                color: color, barMax: barMax, limit: limit))
        }
    }

    private var detailParts: DetailParts {
        switch device {
        case .cpu:
            let split = hw.performanceCores.flatMap { p in
                (hw.efficiencyCores ?? 0) > 0 ? "\(p)P + \(hw.efficiencyCores ?? 0)E" : nil
            }
            let spec = [hw.chip, "\(hw.logicalCores) logical CPUs", split]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return DetailParts(
                header: AnyView(header(L("CPU"), spec,
                    stats: [("User", Format.percent1(monitor.userCPU)), ("System", Format.percent1(monitor.systemCPU))],
                    headline: ("Utilization", Format.percent1(monitor.totalCPU)), metric: .cpu)),
                chart: AnyView(
                    UserSystemChart(user: Array(monitor.userHistory.last(n)), system: Array(monitor.systemHistory.last(n)),
                                    interval: monitor.profile.interval)
                        .frame(maxHeight: .infinity)
                        .padding(Theme.tilePadding).tileSurface()),
                side: AnyView(coresPanel), sideTitle: "Cores",
                table: table("CPU use by app", value: { $0.cpu }, format: { String(format: "%.1f%%", $0) },
                             color: Theme.Metric.cpu.color, barMax: 100))
        case .memory:
            let m = monitor.memory
            return DetailParts(
                header: AnyView(header(L("Memory"), "\(Format.bytes(m.total)) · pressure \(m.pressure.rawValue.lowercased())",
                    stats: [("App", Format.bytes(m.app)), ("Wired", Format.bytes(m.wired)),
                            ("Compressed", Format.bytes(m.compressed)), ("Swap", Format.bytes(m.swapUsed))],
                    headline: ("Used", Format.bytes(m.used)), metric: .memory)),
                chart: AnyView(chartPanel(monitor.memoryHistory, .memory, max: 1)),
                side: AnyView(sidePanel("What's using memory") {
                    BreakdownBar(parts: [.init(name: "App", value: Double(m.app)), .init(name: "Wired", value: Double(m.wired)),
                                         .init(name: "Compressed", value: Double(m.compressed)),
                                         .init(name: "Free", value: Double(m.total > m.used ? m.total - m.used : 0))],
                                 format: { Format.bytes(Int64($0)) })
                    Text("Wired memory can't be moved to disk. Compressed memory is squeezed to make room; a lot of it means your Mac is short on memory.")
                        .font(.caption).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                }), sideTitle: "Breakdown",
                table: table("Memory use by app", value: { Double($0.memory) }, format: { Format.bytes(Int64($0)) },
                             color: Theme.Metric.memory.color))
        case .gpu:
            let g = monitor.gpus.first
            return DetailParts(
                header: AnyView(header("GPU", [g?.name, g?.cores.map { "\($0) cores" }].compactMap { $0 }.joined(separator: " · "),
                    stats: [("Memory", g?.memoryInUse.map { Format.bytes($0) } ?? "—"), ("Power", Format.watts(monitor.power?.gpu))],
                    headline: ("Utilization", g?.utilization.map(Format.percent) ?? "—"), metric: .gpu)),
                chart: AnyView(chartPanel(monitor.gpuHistory, .gpu, max: 1)),
                table: table("Energy use by app · macOS doesn't report GPU time per app",
                             value: { $0.watts }, format: { Format.watts($0) }, color: Theme.Metric.power.color))
        case .neuralEngine:
            return DetailParts(
                header: AnyView(header("Neural Engine", "Reported as power, not a percentage", stats: [],
                    headline: ("Power", Format.watts(monitor.power?.ane)), metric: .power)),
                chart: AnyView(chartPanel(monitor.aneHistory, .power, format: { Format.watts($0) })))
        case .disk(let bsd):
            let d = monitor.diskIO.first { $0.name == bsd }
            return DetailParts(
                header: AnyView(header("Disk", [d?.model, bsd].compactMap { $0 }.joined(separator: " · "),
                    stats: [("Read", Format.rate(d?.readPerSec ?? 0)), ("Write", Format.rate(d?.writePerSec ?? 0))],
                    headline: nil, metric: .disk)),
                chart: AnyView(chartPanel(monitor.diskHistories[bsd] ?? History(capacity: 1), .disk, format: Format.rate)),
                side: AnyView(volumesPanel), sideTitle: "Volumes",
                table: table("Disk use by app", value: { $0.diskReadPerSec + $0.diskWritePerSec },
                             format: Format.rate, color: Theme.Metric.disk.color))
        case .interface(let name):
            let i = monitor.interfaces.first { $0.name == name }
            return DetailParts(
                header: AnyView(header(i?.displayName ?? name, [name, i?.address].compactMap { $0 }.joined(separator: " · "),
                    stats: [("Download", Format.rate(i?.bytesInPerSec ?? 0)), ("Upload", Format.rate(i?.bytesOutPerSec ?? 0))],
                    headline: nil, metric: .network)),
                chart: AnyView(chartPanel(monitor.interfaceHistories[name] ?? History(capacity: 1), .network, format: Format.rate)),
                side: AnyView(sidePanel("Data used · all interfaces") {
                    ForEach([("Today", monitor.totals.netToday), ("Last 7 days", monitor.totals.net7d),
                             ("Last 30 days", monitor.totals.net30d)], id: \.0) { k, v in
                        HStack {
                            Text(k).foregroundStyle(Theme.inkSecondary)
                            Spacer()
                            Text(Format.bytes(v)).font(.title3.weight(.semibold).monospacedDigit())
                        }
                    }
                }), sideTitle: "Data used")
        case .power:
            return DetailParts(
                header: AnyView(header(L("Power"), "Power the whole chip draws right now", stats: [],
                    headline: ("Total", Format.watts(monitor.power?.package)), metric: .power)),
                chart: AnyView(chartPanel(monitor.powerHistory, .power, format: { Format.watts($0) })),
                side: AnyView(sidePanel("Where it goes") {
                    if let p = monitor.power {
                        BreakdownBar(parts: [.init(name: "CPU", value: p.cpu), .init(name: "GPU", value: p.gpu),
                                             .init(name: "Neural Engine", value: p.ane), .init(name: "Memory", value: p.dram)],
                                     format: { Format.watts($0) })
                    } else {
                        Text("Power readings are only available on Apple silicon.").font(.caption).foregroundStyle(Theme.inkSecondary)
                    }
                }), sideTitle: "Breakdown",
                table: table("Energy use by app", value: { $0.watts }, format: { Format.watts($0) },
                             color: Theme.Metric.power.color))
        case .thermals:
            return DetailParts(
                header: AnyView(header(L("Thermals"), "Running \(ThermalWords.current)", stats: [],
                    headline: ("CPU die", Format.temperature(monitor.cpuDie)), metric: .temperature)),
                chart: AnyView(chartPanel(monitor.temperatureHistory, .temperature,
                                          format: { Format.temperature($0) }, filled: true)),
                side: AnyView(sensorList), sideTitle: "Sensors")
        case .battery:
            let b = monitor.battery
            return DetailParts(
                header: AnyView(Group {
                    if let b {
                        header(L("Battery"), b.isCharging ? "Charging" : b.onAC ? "On power adapter" : "On battery",
                               stats: [], headline: ("Charge", "\(b.percent)%"), metric: .power)
                    } else {
                        header(L("Battery"), "No battery found", stats: [], headline: nil, metric: .power)
                    }
                }),
                table: table("Energy use by app", value: { $0.watts }, format: { Format.watts($0) },
                             color: Theme.Metric.power.color))
        }
    }

    /// Titled glass panel for the side column. Scrolls inside itself only if a Mac
    /// has unusually many items (dozens of sensors or volumes); the page never scrolls.
    private func sidePanel<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 10) { content() }
                ScrollView { VStack(alignment: .leading, spacing: 10) { content() } }
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tileSurface()
    }

    // MARK: CPU cores

    /// Every core as a thin live bar, grouped Performance / Efficiency. Fits 8 or 24
    /// cores in the same space, where the old grid of tiles needed a page of its own.
    private var coresPanel: some View {
        sidePanel("Cores") {
            if let p = hw.performanceCores, let e = hw.efficiencyCores, p + e == monitor.cores.count, e > 0 {
                // Apple silicon lists efficiency cores first (cpu0…), then performance cores.
                coreBars("Performance", Array(e..<(e + p)))
                coreBars("Efficiency", Array(0..<e))
            } else {
                coreBars("All cores", Array(monitor.cores.indices))
            }
            Text("Each bar is one core. Taller is busier. Hover for the exact value.")
                .font(.caption).foregroundStyle(Theme.inkMuted)
        }
    }

    private func coreBars(_ title: String, _ indices: [Int]) -> some View {
        let valid = indices.filter { $0 < monitor.cores.count }
        let avg = valid.isEmpty ? 0 : valid.reduce(0) { $0 + monitor.cores[$1].total } / Double(valid.count)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.callout.weight(.semibold))
                Spacer()
                Text("\(valid.count) · avg \(Format.percent(avg))").font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.inkSecondary)
            }
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(valid, id: \.self) { i in
                    let v = min(max(monitor.cores[i].total, 0), 1)
                    GeometryReader { g in
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.primary.opacity(0.07))
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(LinearGradient(colors: [Theme.Metric.cpu.color, Theme.Metric.cpu.color.opacity(0.6)],
                                                     startPoint: .top, endPoint: .bottom))
                                .frame(height: max(2, g.size.height * v))
                        }
                    }
                    .animation(.easeOut(duration: 0.4), value: v)
                    .help("Core \(i): \(Format.percent(v))")
                    .accessibilityLabel("Core \(i)")
                    .accessibilityValue(Format.percent(v))
                }
            }
            .frame(height: 54)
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
            .frame(minHeight: 120, maxHeight: .infinity)
            .padding(Theme.tilePadding).tileSurface()
    }

    private var volumesPanel: some View {
        sidePanel("Volumes") {
            ForEach(monitor.volumes) { v in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(v.name).fontWeight(.medium).lineLimit(1)
                        Spacer()
                        if let h = monitor.diskHealth[v.url] {
                            Text("SMART \(h.smartStatus)").font(.caption)
                                .foregroundStyle(h.smartStatus == "Verified" ? Theme.brand : Theme.Status.critical.color)
                                .help("The drive's own health check. Verified means no problems reported.")
                        }
                    }
                    UsageBar(fraction: v.fraction)
                    Text("\(Format.bytes(v.available)) free of \(Format.bytes(v.total))")
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.inkSecondary)
                }
            }
        }
    }

    private var sensorList: some View {
        sidePanel("Sensors") {
            if monitor.temperatures.isEmpty {
                EmptyState(icon: "thermometer.medium.slash", title: "No sensors found",
                           message: "This Mac doesn't expose temperature sensors Vigil can read.")
            }
            ForEach(monitor.temperatures) { t in
                let status = Theme.Status.forTemperature(t.celsius)
                HStack {
                    Text(t.name).lineLimit(1)
                    Spacer()
                    if status != .good { StatusBadge(status: status) }
                    Text(Format.temperature(t.celsius)).monospacedDigit().frame(width: 64, alignment: .trailing)
                }
            }
        }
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
    /// Rows to show, including the "Other processes" row. The detail column sets
    /// this to what fits, so the page never needs to scroll.
    var limit: Int = 10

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
        let keep = sorted.count > limit ? max(limit - 1, 1) : limit
        let top = Array(sorted.prefix(keep))
        let rest = sorted.dropFirst(keep)
        guard !rest.isEmpty else { return (top, nil) }
        var other = AppGroup(key: "other", name: "\(rest.count) more apps", icon: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil) ?? NSImage())
        for g in rest { other.processes += g.processes; other.value += g.value; other.threads += g.threads; other.cpuTime += g.cpuTime }
        return (top, other)
    }

    var body: some View {
        let (top, other) = groups
        let scale = barMax ?? max(top.first?.value ?? 1, 0.0001)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).lineLimit(1)
                Spacer()
                Button("All processes ›") { nav.page = .processes }
                    .actionStyle(.link).font(.callout)
            }
            HStack {
                Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                Text("Using").frame(width: 200, alignment: .leading)
                Term("Threads", Explain.threads).frame(width: 70, alignment: .trailing)
                Term("CPU time", "Total processor time used since the app started.").frame(width: 100, alignment: .trailing)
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
            Spacer(minLength: 0)
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tileSurface()
    }
}
