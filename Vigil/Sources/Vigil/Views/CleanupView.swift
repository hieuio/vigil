import AppKit
import SwiftUI

struct CleanupView: View {
    @ObservedObject private var engine = CleanupEngine.shared
    @ObservedObject private var catalog = AppCatalog.shared
    @ObservedObject private var helper = HelperClient.shared
    @State private var tab: Tab = .clean
    @State private var items: [CleanupItem] = []
    @State private var selected = Set<URL>()
    @State private var scanning = false
    @State private var scanStep = ""
    @State private var permanent = false
    @State private var confirm = false
    @State private var blockers: [NSRunningApplication] = []
    @State private var result: String?
    @State private var optimizeStatus: [CleanupEngine.OptimizeTask: String] = [:]

    enum Tab: String, CaseIterable, Identifiable {
        case clean = "Clean", review = "Review", optimize = "Optimize", keep = "Keep list", history = "History"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(title: L("Cleanup"),
                       subtitle: items.isEmpty
                       ? "Scan for caches, leftovers and reclaimable space"
                       : "\(items.count) items · \(Format.bytes(items.reduce(0) { $0 + $1.size }))") {
                HStack(spacing: 8) {
                    if scanning {
                        ProgressView().controlSize(.small)
                        Text(scanStep).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    }
                    Button(L("Scan"), action: scan).disabled(scanning)
                        .tint(Theme.brand)
                }
            }

