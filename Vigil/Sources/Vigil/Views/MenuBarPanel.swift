import AppKit
import SwiftUI
import VigilShared

/// Menu bar readout: the glanceable surface every monitor in this category has
/// (iStat Menus, Stats). Compact text in the bar, a small panel on click.
struct MenuBarLabel: View {
    @EnvironmentObject var monitor: SystemMonitor

    var body: some View {
        // Fixed-width digits so the menu bar item doesn't shift as values change.
        HStack(spacing: 4) {
            Image(systemName: "cpu")
            Text(String(format: "%2.0f%%", monitor.totalCPU * 100)).monospacedDigit()
            Image(systemName: "memorychip")
            Text(String(format: "%2.0f%%", monitor.memory.fraction * 100)).monospacedDigit()
        }
        .accessibilityLabel("CPU \(Int(monitor.totalCPU * 100)) percent, memory \(Int(monitor.memory.fraction * 100)) percent")
    }
}

struct MenuBarPanel: View {
    @EnvironmentObject var monitor: SystemMonitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VigilMark(size: 24)
                Text("Vigil").font(.headline)
                Spacer()
                LivePill(text: "\(monitor.processes.count) processes")
            }

            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    mini(L("CPU"), Format.percent(monitor.totalCPU), Array(monitor.cpuHistory.last(40)), 1,
                         metric: .cpu)
                    mini(L("Memory"), Format.percent(monitor.memory.fraction), Array(monitor.memoryHistory.last(40)), 1,
                         metric: .memory)
                }
                GridRow {
                    mini(L("Network"), Format.rate(monitor.networkHistory.values.last ?? 0),
                         Array(monitor.networkHistory.last(40)), nil, format: Format.rate, metric: .network)
                    mini(L("Power"), Format.watts(monitor.power?.package),
                         Array(monitor.powerHistory.last(40)), nil, format: { Format.watts($0) }, metric: .power)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Using the most CPU").font(.caption.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                ForEach(AppUsage.group(monitor.processes).sorted { $0.cpu > $1.cpu }.prefix(5)) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundlePath)).resizable().frame(width: 16, height: 16)
                        Text(app.name).lineLimit(1)
                        Spacer()
                        Text(String(format: "%.1f%%", app.cpu)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                    }
                    .font(.callout)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tileSurface()

            HStack {
                Button { open(nil) } label: { Label("Open Vigil", systemImage: Icon.open) }
                    .actionStyle(.primary)
                    .keyboardShortcut(.defaultAction)
                Button { open { Navigator.shared.showQuickSearch = true } } label: {
                    Label("Quick Search", systemImage: Icon.search)
                }
                .actionStyle(.secondary)
                Spacer()
                IconButton(Icon.power, help: "Quit Vigil") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 320)
        .background(AmbientBackdrop(intensity: .subtle))
        .onAppear { monitor.wantsProcesses = true }
        // Main window sidebar top-consumer keeps processes live; don't clear on panel close.
    }

    private func mini(_ title: String, _ value: String, _ trend: [Double], _ max: Double?,
                      format: @escaping (Double) -> String = { String(format: "%.0f%%", $0 * 100) },
                      metric: Theme.Metric = .cpu) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.inkSecondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(metric.color)
            Sparkline(values: trend, maxValue: max, interval: monitor.profile.interval, format: format,
                      color: metric.color)
                .frame(height: 28)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileSurface()
    }

    private func open(_ then: (() -> Void)?) {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
        if let then { DispatchQueue.main.async(execute: then) }
    }
}
