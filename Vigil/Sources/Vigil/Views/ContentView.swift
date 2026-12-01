import AppKit
import SwiftUI

/// Non-observing handle so the shell can call into the monitor without
/// rebuilding the sidebar on every sample tick.
private struct SystemMonitorRefKey: EnvironmentKey {
    static let defaultValue: SystemMonitor? = nil
}
extension EnvironmentValues {
    var systemMonitorRef: SystemMonitor? {
        get { self[SystemMonitorRefKey.self] }
        set { self[SystemMonitorRefKey.self] = newValue }
    }
}

/// Lets the sidebar show Cleanup result counts without observing CleanupView state.
final class CleanupBoard: ObservableObject {
    static let shared = CleanupBoard()
    @Published var itemCount = 0
}

struct ContentView: View {
    /// Intentionally not `@EnvironmentObject` — observing the monitor here
    /// rebuilt the whole split view (sidebar + charts) on every sample and froze the UI.
    @Environment(\.systemMonitorRef) private var monitor
    @ObservedObject private var nav = Navigator.shared
    @ObservedObject private var prefs = Preferences.shared
    @ObservedObject private var loc = Localizer.shared
    @ObservedObject private var license = LicenseManager.shared

    /// Fixed sidebar width — NavigationSplitView's min column width is not
    /// enforced on drag and collapsed to a badge-only strip in testing.
    private static let sidebarWidth: CGFloat = 240

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: Self.sidebarWidth)
                    .frame(maxHeight: .infinity)
                    .background(Theme.tile)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(Theme.tileBorder).frame(width: 1)
                    }

                NavigationStack {
                    page(nav.page)
                        .navigationTitle(nav.page.title)
                        .hideToolbarTitle()   // the page draws its own large title
                        .toolbar {
                            ToolbarItem(placement: .primaryAction) { QuickSearchField() }
                        }
                        .disabled(!license.isUnlocked && nav.page != .summary)
                        .overlay { if !license.isUnlocked && nav.page != .summary { LicenseWall() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            WindowStatusBar()
        }
        .sheet(item: $nav.detailApp) { app in AppDetailView(app: app) }
        .sheet(isPresented: $nav.showQuickSearch) { QuickSearchView() }
        .onAppear {
            applyPageNeeds(nav.page)
            BluetoothManager.shared.refresh()
            AppCatalog.shared.loadIfNeeded()
        }
        .onChange(of: nav.page) { applyPageNeeds($0) }
        .background(shortcuts)
    }

    private func openSettings() {
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    private var sidebar: some View {
        List(selection: Binding(get: { nav.page }, set: { if let p = $0 { nav.page = p } })) {
            // Brand row, then pages in the user's order (Settings › Sidebar).
            HStack(spacing: 8) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.title3).foregroundStyle(Theme.brand)
                Text("Vigil").font(.headline)
            }
            .padding(.vertical, 6)
            .notSelectable()

            ForEach(prefs.visiblePages) { p in
                HStack(spacing: 8) {
                    Label {
                        Text(p.title)
                            .lineLimit(1)
                            .layoutPriority(1)
                    } icon: {
                        Image(systemName: p.icon).foregroundStyle(nav.page == p ? Theme.brand : Theme.sidebarColor(p))
                    }
                    Spacer(minLength: 4)
                    SidebarCountBadge(page: p)
                }
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(nav.page == p ? Theme.brand.opacity(0.14) : Color.clear)
                        .padding(.horizontal, 6)
                )
                .tag(p)
            }
            .onMove { from, to in
                var visible = prefs.visiblePages
                visible.move(fromOffsets: from, toOffset: to)
                prefs.pageOrder = visible + prefs.pageOrder.filter { !visible.contains($0) }
            }
        }
        .listStyle(.sidebar)
        .accentColor(Theme.brand)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: Page.self) { pages in
            if let p = pages.first {
                Button("Move Up") { prefs.move(p, by: -1) }
                Button("Move Down") { prefs.move(p, by: 1) }
                Button("Hide from Sidebar") { prefs.setHidden(p, true) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                SidebarAskAICard(page: nav.page)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                SidebarTopConsumer()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                licenseBadge
                Button(action: openSettings) {
                    Label(L("Settings"), systemImage: "gearshape")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 18).padding(.vertical, 12)
            }
            .background(Theme.tile.opacity(0.98))
            .overlay(alignment: .top) {
                Rectangle().fill(Theme.tileBorder).frame(height: 1)
            }
        }
    }

    @ViewBuilder private func page(_ p: Page) -> some View {
        switch p {
        case .summary: SummaryView()
        case .performance: PerformanceView()
        case .processes: ProcessesView()
        case .apps: AppsView()
        case .bluetooth: BluetoothView()
        case .cleanup: CleanupView()
        case .agents: AgentsView()
        case .diskSpace: DiskSpaceView()
        }
    }

    private func applyPageNeeds(_ p: Page) {
        // Sidebar top-consumer card needs live process data on every page.
        monitor?.wantsProcesses = true
        monitor?.wantsSensors = p.needsSensors
    }

    /// ⌘K quick search and ⌥⌘↑/↓ to reorder the selected sidebar page.
    private var shortcuts: some View {
        Group {
            Button("") { nav.showQuickSearch = true }.keyboardShortcut("k", modifiers: .command)
            Button("") { nav.showQuickSearch = true }.keyboardShortcut("f", modifiers: .command)
            Button("") { prefs.move(nav.page, by: -1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("") { prefs.move(nav.page, by: 1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
        }
        .opacity(0)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var licenseBadge: some View {
        switch license.state {
        case .trial(let days):
            Text("Trial · \(days) days left")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 18).padding(.vertical, 4)
        case .offlineGrace(let days):
            Text("Offline · license check needed in \(days) days")
                .font(.caption).foregroundStyle(.orange)
                .padding(.horizontal, 18).padding(.vertical, 4)
        case .expired:
            Text("Trial ended")
                .font(.caption).foregroundStyle(.red)
                .padding(.horizontal, 18).padding(.vertical, 4)
        case .licensed:
            EmptyView()
        }
    }
}

/// Compact “who’s using the most CPU” card for the sidebar middle. Observes the
/// monitor on its own so ContentView does not rebuild the split view each tick.
struct SidebarTopConsumer: View {
    @EnvironmentObject private var monitor: SystemMonitor
    @ObservedObject private var nav = Navigator.shared

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Using most CPU")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.inkSecondary)
                if let item = top {
                    HStack(alignment: .top, spacing: 8) {
                        Image(nsImage: item.icon)
                            .resizable()
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Text("\(Format.percent(item.cpu / 100)) · \(Format.bytes(item.memory))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.inkSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                } else {
                    Text("Waiting for process data…")
                        .font(.caption)
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tileSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(top == nil)
        .help(top.map { "Open \($0.name)" } ?? "")
        .accessibilityLabel("Using most CPU")
        .accessibilityValue(top.map { "\($0.name), \(Format.percent($0.cpu / 100)), \(Format.bytes($0.memory))" } ?? "Waiting")
    }

    private struct Item {
        let name: String
        let icon: NSImage
        let cpu: Double
        let memory: UInt64
        let bundlePath: String?
        let pid: pid_t?
    }

    private var top: Item? {
        if let app = AppUsage.group(monitor.processes).max(by: { $0.cpu < $1.cpu }), app.cpu > 0 {
            return Item(name: app.name,
                        icon: NSWorkspace.shared.icon(forFile: app.bundlePath),
                        cpu: app.cpu, memory: app.memory,
                        bundlePath: app.bundlePath, pid: app.pids.first)
        }
        let row = monitor.processes
            .filter { $0.pid > 0 && $0.name != "kernel_task" }
            .max(by: { $0.cpu < $1.cpu })
        guard let row, row.cpu > 0 else { return nil }
        let icon: NSImage
        if let bundle = row.appBundlePath {
            icon = NSWorkspace.shared.icon(forFile: bundle)
        } else {
            icon = NSWorkspace.shared.icon(for: .unixExecutable)
        }
        return Item(name: row.name, icon: icon, cpu: row.cpu, memory: row.memory,
                    bundlePath: row.appBundlePath, pid: row.pid)
    }

    private func open() {
        guard let item = top else { return }
        if let bundle = item.bundlePath {
            nav.showDetails(forBundlePath: bundle)
        } else if let pid = item.pid {
            nav.focusPID = pid
            nav.page = .processes
        }
    }
}

/// Per-page trailing count. Each badge observes only what it needs.
struct SidebarCountBadge: View {
    let page: Page
    @EnvironmentObject private var monitor: SystemMonitor
    @ObservedObject private var catalog = AppCatalog.shared
    @ObservedObject private var bt = BluetoothManager.shared
    @ObservedObject private var cleanup = CleanupBoard.shared
    @ObservedObject private var agents = AgentStore.shared

    var body: some View {
        if let n = count {
            Text("\(n)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)
        }
    }

    private var count: Int? {
        switch page {
        case .summary: return nil
        case .performance: return performanceDeviceCount
        case .processes: return monitor.processes.isEmpty ? nil : monitor.processes.count
        case .apps: return catalog.apps.isEmpty ? nil : catalog.apps.count
        case .bluetooth: return bt.paired.count
        case .cleanup: return cleanup.itemCount > 0 ? cleanup.itemCount : nil
        case .agents: return agents.items.isEmpty ? nil : agents.items.count
        case .diskSpace: return monitor.volumes.isEmpty ? nil : monitor.volumes.count
        }
    }

    private var performanceDeviceCount: Int {
        var n = 2 // CPU, Memory
        n += monitor.gpus.count
        if HardwareInfo.current.isAppleSilicon { n += 1 }
        n += monitor.diskIO.count
        n += monitor.interfaces.count
        n += 2 // Power, Thermals
        if monitor.battery != nil { n += 1 }
        return n
    }
}

struct LicenseWall: View {
    @ObservedObject private var license = LicenseManager.shared
    @State private var key = ""

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock").font(.largeTitle)
            Text("Your trial has ended").font(.title2)
            Text("Enter a license key to keep using every page. Summary stays free.")
                .foregroundStyle(.secondary)
            HStack {
                TextField("License key", text: $key).textFieldStyle(.roundedBorder).frame(width: 260)
                Button("Activate") { license.activate(key: key) }.disabled(key.isEmpty || license.busy)
            }
            if let e = license.lastError { Text(e).foregroundStyle(.red).font(.caption) }
        }
        .padding(30)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