            Picker("", selection: $tab) { ForEach(Tab.allCases) { Text(L($0.rawValue)).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 520)
                .tint(Theme.brand)

            Group {
                switch tab {
                case .clean: itemList(reviewOnly: false)
                case .review: itemList(reviewOnly: true)
                case .optimize: optimize
                case .keep: keepList
                case .history: history
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .tileSurface()
        }
        .padding(24)
        .onAppear { catalog.loadIfNeeded() }
        .aiContext(.cleanup) { AISnapshot.cleanup(items, selected: selected, scanned: !items.isEmpty || result != nil) }
        .alert("Clean \(selectedItems.count) items?", isPresented: $confirm) {
            if !blockers.isEmpty {
                Button("Quit Apps and Clean") {
                    blockers.forEach { $0.terminate() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: clean)
                }
                Button("Clean Others Only") { clean(skippingBlocked: true) }
            } else {
                Button(permanent ? "Delete Permanently" : L("Move to Trash"), role: .destructive) { clean() }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
        .alert("Cleanup finished", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("OK") {}
        } message: { Text(result ?? "") }
    }

    private var selectedItems: [CleanupItem] { items.filter { selected.contains($0.url) } }

    private var confirmMessage: String {
        let size = Format.bytes(selectedItems.reduce(0) { $0 + $1.size })
        var msg = permanent ? "\(size) will be deleted permanently. This can't be undone."
                            : "\(size) will be moved to the Trash."
        if !blockers.isEmpty {
            msg += "\n\nThese apps are open and use some of the items: " + blockers.compactMap(\.localizedName).joined(separator: ", ")
        }
        return msg
    }

    // MARK: Item lists

    private func itemList(reviewOnly: Bool) -> some View {
        let cats = CleanupItem.Category.allCases.filter { $0.reviewOnly == reviewOnly }
        let shown = items.filter { $0.category.reviewOnly == reviewOnly }
        return VStack(spacing: 0) {
            List {
                if items.isEmpty && !scanning {
                    Text("Scan to find caches, build folders, leftovers and other space you can reclaim. Nothing is removed until you confirm.")
                        .foregroundStyle(Theme.inkSecondary)
                }
                if reviewOnly && !shown.isEmpty {
                    Text("These are never selected for you. Check each one before removing it.")
                        .font(.caption).foregroundStyle(Theme.inkSecondary)
                }
                ForEach(cats) { cat in
                    let list = shown.filter { $0.category == cat }
                    if !list.isEmpty {
                        Section {
                            ForEach(list) { item in itemRow(item) }
                        } header: {
                            HStack {
                                Toggle(cat.rawValue, isOn: Binding(
                                    get: { list.allSatisfy { selected.contains($0.url) } },
                                    set: { on in setSelected(list.map(\.url), on) }))
                                Spacer()
                                Text(Format.bytes(list.reduce(0) { $0 + $1.size })).monospacedDigit()
                                    .foregroundStyle(Theme.inkSecondary)
                            }
                        }
                    }
                }
            }
            HStack {
                Toggle("Delete permanently (skip the Trash)", isOn: $permanent)
                Spacer()
                Text("\(Format.bytes(selectedItems.reduce(0) { $0 + $1.size })) selected")
                    .monospacedDigit()
                    .foregroundStyle(Theme.brand)
                Button(L("Clean") + "…") {
                    blockers = engine.blockingApps(for: selectedItems)
                    confirm = true
                }
                .keyboardShortcut(.defaultAction)
                .tint(Theme.brand)
                .disabled(selected.isEmpty)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Theme.tile)
            .overlay(alignment: .top) {
                Rectangle().fill(Theme.tileBorder).frame(height: 1)
            }
        }
    }

    private func itemRow(_ item: CleanupItem) -> some View {
        HStack {
            Toggle("", isOn: Binding(get: { selected.contains(item.url) },
                                     set: { setSelected([item.url], $0) }))
                .labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().frame(width: 16, height: 16)
            VStack(alignment: .leading) {
                Text(item.note.map { "\(item.url.lastPathComponent) — \($0)" } ?? item.url.lastPathComponent).lineLimit(1)
                Text(item.url.path).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(Format.bytes(item.size)).monospacedDigit()
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Never Offer This Again") {
                engine.keep(item.url)
                items.removeAll { $0.url == item.url }
                selected.remove(item.url)
            }
        }
    }

    // MARK: Other tabs

    private var optimize: some View {
        List(CleanupEngine.OptimizeTask.allCases) { task in
            HStack {
                VStack(alignment: .leading) {
                    Text(task.rawValue)
                    if let s = optimizeStatus[task] { Text(s).font(.caption).foregroundStyle(Theme.inkSecondary) }
                }
                Spacer()
                Button("Run") {
                    optimizeStatus[task] = "Running…"
                    engine.run(task) { _, msg in optimizeStatus[task] = msg }
                }
                .disabled(task.needsHelper && !helper.isEnabled)
                .help(task.needsHelper && !helper.isEnabled ? "Needs the privileged helper" : "")
            }
        }
    }

    private var keepList: some View {
        List {
            if engine.keepList.isEmpty {
                Text("Right-click an item and choose Never Offer This Again to add it here.").foregroundStyle(Theme.inkSecondary)
            }
            ForEach(engine.keepList.sorted(), id: \.self) { path in
                HStack {
                    Text(path).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Remove") { engine.unkeep(path) }
                }
            }
            Button("Add Folder…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.allowsMultipleSelection = true
                if panel.runModal() == .OK { panel.urls.forEach(engine.keep) }
            }
        }
    }

    private var history: some View {
        List {
            Text("\(Format.bytes(engine.totalFreed)) freed in total").font(.headline).foregroundStyle(Theme.brand)
            ForEach(engine.history) { r in
                HStack {
                    Text(r.date.formatted(date: .abbreviated, time: .shortened))
                    Spacer()
                    Text("\(r.itemCount) items\(r.permanent ? " · permanent" : "")").foregroundStyle(Theme.inkSecondary)
                    Text(Format.bytes(r.bytes)).monospacedDigit().frame(width: 90, alignment: .trailing)
                }
            }
        }
    }

    // MARK: Actions

    private func setSelected(_ urls: [URL], _ on: Bool) {
        if on { selected.formUnion(urls) } else { selected.subtract(urls) }
    }

    private func scan() {
        scanning = true
        items = []
        selected = []
        let keep = engine.keepList
        let ids = Set(catalog.apps.map(\.bundleID).filter { !$0.isEmpty })
        DispatchQueue.global(qos: .userInitiated).async {
            let found = CleanupScanner.scan(keepList: keep, installedBundleIDs: ids) { step in
                DispatchQueue.main.async { scanStep = step }
            }
            DispatchQueue.main.async {
                items = found
                CleanupBoard.shared.itemCount = found.count
                // Pre-select safe categories only; review-only items stay unselected.
                selected = Set(found.filter { !$0.category.reviewOnly }.map(\.url))
                scanning = false
                scanStep = ""
            }
        }
    }

    private func clean() { clean(skippingBlocked: false) }

    private func clean(skippingBlocked: Bool) {
        var toClean = selectedItems
        if skippingBlocked {
            let blocked = Set(blockers.compactMap(\.bundleIdentifier))
            toClean.removeAll { $0.ownerBundleID.map(blocked.contains) ?? false }
        }
        engine.clean(toClean, permanently: permanent) { outcome in
            let removed = Set(outcome.removed)
            items.removeAll { removed.contains($0.url) }
            selected.subtract(removed)
            var msg = "Freed \(Format.bytes(outcome.freed))."
            if !outcome.failed.isEmpty {
                msg += "\n\(outcome.failed.count) items couldn't be removed:\n"
                    + outcome.failed.prefix(5).map { "\($0.0.lastPathComponent): \($0.1)" }.joined(separator: "\n")
            }
            result = msg
        }
    }
}
