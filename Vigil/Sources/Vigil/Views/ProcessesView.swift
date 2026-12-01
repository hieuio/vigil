import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VigilShared

/// Processes, laid out like the reference app: filter chips, a process-tree
/// toggle and user menu in the header; a table split into collapsible
/// "Applications" and "Background processes" sections; and an inspector on the
/// right for the selected process.
struct ProcessesView: View {
    @EnvironmentObject var monitor: SystemMonitor
    @ObservedObject private var nav = Navigator.shared
    @ObservedObject private var helper = HelperClient.shared

    @State private var filter: Filter = .all
    @State private var owner = "All users"
    @State private var tree = true
    @State private var text = ""
    @State private var selection: pid_t?
    @State private var sort: SortKey = .memory
    @State private var ascending = false
    @State private var collapsed: Set<String> = []
    @State private var confirmForceQuit: ProcessRow?
    @State private var cpuTrail: [pid_t: [Double]] = [:]
    @AppStorage("processLayout") private var layout: Layout = .bubbles
    @State private var bubbleMetric: ProcessBubbles.Metric = .cpu

    enum Layout: String { case bubbles, table }

    enum Filter: String, CaseIterable { case all = "All", apps = "Apps", background = "Background" }
    enum SortKey { case name, pid, user, cpu, memory, threads, power }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                header
                if layout == .bubbles {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Text("Bubble size").font(.caption).foregroundStyle(Theme.inkMuted)
                            ChipPicker(items: ProcessBubbles.Metric.allCases.map { ($0, $0.rawValue) }, selection: $bubbleMetric).fixedSize()
                            Spacer()
                            Text("Coloured: apps you opened · Grey: background tasks · ↳ started by an app")
                                .font(.caption).foregroundStyle(Theme.inkMuted).lineLimit(1).truncationMode(.tail)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        ProcessBubbles(rows: sections.flatMap { $0.1.map(\.0) }, all: ProcessIcons.index, metric: bubbleMetric, selection: $selection)
                            .padding(10)
                            .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
                    }
                    .tileSurface()
                    .glassAppear(2)
                } else {
                    table
                }
            }
            .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16)
            .frame(minWidth: 620)

            if let row = selectedRow {
                ProcessInspector(row: row, trail: cpuTrail[row.pid] ?? [],
                                 totalMemory: monitor.memory.total, coreCount: monitor.cores.count,
                                 parentName: monitor.processes.first { $0.pid == row.ppid }?.name,
                                 onForceQuit: { confirmForceQuit = row })
                    .frame(minWidth: 280, idealWidth: 320, maxWidth: 380)
            }
        }
        .onAppear { if let pid = nav.focusPID { selection = pid; nav.focusPID = nil } }
        .aiContext(.processes) { AISnapshot.processes(monitor, selected: selection) }
        .onChange(of: monitor.processes.count) { _ in recordTrail() }
        .onReceive(monitor.objectWillChange) { _ in recordTrail() }
        .destructiveConfirm(
            { "Force quit \($0.name)?" },
            item: $confirmForceQuit,
            confirmTitle: L("Force Quit"),
            message: "Unsaved changes in this process will be lost."
        ) { row in ProcessActions.forceQuit(row.pid) }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: L("Processes"),
                       subtitle: "\(monitor.processes.count.formatted()) processes · \(monitor.threadCount.formatted()) threads",
                       page: .processes)
            // One row when there is room; otherwise view switches on top, filters below.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { viewControls; filterControls }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) { viewControls; Spacer(minLength: 0) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 10) { filterControls }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Very narrow: one control per line, so nothing is ever cut off.
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 8) { viewControls }
                    HStack(spacing: 10) { filterControls }
                }
            }
        }
    }

    /// What you see: Apps / Background, Bubbles or Table, and the tree (table only).
    @ViewBuilder private var viewControls: some View {
        ChipPicker(items: [(Layout.bubbles, "Bubbles"), (Layout.table, "Table")], selection: $layout).fixedSize()
            .help("Bubbles show the busiest processes at a glance; the table lists every one")
        ChipPicker(items: Filter.allCases.map { ($0, $0.rawValue) },
                   counts: [
                       .all: monitor.processes.count,
                       .apps: monitor.processes.filter(\.isApp).count,
                       .background: monitor.processes.filter { !$0.isApp }.count
                   ],
                   dots: [.apps: Theme.Status.good.color, .background: Theme.inkMuted],
                   selection: $filter)
            .fixedSize()
        if layout == .table {
            Button { tree.toggle() } label: {
                Label("Tree", systemImage: "list.bullet.indent")
                    .font(.callout.weight(tree ? .semibold : .regular))
                    .foregroundStyle(tree ? Color.black : Theme.inkSecondary)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(Capsule().fill(tree ? Color.white : Color.primary.opacity(0.07)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(tree ? "Show a flat list" : "Show each process under the one that started it")
            .transition(.opacity)
        }
    }

    /// Narrowing down: owner, filter text, and the helper hint.
    @ViewBuilder private var filterControls: some View {
        Spacer(minLength: 0)
        Menu(owner) {
            ForEach(owners, id: \.self) { o in Button(o) { owner = o } }
        }
        .menuStyle(.borderlessButton).fixedSize()
        if !helper.isEnabled {
            Image(systemName: Icon.locked).foregroundStyle(Theme.inkMuted)
                .help("Other users' processes show partial data. Turn on the helper in Settings › Privacy.")
        }
        FilterField(prompt: "Filter by name, user or PID", text: $text)
            .frame(minWidth: 130, idealWidth: 240, maxWidth: 280)
    }

    private var owners: [String] { ["All users"] + Array(Set(monitor.processes.map(\.user))).sorted() }

    // MARK: Data

    private var filtered: [ProcessRow] {
        let q = text.trimmingCharacters(in: .whitespaces)
        return monitor.processes.filter { r in
            (owner == "All users" || r.user == owner)
                && (q.isEmpty || r.name.localizedCaseInsensitiveContains(q) || r.user.localizedCaseInsensitiveContains(q) || "\(r.pid)" == q)
        }
    }

    private func sorted(_ rows: [ProcessRow]) -> [ProcessRow] {
        let s = rows.sorted { a, b in
            switch sort {
            case .name: return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .pid: return a.pid < b.pid
            case .user: return a.user < b.user
            case .cpu: return a.cpu < b.cpu
            case .memory: return a.memory < b.memory
            case .threads: return a.threads < b.threads
            case .power: return a.watts < b.watts
            }
        }
        return ascending ? s : s.reversed()
    }

    /// Flattened (row, depth) list; in tree mode children follow their parent, indented.
    private func layout(_ rows: [ProcessRow]) -> [(ProcessRow, Int)] {
        guard tree else { return sorted(rows).map { ($0, 0) } }
        let pids = Set(rows.map(\.pid))
        let kids = Dictionary(grouping: rows, by: \.ppid)
        var out: [(ProcessRow, Int)] = []
        func walk(_ r: ProcessRow, _ d: Int) {
            out.append((r, d))
            for c in sorted((kids[r.pid] ?? []).filter { $0.pid != r.pid }) { walk(c, d + 1) }
        }
        for root in sorted(rows.filter { !pids.contains($0.ppid) || $0.ppid == $0.pid }) { walk(root, 0) }
        return out
    }

    private var sections: [(String, [(ProcessRow, Int)])] {
        let rows = filtered
        var out: [(String, [(ProcessRow, Int)])] = []
        if filter != .background { out.append(("Applications", layout(rows.filter(\.isApp)))) }
        if filter != .apps { out.append(("Background processes", layout(rows.filter { !$0.isApp }))) }
        return out
    }

    private var selectedRow: ProcessRow? { selection.flatMap { id in monitor.processes.first { $0.pid == id } } }

    private func recordTrail() {
        ProcessIcons.index = Dictionary(monitor.processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        // Short CPU history per process for the inspector's sparkline.
        var next: [pid_t: [Double]] = [:]
        for r in monitor.processes {
            var t = cpuTrail[r.pid] ?? []
            t.append(r.cpu / 100)
            if t.count > 60 { t.removeFirst(t.count - 60) }
            next[r.pid] = t
        }
        cpuTrail = next
    }

    // MARK: Table

    private var table: some View {
        VStack(spacing: 0) {
            columnHeader
            Divider()
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(sections, id: \.0) { title, rows in
                        Section {
                            if !collapsed.contains(title) {
                                ForEach(rows, id: \.0.pid) { row, depth in
                                    ProcessTableRow(row: row, depth: depth, selected: selection == row.pid,
                                                    onQuit: { ProcessActions.quit(row.pid) },
                                                    onForceQuit: { confirmForceQuit = row }) {
                                        actions(for: row)
                                    }
                                    .onTapGesture { selection = row.pid }
                                    .contextMenu { actions(for: row) }
                                }
                            }
                        } header: {
                            sectionHeader(title, count: rows.count)
                        }
                    }
                }
            }
        }
        .tileSurface()
        .glassAppear(2)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        Button {
            if collapsed.contains(title) { collapsed.remove(title) } else { collapsed.insert(title) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: Icon.disclosure).font(.caption2.weight(.bold))
                    .rotationEffect(.degrees(collapsed.contains(title) ? 0 : 90))
                Text("\(title) — \(count)").font(.callout.weight(.semibold)).monospacedDigit()
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(Theme.tile)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var columnHeader: some View {
        HStack(spacing: 0) {
            sortHeader("Name", .name).frame(maxWidth: .infinity, alignment: .leading)
            sortHeader("PID", .pid, Explain.pid).frame(width: 64, alignment: .trailing)
            sortHeader("User", .user, Explain.user).frame(width: 90, alignment: .leading).padding(.leading, 14)
            sortHeader("CPU", .cpu, Explain.cpu).frame(width: 110, alignment: .leading)
            sortHeader("Memory", .memory, Explain.memory).frame(width: 90, alignment: .trailing)
            sortHeader("Threads", .threads, Explain.threads).frame(width: 70, alignment: .trailing)
            sortHeader("Power draw", .power, Explain.power).frame(width: 96, alignment: .trailing)
            Text("").frame(width: 88) // row actions
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func sortHeader(_ title: String, _ key: SortKey, _ explanation: String? = nil) -> some View {
        Button {
            if sort == key { ascending.toggle() } else { sort = key; ascending = key == .name || key == .user || key == .pid }
        } label: {
            HStack(spacing: 3) {
                if let explanation { Term(title, explanation) } else { Text(title) }
                if sort == key { Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.caption2) }
            }
            .foregroundStyle(sort == key ? Theme.inkSecondary : Theme.inkMuted)
            .fontWeight(sort == key ? .semibold : .regular)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func actions(for row: ProcessRow) -> some View {
        Button(L("Quit")) { ProcessActions.quit(row.pid) }
        Button(L("Force Quit") + "…") { confirmForceQuit = row }
        Button("Quit Process Tree") { ProcessActions.quitTree(row.pid, in: monitor.processes) }
        Divider()
        if row.isStopped {
            Button(L("Resume")) { ProcessActions.resume(row.pid) }
        } else {
            Button(L("Pause")) { ProcessActions.pause(row.pid) }
        }
        Menu("Send Signal") {
            ForEach([("SIGHUP", SIGHUP), ("SIGINT", SIGINT), ("SIGTERM", SIGTERM),
                     ("SIGUSR1", SIGUSR1), ("SIGUSR2", SIGUSR2)], id: \.0) { name, sig in
                Button(name) { ProcessActions.send(sig, to: row.pid) }
            }
        }
        Menu("Priority") {
            Button("High (-10)") { ProcessActions.setPriority(-10, for: row.pid) }
            Button("Normal (0)") { ProcessActions.setPriority(0, for: row.pid) }
            Button("Low (10)") { ProcessActions.setPriority(10, for: row.pid) }
        }
        Divider()
        Button("Sample Process") { ProcessActions.sample(row.pid) }
        if let bundle = row.appBundlePath { Button("Show App Details") { nav.showDetails(forBundlePath: bundle) } }
        if !row.path.isEmpty {
            Button("Reveal in Finder") { NSWorkspace.shared.selectFile(row.path, inFileViewerRootedAtPath: "") }
        }
    }
}

/// One table row. CPU carries a small bar like the reference app.
struct ProcessTableRow<More: View>: View {
    let row: ProcessRow
    let depth: Int
    let selected: Bool
    var onQuit: (() -> Void)?
    var onForceQuit: (() -> Void)?
    @ViewBuilder var moreMenu: () -> More
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                ProcessIconView(icon: ProcessIcons.resolve(row), size: 18)
                Text(row.name).lineLimit(1)
                if row.isStopped { Image(systemName: "pause.circle.fill").foregroundStyle(Theme.Status.warning.color).help("Paused") }
            }
            .padding(.leading, CGFloat(depth) * 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: String(row.pid)).foregroundStyle(Theme.inkSecondary).frame(width: 64, alignment: .trailing)
            Text(row.user).foregroundStyle(Theme.inkSecondary).lineLimit(1).frame(width: 90, alignment: .leading).padding(.leading, 14)
            HStack(spacing: 6) {
                if row.noAccess {
                    Text("No access").foregroundStyle(Theme.inkMuted)
                } else {
                    BarTrack(fraction: min(row.cpu / 100, 1), color: Theme.Metric.cpu.color).frame(width: 40)
                    Text(String(format: "%.1f%%", row.cpu))
                }
            }
            .frame(width: 110, alignment: .leading)
            Text(row.noAccess ? "No access" : Format.bytes(row.memory))
                .foregroundStyle(row.noAccess ? Theme.inkMuted : Theme.inkSecondary)
                .frame(width: 90, alignment: .trailing)
            Text(row.noAccess ? "—" : "\(row.threads)").frame(width: 70, alignment: .trailing)
            Text(row.noAccess ? "—" : Format.milliwatts(row.watts)).frame(width: 96, alignment: .trailing)

            if selected || hovering {
                HStack(spacing: 2) {
                    if row.isApp {
                        IconButton(Icon.quit, help: L("Quit")) { onQuit?() }
                    }
                    IconButton(Icon.forceQuit, help: L("Force Quit"), tint: Theme.Status.critical.color,
                               role: .destructive) { onForceQuit?() }
                    IconMenu(help: "More actions for \(row.name)") { moreMenu() }
                }
                .frame(width: 88, alignment: .trailing)
            } else {
                Color.clear.frame(width: 88)
            }
        }
        .font(.callout.monospacedDigit())
        .padding(.horizontal, 12).padding(.vertical, 3)
        .background(selected ? Theme.brand.opacity(0.28) : hovering ? Theme.tileBorder.opacity(0.65) : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

func processIcon(_ row: ProcessRow) -> NSImage {
    let r = ProcessIcons.resolve(row)
    if let img = r.image { return img }
    return NSWorkspace.shared.icon(for: .unixExecutable)
}

/// Right-hand panel for the selected process.
struct ProcessInspector: View {
    let row: ProcessRow
    let trail: [Double]
    let totalMemory: UInt64
    let coreCount: Int
    let parentName: String?
    let onForceQuit: () -> Void
    @ObservedObject private var nav = Navigator.shared

    /// Fits without scrolling; scrolls only if the window is shorter than the inspector.
    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .tileSurface()
    }

    private var content: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ProcessIconView(icon: ProcessIcons.resolve(row), size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle).help(row.name)
                        Text(verbatim: "PID \(row.pid) · \(row.user)").font(.caption).foregroundStyle(Theme.inkMuted)
                    }
                }
                // Full labels when they fit; otherwise Sample and Quit shrink to icons
                // so Force Quit is never cut off.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Button { ProcessActions.sample(row.pid) } label: { Label("Sample", systemImage: Icon.sample) }
                            .actionStyle(.secondary).fixedSize()
                        Button { ProcessActions.quit(row.pid) } label: { Label(L("Quit"), systemImage: Icon.quit) }
                            .actionStyle(.secondary).fixedSize()
                        Button(role: .destructive, action: onForceQuit) { Label(L("Force Quit"), systemImage: Icon.forceQuit) }
                            .actionStyle(.destructive).fixedSize()
                    }
                    HStack(spacing: 6) {
                        IconButton(Icon.sample, help: "Sample") { ProcessActions.sample(row.pid) }
                        IconButton(Icon.quit, help: L("Quit")) { ProcessActions.quit(row.pid) }
                        Button(role: .destructive, action: onForceQuit) {
                            Label(L("Force Quit"), systemImage: Icon.forceQuit).frame(maxWidth: .infinity)
                        }
                        .actionStyle(.destructive)
                    }
                }
                .controlSize(.small)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("CPU").foregroundStyle(Theme.inkMuted)
                        Text(String(format: "%.1f%%", row.cpu)).font(.title2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Theme.inkSecondary)
                    }
                    Sparkline(values: trail, maxValue: max((trail.max() ?? 0) * 1.2, 0.05),
                              format: { String(format: "%.1f%%", $0 * 100) }, color: Theme.Metric.cpu.color)
                        .frame(height: 56)
                }
                let verdict = ProcessVerdict.text(row, totalMemory: totalMemory)
                Text(verdict.0)
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(verdict.1.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Divider()
                // Two columns of short facts instead of one long list, so the
                // inspector fits without scrolling.
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow { fact("Status", row.status); fact("Memory", Format.bytes(row.memory)) }
                    GridRow { fact("Threads", "\(row.threads)"); fact("Power", Format.milliwatts(row.watts)) }
                    GridRow {
                        fact("Uptime", row.started == .distantPast ? "—" : Format.clock(Date().timeIntervalSince(row.started)))
                        fact("CPU time", Format.cpuTime(row.cpuTimeSeconds))
                    }
                    GridRow {
                        fact("CPU share", String(format: "%.1f%%", row.cpu / Double(max(coreCount, 1))))
                        fact("RAM share", totalMemory > 0 ? String(format: "%.1f%%", Double(row.memory) / Double(totalMemory) * 100) : "—")
                    }
                }
                .font(.callout)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow { fact("Parent", parentName.map { "\($0) (\(row.ppid))" } ?? "\(row.ppid)") }
                    GridRow { fact("User", "\(row.user) (UID \(row.uid))") }
                    GridRow {
                        fact("Started", row.started == .distantPast ? "—" : row.started.formatted(date: .numeric, time: .shortened))
                    }
                    GridRow {
                        Text("Path").foregroundStyle(Theme.inkMuted)
                        Text(row.path.isEmpty ? "—" : row.path).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(row.path.isEmpty ? Theme.inkMuted : Theme.inkSecondary)
                            .help(row.path)
                    }
                }
                .font(.callout)

                Divider()
                HStack(spacing: 16) {
                    if !row.path.isEmpty {
                        Button { NSWorkspace.shared.selectFile(row.path, inFileViewerRootedAtPath: "") } label: {
                            Label("Show in Finder", systemImage: Icon.reveal)
                        }
                    }
                    if let b = row.appBundlePath {
                        Button { nav.showDetails(forBundlePath: b) } label: {
                            Label("Show App Details", systemImage: Icon.open)
                        }
                    }
                }
                .actionStyle(.link)
            }
            .padding(Theme.tilePadding)
    }

    private func fact(_ k: String, _ v: String) -> some View {
        Group {
            Text(k).foregroundStyle(Theme.inkMuted)
            Text(v).monospacedDigit().lineLimit(1).foregroundStyle(Theme.inkSecondary)
        }
    }
}
