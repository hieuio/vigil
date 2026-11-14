import AppKit
import SwiftUI
import VigilShared

/// Drawer opened from anywhere an app appears. Each tab loads only when shown.
struct AppDetailView: View {
    let app: InstalledApp
    @EnvironmentObject var monitor: SystemMonitor
    @ObservedObject private var catalog = AppCatalog.shared
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .processes
    @State private var confirmUninstall = false
    @State private var error: String?

    enum Tab: String, CaseIterable, Identifiable {
        case processes = "Processes", performance = "Performance", storage = "Storage", info = "Info"
        var id: String { rawValue }
    }

    private var processes: [ProcessRow] { monitor.processes.filter { $0.appBundlePath == app.url.path } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(16)
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text(L($0.rawValue)).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16)
            Divider().padding(.top, 10)
            Group {
                switch tab {
                case .processes: processesTab
                case .performance: AppPerformanceTab(app: app)
                case .storage: AppStorageTab(app: app)
                case .info: infoTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 640, height: 520)
        .onAppear { monitor.wantsProcesses = true }
        .onDisappear { monitor.wantsProcesses = Navigator.shared.page.needsProcesses }
        .alert("Move \(app.name) to the Trash?", isPresented: $confirmUninstall) {
            Button(L("Move to Trash"), role: .destructive) {
                do { try InstalledAppsScanner.uninstall(app); catalog.removeApp(app); dismiss() }
                catch { self.error = error.localizedDescription }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text("The app and its support files, caches, and preferences will be moved to the Trash.")
        }
        .alert("Couldn't uninstall", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 48, height: 48)
            VStack(alignment: .leading) {
                Text(app.name).font(.title2)
                Text("\(app.version) · \(app.bundleID)").foregroundStyle(.secondary).font(.caption)
            }
            Spacer()
            if !processes.isEmpty {
                Button(L("Quit")) { processes.filter(\.isApp).forEach { ProcessActions.quit($0.pid) } }
            } else {
                Button("Open") { NSWorkspace.shared.open(app.url) }
            }
            if app.source != "System" { Button(L("Uninstall…")) { confirmUninstall = true } }
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }

    private var processesTab: some View {
        List(processes) { p in
            HStack {
                Text(p.name).lineLimit(1)
                Text("\(p.pid)").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Text(String(format: "%.1f%%", p.cpu)).monospacedDigit().frame(width: 60, alignment: .trailing)
                Text(Format.bytes(p.memory)).monospacedDigit().frame(width: 80, alignment: .trailing)
                Text(Format.watts(p.watts)).monospacedDigit().frame(width: 70, alignment: .trailing)
            }
            .contextMenu {
                Button(L("Quit")) { ProcessActions.quit(p.pid) }
                Button(L("Force Quit")) { ProcessActions.forceQuit(p.pid) }
                Button("Sample Process") { ProcessActions.sample(p.pid) }
            }
        }
        .overlay { if processes.isEmpty { Text("Not running").foregroundStyle(.secondary) } }
    }

    private var infoTab: some View {
        let info = AppInfoDetails.load(for: app, startupItems: catalog.startupItems)
        return Form {
            LabeledContent("State", value: info.isRunning ? "Running" : "Not running")
            LabeledContent("Uptime", value: info.launchDate.map { Format.duration(Date().timeIntervalSince($0)) } ?? "—")
            LabeledContent("Last used", value: app.lastOpened.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—")
            LabeledContent("Version", value: app.version)
            LabeledContent("Source", value: app.source)
            LabeledContent("Size on disk", value: Format.bytes(app.size))
            LabeledContent("Location", value: app.url.path)
            Section("Startup items added") {
                if info.startupItems.isEmpty { Text("None").foregroundStyle(.secondary) }
                ForEach(info.startupItems) { item in
                    LabeledContent(item.label, value: item.isEnabled ? "On" : "Off")
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct AppPerformanceTab: View {
    let app: InstalledApp
    @EnvironmentObject var monitor: SystemMonitor
    @State private var metric: UsageMetric = .cpu
    @State private var range: HistoryRange = .day
    @State private var points: [HistoryPoint] = []

    var body: some View {
        let live = AppUsage.group(monitor.processes).first { $0.bundlePath == app.url.path }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 20) {
                stat(L("CPU"), live.map { String(format: "%.1f%%", $0.cpu) } ?? "—")
                stat(L("Memory"), live.map { Format.bytes($0.memory) } ?? "—")
                stat(L("Energy"), Format.watts(live?.watts))
                stat(L("Disk"), live.map { Format.rate($0.diskPerSec) } ?? "—")
            }
            HStack {
                Picker("", selection: $metric) { ForEach(UsageMetric.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
                Picker("", selection: $range) { ForEach(HistoryRange.allCases) { Text($0.title).tag($0) } }
                    .labelsHidden().frame(width: 120)
            }
            if points.isEmpty {
                Text("No history for this app in this period.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                Sparkline(values: points.map(\.value), interval: Double(range.rawValue) / Double(max(points.count, 1)), format: metric.format, showsAxis: true).frame(height: 200)
                HStack {
                    Text(points.first!.date.formatted(date: .abbreviated, time: .shortened))
                    Spacer()
                    Text("Peak \(metric.format(points.map(\.value).max() ?? 0))")
                    Spacer()
                    Text(points.last!.date.formatted(date: .abbreviated, time: .shortened))
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .onAppear(perform: load)
        .onChange(of: metric) { _ in load() }
        .onChange(of: range) { _ in load() }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.monospacedDigit())
        }
    }

    private func load() {
        HistoryStore.shared.series(bundle: app.url.path, metric: metric, range: range) { points = $0 }
    }
}

struct AppStorageTab: View {
    let app: InstalledApp
    @State private var breakdown: AppStorageBreakdown?
    @State private var confirmClear = false
    @State private var clearing = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let b = breakdown {
                Text("\(Format.bytes(b.total)) total").font(.title3)
                ForEach(AppStorageBreakdown.Category.allCases) { cat in
                    let size = b.sizes[cat] ?? 0
                    HStack {
                        Text(cat.rawValue).frame(width: 160, alignment: .leading)
                        ProgressView(value: b.total > 0 ? Double(size) / Double(b.total) : 0)
                        Text(Format.bytes(size)).monospacedDigit().frame(width: 90, alignment: .trailing)
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting(b.paths[cat] ?? [])
                        } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.borderless).disabled((b.paths[cat] ?? []).isEmpty)
                    }
                }
                HStack {
                    Button(L("Clear caches") + "…") { confirmClear = true }
                        .disabled((b.sizes[.caches] ?? 0) == 0 || clearing)
                    if clearing { ProgressView().controlSize(.small); Text("Waiting for \(app.name) to quit…") }
                    if let message { Text(message).foregroundStyle(.secondary) }
                }
                .padding(.top, 8)
            } else {
                ProgressView("Measuring…").frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .padding(16)
        .task {
            breakdown = await Task.detached(priority: .utility) { AppStorageBreakdown.compute(for: app) }.value
        }
        .alert("Clear \(app.name)'s caches?", isPresented: $confirmClear) {
            Button(L("Move to Trash"), role: .destructive, action: clear)
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text("Only cache folders move to the Trash. Sessions, cookies and settings stay. If \(app.name) is open, Vigil waits until you quit it.")
        }
    }

    private func clear() {
        guard let b = breakdown else { return }
        clearing = true
        AppStorageBreakdown.clearCaches(b, for: app) { result in
            clearing = false
            switch result {
            case .success(let freed): message = "Freed \(Format.bytes(freed))."
            case .failure(let e): message = e.localizedDescription
            }
            breakdown = AppStorageBreakdown.compute(for: app)
        }
    }
}
