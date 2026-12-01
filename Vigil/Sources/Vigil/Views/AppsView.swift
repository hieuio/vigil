import AppKit
import SwiftUI

/// Apps, laid out like the reference app: large title with "N of N apps · size",
/// Installed | Startup underline tabs, a filter field and Refresh, then the table.
struct AppsView: View {
    @ObservedObject private var catalog = AppCatalog.shared
    @ObservedObject private var nav = Navigator.shared
    @ObservedObject private var helper = HelperClient.shared
    @State private var search = ""
    @State private var tab: Tab = .installed
    @State private var selection: InstalledApp.ID?
    @State private var sortOrder = [KeyPathComparator(\InstalledApp.name)]
    @State private var confirmUninstall: InstalledApp?
    @State private var error: String?
    @AppStorage("appsLayout") private var layout: Layout = .shelf

    enum Layout: String { case shelf, table }

    enum Tab: String, CaseIterable, Identifiable {
        case installed = "Installed", startup = "Startup"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(title: L("Apps"), subtitle: subtitle, page: .apps)
            ChipPicker(items: Tab.allCases.map { ($0, L($0.rawValue)) },
                       counts: [.installed: catalog.apps.count, .startup: catalog.startupItems.count],
                       selection: $tab)
                .fixedSize()
            HStack(spacing: 10) {
                FilterField(prompt: tab == .installed ? L("Filter apps") : "Filter startup items", text: $search)
                Button { catalog.reload() } label: { Label("Refresh", systemImage: Icon.refresh) }
                    .actionStyle(.secondary)
                    .disabled(catalog.loading)
                if catalog.loading { ScanPulse() }
                Spacer()
                if tab == .installed {
                    ChipPicker(items: [(Layout.shelf, "Cards"), (Layout.table, "Table")], selection: $layout).fixedSize()
                }
            }

            if tab == .installed && layout == .shelf {
                AppShelf(apps: rows,
                         startupOn: catalog.startupItems.filter(\.isEnabled).count,
                         onDetails: { nav.detailApp = $0 },
                         onUninstall: { confirmUninstall = $0 },
                         onShowStartup: { tab = .startup })
                    .glassAppear(2)
            } else {
                // Tables keep their own opaque background unless it's hidden; clip so the
                // header and rows follow the tile's rounded corners.
                Group {
                    switch tab {
                    case .installed: installed
                    case .startup: StartupItemsList(search: search)
                    }
                }
                .scrollContentBackground(.hidden)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .tileSurface()
                .glassAppear(2)
            }
        }
        .padding(24)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: layout)
        .onAppear { catalog.loadIfNeeded() }
        .aiContext(.apps) { AISnapshot.apps(catalog.apps, startup: catalog.startupItems, tab: tab.rawValue) }
        .destructiveConfirm(
            { "Move \($0.name) to the Trash?" },
            item: $confirmUninstall,
            confirmTitle: L("Move to Trash"),
            message: "The app and its support files, caches, and preferences will be moved to the Trash."
        ) { app in
            do {
                try InstalledAppsScanner.uninstall(app)
                catalog.removeApp(app)
            } catch {
                self.error = error.localizedDescription
            }
        }
        .alert("Couldn't uninstall", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private var subtitle: String {
        if tab == .startup {
            let on = catalog.startupItems.filter(\.isEnabled).count
            return "\(catalog.startupItems.count) items · \(on) on"
        }
        let size = rows.reduce(Int64(0)) { $0 + $1.size }
        return "\(rows.count) of \(catalog.apps.count) apps · \(Format.bytes(size))"
    }

    private var rows: [InstalledApp] {
        catalog.apps.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.developer.localizedCaseInsensitiveContains(search)
        }
        .sorted(using: sortOrder)
    }

    private var installed: some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { app in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 20, height: 20)
                    Text(app.name)
                }
            }
            .width(min: 180, ideal: 240)
            TableColumn("Version", value: \.version) { Text($0.version).monospacedDigit() }.width(90)
            TableColumn("Source", value: \.developer) { Text($0.developer).lineLimit(1).truncationMode(.tail) }
                .width(min: 120, ideal: 200)
            TableColumn("Last opened", value: \.lastOpenedSort) { app in
                Text(app.lastOpened.map { $0.formatted(date: .numeric, time: .shortened) } ?? "—")
                    .monospacedDigit().foregroundStyle(app.lastOpened == nil ? Theme.inkMuted : Color.primary)
            }
            .width(130)
            TableColumn("Size", value: \.size) { Text(Format.bytes($0.size)).monospacedDigit() }.width(90)
        }
        .contextMenu(forSelectionType: InstalledApp.ID.self) { ids in
            if let id = ids.first, let app = catalog.apps.first(where: { $0.id == id }) {
                Button("Show Details") { nav.detailApp = app }
                Button("Open") { NSWorkspace.shared.open(app.url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
                if app.source != "System" {
                    Divider()
                    Button(L("Uninstall…")) { confirmUninstall = app }
                }
            }
        } primaryAction: { ids in
            if let id = ids.first, let app = catalog.apps.first(where: { $0.id == id }) { nav.detailApp = app }
        }
    }

}

