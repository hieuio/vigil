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

/// Latest Cleanup results, shared with the sidebar badge and the Summary hero
/// without either of them observing CleanupView state.
final class CleanupBoard: ObservableObject {
    static let shared = CleanupBoard()
    @Published var itemCount = 0
    @Published private(set) var totalBytes: Int64 = 0
    /// What Cleanup preselects: Safe-level items outside the Review tab.
    @Published private(set) var safeBytes: Int64 = 0
    /// Categories ordered by size, largest first.
    @Published private(set) var topCategories: [CleanupItem.Category] = []
    @Published private(set) var biggest: CleanupItem?
    @Published private(set) var scanned = false
    @Published private(set) var scanning = false

    func update(with items: [CleanupItem]) {
        itemCount = items.count
        totalBytes = items.reduce(Int64(0)) { $0 + $1.size }
        safeBytes = items.filter { $0.category.level == .safe && !$0.category.reviewOnly }.reduce(Int64(0)) { $0 + $1.size }
        var byCategory: [CleanupItem.Category: Int64] = [:]
        for i in items { byCategory[i.category, default: 0] += i.size }
        topCategories = byCategory.sorted { $0.value > $1.value }.map(\.key)
        biggest = items.max { $0.size < $1.size }
        scanned = true
    }

    /// Read-only scan for Summary. Waits for the app catalog: without it every
    /// app's support folder would look like a leftover and inflate the numbers.
    func scanIfNeeded(keepList: Set<String>, installedBundleIDs: Set<String>) {
        guard !scanned, !scanning, !installedBundleIDs.isEmpty else { return }
        scanning = true
        DispatchQueue.global(qos: .utility).async {
            let found = CleanupScanner.scan(keepList: keepList, installedBundleIDs: installedBundleIDs) { _ in }
            DispatchQueue.main.async {
                self.scanning = false
                self.update(with: found)
            }
        }
    }
}

/// Free space on the startup disk, one reading per local day, kept for 31 days.
/// Lives in UserDefaults (31 numbers) rather than the history database's schema.
final class FreeSpaceLog: ObservableObject {
    static let shared = FreeSpaceLog()
    private static let key = "freeSpaceByDay"
    @Published private(set) var byDay: [Int: Int64] = [:]
    private var lastWrite = Date.distantPast

    init() {
        let saved = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: NSNumber] ?? [:]
        byDay = Dictionary(uniqueKeysWithValues: saved.compactMap { k, v in Int(k).map { ($0, v.int64Value) } })
    }

    /// Called often; writes at most every 10 minutes.
    func record(_ available: Int64) {
        let today = HistoryStore.currentDay()
        guard byDay[today] == nil || Date().timeIntervalSince(lastWrite) > 600 else { return }
        lastWrite = Date()
        byDay[today] = available
        byDay = byDay.filter { $0.key > today - 31 }
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: byDay.map { (String($0.key), NSNumber(value: $0.value)) }),
                                  forKey: Self.key)
    }

    /// Oldest first.
    var series: [Int64] { byDay.sorted { $0.key < $1.key }.map(\.value) }
}

