import SwiftUI

/// Summary dashboard: KPI strip (CPU / Memory / GPU / Temperature), wide CPU
/// chart + memory breakdown, Top apps, and compact Network / Disk cards.
struct SummaryView: View {
    @EnvironmentObject var monitor: SystemMonitor
    @ObservedObject private var nav = Navigator.shared
    @State private var metric: UsageMetric = .memory
    @State private var range: HistoryRange = .month
    @State private var ranked: [RankedApp] = []

    private let hw = HardwareInfo.current
    private let kpiColumns = [
        GridItem(.flexible(), spacing: Theme.gap),
        GridItem(.flexible(), spacing: Theme.gap),
        GridItem(.flexible(), spacing: Theme.gap),
        GridItem(.flexible(), spacing: Theme.gap),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeader(title: L("Summary"), subtitle: machineLine, page: .summary)
                    .glassAppear(0)

                SummaryHeroRow()
                    .glassAppear(1)

                LazyVGrid(columns: kpiColumns, spacing: Theme.gap) {
                    cpuKPI.glassHover()
                    memoryKPI.glassHover()
                    gpuKPI.glassHover()
                    temperatureKPI.glassHover()
                }
                .glassAppear(2)

                HStack(alignment: .top, spacing: Theme.gap) {
                    cpuChartCard.glassHover()
                    memoryBreakdownCard
                        .frame(minWidth: 220, idealWidth: 280, maxWidth: 320)
                }
                .glassAppear(3)

                HStack(alignment: .top, spacing: Theme.gap) {
                    topApps
                    VStack(spacing: Theme.gap) {
                        networkCard
                        diskCard.glassHover()
                    }
                    .frame(minWidth: 220, idealWidth: 280, maxWidth: 320)
                }
                .glassAppear(4)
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

    private var interval: Double { monitor.profile.interval }

    // MARK: KPI strip

    private var cpuKPI: some View {
        let values = Array(monitor.cpuHistory.last(60))
        let d = KPIStatCard.delta(from: values) { String(format: "%+.1f%%", $0 * 100) }
        return KPIStatCard(title: L("CPU"), value: Format.percent(monitor.totalCPU),
                           delta: d?.0, deltaPositive: d?.1, metric: .cpu,
                           values: values, maxValue: 1, interval: interval)
            .onTapGesture { nav.page = .performance }
    }

    private var memoryKPI: some View {
        let values = Array(monitor.memoryHistory.last(60))
        let d = KPIStatCard.delta(from: values) { String(format: "%+.1f%%", $0 * 100) }
        return KPIStatCard(title: L("Memory"), value: Format.percent(monitor.memory.fraction),
                           delta: d?.0, deltaPositive: d?.1, metric: .memory,
                           values: values, maxValue: 1, interval: interval)
    }

    private var gpuKPI: some View {
        let gpu = monitor.gpus.first
        let values = Array(monitor.gpuHistory.last(60))
        let d = KPIStatCard.delta(from: values) { String(format: "%+.1f%%", $0 * 100) }
        return KPIStatCard(title: L("GPU"),
                           value: gpu?.utilization.map(Format.percent) ?? "—",
                           delta: d?.0, deltaPositive: d?.1, metric: .gpu,
                           values: values, maxValue: 1, interval: interval)
    }

    private var temperatureKPI: some View {
        let values = Array(monitor.temperatureHistory.last(60))
        let d = KPIStatCard.delta(from: values) { String(format: "%+.1f°", $0) }
        return KPIStatCard(title: "Temperature",
                           value: monitor.cpuDie.map(Format.temperature) ?? "—",
                           delta: d?.0, deltaPositive: d?.1, metric: .temperature,
                           values: values, maxValue: nil, interval: interval,
                           format: { Format.temperature($0) })
    }

    // MARK: Chart row

    private var cpuChartCard: some View {
        let s = monitor.stats(monitor.cpuHistory, seconds: 60)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("CPU")).font(.headline)
                Text("\(hw.logicalCores) cores").font(.caption).foregroundStyle(Theme.inkSecondary)
                Spacer()
                Text(Format.percent(monitor.totalCPU))
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.Metric.cpu.color)
            }
            Sparkline(values: Array(monitor.cpuHistory.last(120)), maxValue: 1,
                      interval: interval, showsAxis: true, color: Theme.Metric.cpu.color)
                .frame(height: 180)
            HStack(spacing: 18) {
                figure("User", Format.percent(monitor.userCPU))
                figure("System", Format.percent(monitor.systemCPU))
                figure("Avg 1 min", Format.percent(s.avg))
                figure("Peak 1 min", Format.percent(s.peak))
                Spacer(minLength: 0)
            }
            .font(.caption)
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
        .tileSurface()
        .contentShape(Rectangle())
        .onTapGesture { nav.page = .performance }
    }

    private var memoryBreakdownCard: some View {
        let pressure = monitor.memory.pressure
        let status: Theme.Status = pressure == .critical ? .critical : pressure == .warning ? .warning : .good
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("Memory")).font(.headline)
                Spacer()
                Text(pressure.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(status == .good ? Theme.brand : status.color)
            }
            Text("\(Format.bytes(monitor.memory.used)) of \(Format.bytes(monitor.memory.total))")
                .font(.system(size: 20, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)

            BreakdownBar(parts: [
                .init(name: "App", value: Double(monitor.memory.app)),
                .init(name: "Wired", value: Double(monitor.memory.wired)),
                .init(name: "Compressed", value: Double(monitor.memory.compressed)),
            ], format: { Format.bytes(Int64($0)) })

            VStack(alignment: .leading, spacing: 8) {
                memoryRow("App", Format.bytes(monitor.memory.app), 0)
                memoryRow("Wired", Format.bytes(monitor.memory.wired), 1)
                memoryRow("Compressed", Format.bytes(monitor.memory.compressed), 2)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
        .tileSurface()
    }

    private func memoryRow(_ label: String, _ value: String, _ seriesIndex: Int) -> some View {
        HStack {
            Circle().fill(Theme.series[seriesIndex % Theme.series.count]).frame(width: 8, height: 8)
            Text(label).foregroundStyle(Theme.inkSecondary)
            Spacer()
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .font(.caption)
    }

    private func figure(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(Theme.inkSecondary)
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
    }

    // MARK: Network / Disk compact

    private var networkCard: some View {
        let primary = monitor.interfaces.first { $0.address != nil }
        let down = monitor.interfaces.reduce(0) { $0 + $1.bytesInPerSec }
        let up = monitor.interfaces.reduce(0) { $0 + $1.bytesOutPerSec }
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("Network")).font(.headline)
            if let primary {
                Text([primary.displayName, primary.address].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            Text("↓ \(Format.rate(down))   ↑ \(Format.rate(up))")
                .font(.system(size: 16, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
            Sparkline(values: Array(monitor.networkHistory.last(60)), interval: interval,
                      format: Format.rate, color: Theme.Metric.network.color)
                .frame(height: 40)
            HStack(spacing: 12) {
                figure("Today", Format.bytes(monitor.totals.netToday))
                figure("7d", Format.bytes(monitor.totals.net7d))
                figure("Last 30 days", Format.bytes(monitor.totals.net30d))
            }
            .font(.caption)
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .tileSurface()
    }

    private var diskCard: some View {
        let startup = monitor.volumes.first { $0.url.path == "/" } ?? monitor.volumes.first
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Disk")).font(.headline)
                Spacer()
                if let name = startup?.name {
                    Text(name).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
            }
            Text(startup.map { "\(Format.bytes($0.available)) available" } ?? "—")
                .font(.system(size: 16, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
            Sparkline(values: Array(monitor.diskHistory.last(60)), interval: interval,
                      format: Format.rate, color: Theme.Metric.disk.color)
                .frame(height: 40)
            HStack(spacing: 12) {
                figure("Read", Format.rate(monitor.diskRead))
                figure("Write", Format.rate(monitor.diskWrite))
            }
            .font(.caption)
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .tileSurface()
        .contentShape(Rectangle())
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
                EmptyState(icon: Icon.history,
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
                Text("Show all \(monitor.processes.count) processes ›")
            }
            .actionStyle(.link)
        }
        .padding(Theme.tilePadding + 4)
        .frame(maxWidth: .infinity, alignment: .topLeading)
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