struct StartupItemsList: View {
    let search: String
    @ObservedObject private var catalog = AppCatalog.shared
    @ObservedObject private var nav = Navigator.shared
    @ObservedObject private var helper = HelperClient.shared
    @State private var failed: String?

    private var grouped: [(StartupItem.Kind, [StartupItem])] {
        let items = catalog.startupItems.filter {
            search.isEmpty || $0.label.localizedCaseInsensitiveContains(search)
                || ($0.appName?.localizedCaseInsensitiveContains(search) ?? false)
        }
        return StartupItem.Kind.allCases.compactMap { kind in
            let list = items.filter { $0.kind == kind }
            return list.isEmpty ? nil : (kind, list)
        }
    }

    var body: some View {
        List {
            if !helper.isEnabled {
                Label("Turn on the privileged helper in Settings to switch launch daemons on or off.",
                      systemImage: Icon.locked).foregroundStyle(Theme.inkSecondary)
            }
            ForEach(grouped, id: \.0) { kind, items in
                Section(kind.rawValue) {
                    ForEach(items) { item in row(item) }
                }
            }
        }
        .alert("Couldn't change startup item", isPresented: Binding(get: { failed != nil }, set: { if !$0 { failed = nil } })) {
            Button("OK") {}
        } message: { Text(failed ?? "") }
    }

    private func row(_ item: StartupItem) -> some View {
        HStack {
            if let app = item.appPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app)).resizable().frame(width: 20, height: 20)
            } else {
                Image(systemName: Icon.settings).frame(width: 20)
            }
            VStack(alignment: .leading) {
                Text(item.label).lineLimit(1)
                HStack(spacing: 4) {
                    if let name = item.appName, let path = item.appPath {
                        Button(name) { nav.showDetails(forBundlePath: path) }.actionStyle(.link)
                    } else {
                        Text("Unknown app")
                    }
                    if let program = item.program { Text("· \(program)").lineLimit(1).truncationMode(.middle) }
                }
                .font(.caption).foregroundStyle(Theme.inkSecondary)
            }
            Spacer()
            if let path = item.path {
                RevealButton(urls: [URL(fileURLWithPath: path)], iconOnly: true)
            }
            Toggle("", isOn: Binding(get: { item.isEnabled }, set: { on in toggle(item, on) }))
                .toggleStyle(.switch).labelsHidden()
                .disabled(!item.canToggle)
                .help(item.canToggle ? "" : item.kind == .daemon ? "Needs the privileged helper"
                      : "Manage this in System Settings › General › Login Items & Extensions")
        }
    }

    private func toggle(_ item: StartupItem, _ on: Bool) {
        StartupItemsScanner.setEnabled(item, on) { ok in
            if ok {
                var updated = item
                updated.isEnabled = on
                catalog.update(updated)
            } else {
                failed = "\(item.label) couldn't be \(on ? "enabled" : "disabled")."
            }
        }
    }
}
