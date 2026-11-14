import SwiftUI

/// Summary, laid out like the reference app: six equal cards (CPU, Memory, GPU,
/// Temperature, Network, Disk) in a 3×2 grid, each with a big value, a chart in
/// the metric's colour and three footer figures; then Top apps.
struct SummaryView: View {
    @EnvironmentObject var monitor: SystemMonitor
    @ObservedObject private var nav = Navigator.shared
    @State private var metric: UsageMetric = .memory
    @State private var range: HistoryRange = .month
    @State private var ranked: [RankedApp] = []

    private let hw = HardwareInfo.current
    private let columns = [GridItem(.flexible(), spacing: Theme.gap), GridItem(.flexible(), spacing: Theme.gap),
                           GridItem(.flexible(), spacing: Theme.gap)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeader(title: L("Summary"), subtitle: machineLine)

                LazyVGrid(columns: columns, spacing: Theme.gap) {
                    cpuCard
                    memoryCard
                    gpuCard
                    temperatureCard
                    networkCard
                    diskCard
                }

                topApps
            }
            .padding(24)
        }
        .onAppear(perform: loadRanking)
        .aiContext(.summary) { [monitor] in AISnapshot.summary(monitor) }
        .onChange(of: metric) { _ in loadRanking() }
        .onChange(of: range) { _ in loadRanking() }
    }

    private var machineLine: String {
        "\(hw.chip) · \(hw.logicalCores) cores · \(Format.bytes(monitor.memory.total)) memory"
    }

    // MARK: Cards

    private var cpuCard: some View {
        MetricCard(title: L("CPU"), context: "\(hw.logicalCores) cores",
                   value: Format.percent(monitor.totalCPU), metric: .cpu,
                   values: Array(monitor.cpuHistory.last(60)), maxValue: 1, interval: monitor.profile.interval,
                   footer: [("User", Format.percent(monitor.userCPU)),
                            ("System", Format.percent(monitor.systemCPU)),
                            ("Avg today", monitor.totals.cpuAvgToday.map(Format.percent) ?? "—")])
            .onTapGesture { nav.page = .performance }
    }

    private var memoryCard: some View {
        let pressure = monitor.memory.pressure
        let status: Theme.Status = pressure == .critical ? .critical : pressure == .warning ? .warning : .good
        return MetricCard(title: L("Memory"), context: pressure.rawValue, contextStatus: status,
                          value: "\(Format.bytes(monitor.memory.used)) of \(Format.bytes(monitor.memory.total))",
                          metric: .memory, values: Array(monitor.memoryHistory.last(60)), maxValue: 1,
                          interval: monitor.profile.interval,
                          footer: [("App", Format.bytes(monitor.memory.app)),
                                   ("Wired", Format.bytes(monitor.memory.wired)),
                                   ("Compressed", Format.bytes(monitor.memory.compressed))])
    }

    private var gpuCard: some View {
        let gpu = monitor.gpus.first
        let s = monitor.stats(monitor.gpuHistory, seconds: 60)
        return MetricCard(title: L("GPU"), context: gpu?.cores.map { "\($0) cores" } ?? gpu?.name,
                          value: gpu?.utilization.map(Format.percent) ?? "—", metric: .gpu,
                          values: Array(monitor.gpuHistory.last(60)), maxValue: 1, interval: monitor.profile.interval,
                          footer: [("Memory", gpu?.memoryInUse.map { Format.bytes($0) } ?? "—"),
                                   ("Avg 1 min", Format.percent(s.avg)),
                                   ("Peak 1 min", Format.percent(s.peak))])
    }

    private var temperatureCard: some View {
        let state = monitor.cpuDie.map(Theme.Status.forTemperature)
        let word = state.map { $0 == .good ? "nominal" : $0.label.lowercased() } ?? ""
        return MetricCard(title: "Temperature", context: "CPU die",
                          value: monitor.cpuDie.map { "\(Format.temperature($0)) · \(word)" } ?? "—",
                          metric: .temperature, values: Array(monitor.temperatureHistory.last(60)),
                          interval: monitor.profile.interval, format: { Format.temperature($0) }, filled: true)
    }

    private var networkCard: some View {
        let primary = monitor.interfaces.first { $0.address != nil }
        let down = monitor.interfaces.reduce(0) { $0 + $1.bytesInPerSec }
        let up = monitor.interfaces.reduce(0) { $0 + $1.bytesOutPerSec }
        return MetricCard(title: L("Network"),
                          context: primary.map { [$0.displayName, $0.address].compactMap { $0 }.joined(separator: " · ") },
                          value: "↓ \(Format.rate(down))   ↑ \(Format.rate(up))", metric: .network,
                          values: Array(monitor.networkHistory.last(60)), interval: monitor.profile.interval,
                          format: Format.rate,
                          footer: [("Today", Format.bytes(monitor.totals.netToday)),
                                   ("Last 7 days", Format.bytes(monitor.totals.net7d)),
                                   ("Last 30 days", Format.bytes(monitor.totals.net30d))])
    }

    private var diskCard: some View {
        let startup = monitor.volumes.first { $0.url.path == "/" } ?? monitor.volumes.first
        return MetricCard(title: L("Disk"), context: startup?.name,
                          value: startup.map { "\(Format.bytes($0.available)) available" } ?? "—",
                          metric: .disk, values: Array(monitor.diskHistory.last(60)),
                          interval: monitor.profile.interval, format: Format.rate,
                          footer: [("Read", Format.rate(monitor.diskRead)), ("Write", Format.rate(monitor.diskWrite))])
            .onTapGesture { nav.page = .diskSpace }
    }

    // MARK: Top apps

    private var topApps: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("Top apps")).font(.title3.weight(.semibold))
                Text("Last \(range.title)").foregroundStyle(Theme.inkSecondary)
                Spacer()
                Picker("", selection: $range) {
                    ForEach(HistoryRange.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            UnderlineTabs(items: UsageMetric.allCases.map { ($0, $0.title) }, selection: $metric)

            if ranked.isEmpty {
                EmptyState(icon: "clock.arrow.circlepath",
                           title: monitor.saveHistory ? "Collecting history" : "History is off",
                           message: monitor.saveHistory
                               ? "Rankings appear after the first minute and fill in over time."
                               : "Turn on history in Settings › Privacy to rank apps over time.")
                    .frame(height: 160)
            }
            let top = ranked.first?.value ?? 1
            VStack(spacing: 2) {
                ForEach(ranked.prefix(8)) { app in
                    Button { nav.showDetails(forBundlePath: app.bundlePath) } label: {
                        HStack(spacing: 12) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundlePath)).resizable().frame(width: 22, height: 22)
                            Text(app.name).lineLimit(1).frame(width: 180, alignment: .leading)
                            BarTrack(fraction: top > 0 ? app.value / top : 0, color: metricColor)
                            Text(metric.format(app.value)).font(.callout.monospacedDigit())
                                .frame(width: 96, alignment: .trailing)
                        }
                        .padding(.vertical, 6).padding(.horizontal, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowButtonStyle())
                }
            }
            Button {
                nav.page = .processes
            } label: {
                Text("Show all \(monitor.processes.count) processes ›").foregroundStyle(Theme.brand)
            }
            .buttonStyle(.plain)
        }
        .padding(Theme.tilePadding + 4)
        .tileSurface()
    }

    private var metricColor: Color {
        switch metric {
        case .network: return Theme.Metric.network.color
        case .cpu: return Theme.Metric.cpu.color
        case .memory: return Theme.Metric.memory.color
        case .energy: return Theme.Metric.power.color
        case .disk: return Theme.Metric.disk.color
        }
    }

    private func loadRanking() {
        HistoryStore.shared.topApps(by: metric, range: range) { ranked = $0 }
    }
}

/// Horizontal bar for ranked lists: rounded end, one hue, faint track.
struct BarTrack: View {
    let fraction: Double
    var color: Color = Theme.trend
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.10))
                Capsule().fill(color).frame(width: max(geo.size.width * min(max(fraction, 0), 1), 4))
            }
        }
        .frame(height: 6)
    }
}

/// Row hover wash for clickable list rows.
struct RowButtonStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(configuration.isPressed ? 0.10 : hovering ? 0.05 : 0)))
            .onHover { hovering = $0 }
    }
}