struct ContentView: View {
    /// Intentionally not `@EnvironmentObject` — observing the monitor here
    /// rebuilt the whole split view (sidebar + charts) on every sample and froze the UI.
    @Environment(\.systemMonitorRef) private var monitor
    @ObservedObject private var nav = Navigator.shared
    @ObservedObject private var prefs = Preferences.shared
    @ObservedObject private var loc = Localizer.shared
    @ObservedObject private var license = LicenseManager.shared
    @ObservedObject private var aiChat = AIChat.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Fixed sidebar width — NavigationSplitView's min column width is not
    /// enforced on drag and collapsed to a badge-only strip in testing.
    private static let sidebarWidth: CGFloat = 240

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.shellInset) {
                sidebar
                    .frame(width: Self.sidebarWidth)
                    .frame(maxHeight: .infinity)
                    .panelSurface()

                NavigationStack {
                    // Re-identified per page so switching pages fades and lifts in.
                    ZStack {
                        page(nav.page)
                            .id(nav.page)
                            .transition(reduceMotion ? .opacity
                                        : .opacity.combined(with: .offset(y: 8)).combined(with: .scale(scale: 0.995)))
                    }
                    .animation(.spring(response: 0.38, dampingFraction: 0.9), value: nav.page)
                        .navigationTitle(nav.page.title)
                        .hideToolbarTitle()   // the page draws its own large title
                        .toolbar {
                            ToolbarItem(placement: .primaryAction) { QuickSearchField() }
                            ToolbarItem(placement: .primaryAction) {
                                if prefs.aiEnabled {
                                    Button { aiChat.toggle() } label: {
                                        Label("Ask AI", systemImage: aiChat.isOpen ? "sidebar.right" : Icon.ai)
                                    }
                                    .help(aiChat.isOpen ? "Hide AI chat (⌘J)" : "Chat with AI about this page (⌘J)")
                                }
                            }
                        }
                        .glassToolbar()
                        .disabled(!license.isUnlocked && nav.page != .summary)
                        .overlay { if !license.isUnlocked && nav.page != .summary { LicenseWall() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    if !aiChat.isOpen { FloatingAskAIButton(page: nav.page).padding(18).transition(.scale.combined(with: .opacity)) }
                }

                // Ask AI as a chat panel on the right. ⌘J toggles it.
                if aiChat.isOpen && prefs.aiEnabled {
                    AIChatPanel(page: nav.page)
                        .frame(width: 360)
                        .frame(maxHeight: .infinity)
                        .padding(.trailing, Theme.shellInset)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding([.leading, .top, .bottom], Theme.shellInset)
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: aiChat.isOpen)

            WindowStatusBar()
        }
        .background(AmbientBackdrop())
        .sheet(item: $nav.detailApp) { app in
            AppDetailView(app: app).scrollContentBackground(.hidden).background(AmbientBackdrop(intensity: .subtle))
        }
        .sheet(isPresented: $nav.showQuickSearch) {
            QuickSearchView().scrollContentBackground(.hidden).background(AmbientBackdrop(intensity: .subtle))
        }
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
            brandRow
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .notSelectable()

            // Pages in the user's order (Settings › Sidebar), grouped like the prototype.
            ForEach(PageSection.allCases) { section in
                let pages = prefs.visiblePages.filter { $0.section == section }
                if !pages.isEmpty {
                    Section {
                        ForEach(pages) { p in sidebarRow(p) }
                            .onMove { from, to in move(in: section, from: from, to: to) }
                    } header: {
                        Text(section.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1).fixedSize()
                            .foregroundStyle(Theme.inkMuted)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accentColor(Theme.brand)
        .scrollContentBackground(.hidden)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: nav.page)
        .contextMenu(forSelectionType: Page.self) { pages in
            if let p = pages.first {
                Button("Move Up") { prefs.move(p, by: -1) }
                Button("Move Down") { prefs.move(p, by: 1) }
                Button("Hide from Sidebar") { prefs.setHidden(p, true) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                SidebarAskAICard(page: nav.page)
                SidebarTopConsumer()
                SidebarDiskCard()
                licenseBadge
                Button(action: openSettings) {
                    Label(L("Settings"), systemImage: Icon.settings)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 6).padding(.top, 2)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8).padding(.bottom, 12)
        }
    }

    private var brandRow: some View {
        HStack(spacing: 10) {
            VigilMark(size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("Vigil").font(.headline)
                if !HardwareInfo.current.chip.isEmpty {
                    Text(HardwareInfo.current.chip)
                        .font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
            }
        }
    }

    private func sidebarRow(_ p: Page) -> some View {
        let selected = nav.page == p
        return HStack(spacing: 10) {
            Image(systemName: p.icon)
                .font(.system(size: 11, weight: .semibold))
                .bounceOnChange(selected)
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Theme.sidebarColor(p).gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(p.title)
                .fontWeight(selected ? .semibold : .regular)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            SidebarCountBadge(page: p, selected: selected)
        }
        .padding(.vertical, 2)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Theme.brand.opacity(0.14) : Color.clear)
                .padding(.horizontal, 6)
        )
        .tag(p)
    }

    /// Reorders within one sidebar group, keeping the other group's order and any hidden pages.
    private func move(in section: PageSection, from: IndexSet, to: Int) {
        var group = prefs.visiblePages.filter { $0.section == section }
        group.move(fromOffsets: from, toOffset: to)
        var reordered = group.makeIterator()
        let visible = prefs.visiblePages.map { $0.section == section ? (reordered.next() ?? $0) : $0 }
        prefs.pageOrder = visible + prefs.pageOrder.filter { !visible.contains($0) }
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
            Button("") { if prefs.aiEnabled { aiChat.toggle() } }.keyboardShortcut("j", modifiers: .command)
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
        .glassHover()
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
    var selected = false
    @EnvironmentObject private var monitor: SystemMonitor
    @ObservedObject private var catalog = AppCatalog.shared
    @ObservedObject private var bt = BluetoothManager.shared
    @ObservedObject private var cleanup = CleanupBoard.shared
    @ObservedObject private var agents = AgentStore.shared

    var body: some View {
        if let text = label {
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(selected ? Theme.brand : Theme.inkMuted)
                .lineLimit(1)
        }
    }

    private var label: String? {
        switch page {
        case .summary: return nil
        case .performance: return "\(performanceDeviceCount)"
        case .processes: return monitor.processes.isEmpty ? nil : "\(monitor.processes.count)"
        case .apps: return catalog.apps.isEmpty ? nil : "\(catalog.apps.count)"
        case .bluetooth: return "\(bt.paired.count)"
        case .cleanup: return cleanup.itemCount > 0 ? "\(cleanup.itemCount)" : nil
        case .agents:
            // Size, not count: one project's chat log can be hundreds of GB.
            let total = agents.items.reduce(Int64(0)) { $0 + $1.size }
            return total > 0 ? Format.bytes(total) : nil
        case .diskSpace: return monitor.volumes.isEmpty ? nil : "\(monitor.volumes.count)"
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

/// The green Vigil logo tile used in the sidebar and the menu bar panel.
struct VigilMark: View {
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: "eye.fill")
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [Color(hex: 0x33b679), Color(hex: 0x127a4c)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: size * 0.29, style: .continuous))
            .shadow(color: Color(hex: 0x127a4c).opacity(0.35), radius: size * 0.12, y: size * 0.06)
            .accessibilityHidden(true)
    }
}

/// Sidebar groups, in display order.
enum PageSection: String, CaseIterable, Identifiable {
    case monitor, space
    var id: String { rawValue }
    var title: String { self == .monitor ? L("Monitor") : L("Space") }
}

extension Page {
    var section: PageSection {
        switch self {
        case .summary, .performance, .processes, .apps, .bluetooth: return .monitor
        case .cleanup, .agents, .diskSpace: return .space
        }
    }
}

/// Free space on the startup disk, pinned to the bottom of the sidebar. Opens Disk space.
struct SidebarDiskCard: View {
    @EnvironmentObject private var monitor: SystemMonitor
    @ObservedObject private var nav = Navigator.shared

    var body: some View {
        if let v = volume {
            let status = Theme.Status.forLoad(v.fraction)
            Button { nav.page = .diskSpace } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text(v.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text("\(Format.bytes(v.available)) free").monospacedDigit().lineLimit(1).fixedSize()
                    }
                    .font(.caption.weight(.semibold))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule().fill(status == .good ? Theme.brand : status.color)
                                .frame(width: max(6, geo.size.width * v.fraction))
                        }
                    }
                    .frame(height: 6)
                    Text("\(Format.bytes(v.used)) of \(Format.bytes(v.total)) used")
                        .font(.caption2).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .tileSurface()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .glassHover()
            .help("Open Disk space")
            .accessibilityLabel("\(v.name) free space")
            .accessibilityValue("\(Format.bytes(v.available)) free of \(Format.bytes(v.total))")
            .onAppear { FreeSpaceLog.shared.record(v.available) }
            .onChange(of: v.available) { FreeSpaceLog.shared.record($0) }
        }
    }

    private var volume: VolumeInfo? {
        monitor.volumes.first { $0.url.path == "/" } ?? monitor.volumes.first
    }
}

struct LicenseWall: View {
    @ObservedObject private var license = LicenseManager.shared
    @State private var key = ""

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: Icon.locked).font(.largeTitle)
            Text("Your trial has ended").font(.title2)
            Text("Enter a license key to keep using every page. Summary stays free.")
                .foregroundStyle(.secondary)
            HStack {
                TextField("License key", text: $key).textFieldStyle(.roundedBorder).frame(width: 260)
                Button("Activate") { license.activate(key: key) }.actionStyle(.primary).disabled(key.isEmpty || license.busy)
            }
            if let e = license.lastError { Text(e).foregroundStyle(.red).font(.caption) }
        }
        .padding(30)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
