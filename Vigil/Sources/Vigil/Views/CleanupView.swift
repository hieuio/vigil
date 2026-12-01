import AppKit
import SwiftUI

/// Cleanup, as in the glass redesign: a "Selected to clean" summary, the item
/// list beside a detail pane that explains the focused item, and a floating
/// Clean bar. Only Safe items are preselected.
struct CleanupView: View {
    @ObservedObject private var engine = CleanupEngine.shared
    @ObservedObject private var catalog = AppCatalog.shared
    @ObservedObject private var helper = HelperClient.shared
    @State private var tab: Tab = .clean
    @State private var items: [CleanupItem] = []
    @State private var selected = Set<URL>()
    @State private var focused: URL?
    @State private var scanning = false
    @State private var scanStep = ""
    @State private var foundBytes: Int64 = 0
    @State private var foundCount = 0
    @State private var permanent = false
    @State private var confirm = false
    @State private var blockers: [NSRunningApplication] = []
    @State private var result: String?
    @State private var optimizeStatus: [CleanupEngine.OptimizeTask: String] = [:]
    @State private var celebrate: (bytes: Int64, count: Int)?

    enum Tab: String, CaseIterable, Identifiable {
        case clean = "Clean", review = "Review", optimize = "Optimize", keep = "Keep list", history = "History"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(title: L("Cleanup"), subtitle: subtitle, page: .cleanup) {
                HStack(spacing: 8) {
                    if scanning {
                        ScanPulse()
                        Text(scanStep).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    }
                    ScanButton(again: !items.isEmpty, disabled: scanning, action: scan)
                }
            }

            ChipPicker(items: Tab.allCases.map { ($0, L($0.rawValue)) },
                       counts: [.review: items.filter { $0.category.reviewOnly }.count],
                       selection: $tab)
                .fixedSize()

            switch tab {
            case .clean where scanning, .review where scanning:
                cleanupScanStage
            case .clean:
                if !items.isEmpty { summary }
                listAndDetail(reviewOnly: false)
            case .review:
                listAndDetail(reviewOnly: true)
            case .optimize: panel { optimize }
            case .keep: panel { keepList }
            case .history: panel { history }
            }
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
        .overlay {
            if let c = celebrate {
                CleanCelebration(bytes: c.bytes,
                                 detail: "\(c.count) item\(c.count == 1 ? "" : "s") · \(permanent ? "deleted permanently" : "in the Trash")") {
                    celebrate = nil
                }
                .transition(.opacity)
            }
        }
    }

    private func panel<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .tileSurface()
    }

    // MARK: Data

    private var subtitle: String {
        items.isEmpty ? "Scan for caches, leftovers and reclaimable space"
                      : "\(items.count) items · \(Format.bytes(total(items))) found"
    }

    private var selectedItems: [CleanupItem] { items.filter { selected.contains($0.url) } }
    private func total(_ list: [CleanupItem]) -> Int64 { list.reduce(Int64(0)) { $0 + $1.size } }

    private var confirmMessage: String {
        let size = Format.bytes(total(selectedItems))
        var msg = permanent ? "\(size) will be deleted permanently. This can't be undone."
                            : "\(size) will be moved to the Trash."
        if selectedItems.contains(where: { $0.category == .simulators }) {
            msg += " Simulators are removed with xcrun simctl instead."
        }
        if !blockers.isEmpty {
            msg += "\n\nThese apps are open and use some of the items: " + blockers.compactMap(\.localizedName).joined(separator: ", ")
        }
        return msg
    }

    // MARK: Summary

    private var summary: some View {
        let picked = total(selectedItems)
        let found = total(items.filter { !$0.category.reviewOnly })
        return HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Selected to clean").font(.caption.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Format.bytes(picked))
                        .font(.system(size: 44, weight: .bold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .rollingNumber(picked)
                    Text("of \(Format.bytes(found)) found").foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
                categoryBar
                    .frame(height: 10)
                    .frame(maxWidth: 360)
                Text("Solid parts are selected. Faded parts stay.")
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 8) {
                ForEach(CleanupItem.Level.allCases, id: \.self) { level in
                    HStack(spacing: 8) {
                        Text(level.meaning).font(.caption).foregroundStyle(Theme.inkSecondary)
                            .lineLimit(1).truncationMode(.tail)
                        CleanupLevelBadge(level: level)
                    }
                }
            }
            .layoutPriority(-1)
        }
        .padding(20)
        .tileSurface()
    }

    /// One segment per category, sized by bytes; solid where selected, faded where not.
    private var categoryBar: some View {
        let list = items.filter { !$0.category.reviewOnly }
        let all = max(Double(total(list)), 1)
        let cats = CleanupItem.Category.allCases.filter { c in list.contains { $0.category == c } }
        return GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(cats) { c in
                    let inCat = list.filter { $0.category == c }
                    let on = Double(total(inCat.filter { selected.contains($0.url) }))
                    let off = Double(total(inCat)) - on
                    let width = max(geo.size.width - CGFloat(cats.count - 1) * 2, 0)
                    HStack(spacing: 0) {
                        Rectangle().fill(c.color).frame(width: width * on / all)
                        Rectangle().fill(c.color.opacity(0.25)).frame(width: width * off / all)
                    }
                    .help("\(c.rawValue): \(Format.bytes(Int64(on))) of \(Format.bytes(Int64(on + off))) selected")
                }
            }
            .clipShape(Capsule())
            // Segments glide as you tick and untick items.
            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: selected)
        }
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .accessibilityElement()
        .accessibilityLabel("Selected by category")
    }

    // MARK: Scanning

    private var cleanupScanStage: some View {
        ScanStage(title: "Looking for space you can free",
                  steps: ScanStage.cleanupSteps,
                  current: scanStep,
                  found: Format.bytes(foundBytes),
                  foundCaption: foundCount == 1 ? "in 1 item" : "in \(foundCount) items",
                  detail: "Nothing is removed until you review it",
                  tint: Theme.sidebarColor(.cleanup))
            .tileSurface()
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
    }

    // MARK: List + detail

    private func listAndDetail(reviewOnly: Bool) -> some View {
        let shown = items.filter { $0.category.reviewOnly == reviewOnly }
        return VStack(spacing: 10) {
            HStack(alignment: .top, spacing: Theme.gap) {
                itemList(shown, reviewOnly: reviewOnly)
                    .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .tileSurface()
                detailPane(shown.first { $0.url == focused } ?? shown.first)
                    .frame(width: 300)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            if !shown.isEmpty { cleanBar }
        }
        .frame(maxHeight: .infinity)
    }

    private func itemList(_ shown: [CleanupItem], reviewOnly: Bool) -> some View {
        let cats = CleanupItem.Category.allCases.filter { $0.reviewOnly == reviewOnly }
        return List {
            if items.isEmpty && !scanning {
                Text("Scan to find caches, build folders, leftovers and other space you can reclaim. Nothing is removed until you confirm.")
                    .foregroundStyle(Theme.inkSecondary)
            } else if shown.isEmpty && !scanning {
                Text(reviewOnly ? "Nothing to review." : "Nothing to clean. Check the Review tab for large files you might not need.")
                    .foregroundStyle(Theme.inkSecondary)
            } else {
                Text(reviewOnly ? "These are never selected for you. Check each one before removing it."
                                : "Right-click an item to never offer it again.")
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
            }
            ForEach(cats) { cat in
                let list = shown.filter { $0.category == cat }
                if !list.isEmpty {
                    Section {
                        ForEach(list) { item in itemRow(item) }
                    } header: {
                        HStack(spacing: 8) {
                            Toggle(isOn: Binding(get: { list.allSatisfy { selected.contains($0.url) } },
                                                 set: { setSelected(list.map(\.url), $0) })) {
                                Label(cat.rawValue, systemImage: cat.symbol)
                                    .font(.callout.weight(.semibold)).foregroundStyle(.primary)
                            }
                            .toggleStyle(.checkbox)
                            Spacer()
                            Text(Format.bytes(total(list))).monospacedDigit().foregroundStyle(Theme.inkSecondary)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func itemRow(_ item: CleanupItem) -> some View {
        let isFocused = item.url == (focused ?? items.first { $0.category.reviewOnly == item.category.reviewOnly }?.url)
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { selected.contains(item.url) },
                                     set: { setSelected([item.url], $0) }))
                .toggleStyle(.checkbox).labelsHidden()
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(item.note ?? AgentScanner.abbreviate(item.url.path))
                    .font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 6)
            CleanupLevelBadge(level: item.category.level)
            Text(Format.bytes(item.size)).monospacedDigit().frame(minWidth: 64, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { focused = item.url }
        .listRowBackground(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isFocused ? Theme.brand.opacity(0.12) : Color.clear)
                .padding(.horizontal, 6)
        )
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Never Offer This Again") { neverOffer(item) }
        }
    }

    @ViewBuilder private func detailPane(_ item: CleanupItem?) -> some View {
        if let item {
            let c = item.category
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: c.symbol)
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(c.color.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    CleanupLevelBadge(level: c.level)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.url.lastPathComponent).font(.headline).lineLimit(2)
                    Text(Format.bytes(item.size)).font(.system(size: 28, weight: .bold).monospacedDigit())
                }
                fact("What it is", c.whatItIs + (item.note.map { c == .buildFolders ? " Project: \($0)." : "" } ?? ""))
                fact("Does it come back?", c.comesBack, good: c.comesBackIsGood)
                fact("Goes to", goesTo(item))
                HStack(spacing: 8) {
                    RevealButton(urls: [item.url])
                    Button { neverOffer(item) } label: { Label("Never Offer", systemImage: Icon.neverOffer) }
                }
                .actionStyle(.secondary)
                .controlSize(.small)
                Spacer(minLength: 0)
            }
            .padding(Theme.tilePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .tileSurface()
        } else {
            EmptyState(icon: Icon.clean, title: "Nothing selected",
                       message: "Select an item to see what it is and whether it comes back.")
                .tileSurface()
        }
    }

    private func fact(_ title: String, _ text: String, good: Bool? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.inkMuted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if good == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.brand) }
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func goesTo(_ item: CleanupItem) -> String {
        switch item.category {
        case .simulators: return "Removed with xcrun simctl delete, so Xcode's simulator list stays correct. It doesn't go to the Trash."
        case .trash: return "Emptied permanently. This can't be undone."
        default: return permanent ? "Deleted permanently. It skips the Trash." : "The Trash, so you can put it back."
        }
    }

    /// Floating bar: selected size, Trash or permanent, and Clean.
    private var cleanBar: some View {
        let picked = selectedItems
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Format.bytes(total(picked))).font(.headline.monospacedDigit())
                    .rollingNumber(total(picked))
                Text("\(picked.count) item\(picked.count == 1 ? "" : "s") · \(permanent ? "deleted permanently" : "to the Trash")")
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
            }
            Toggle("Delete permanently", isOn: $permanent)
                .toggleStyle(.switch).controlSize(.small)
            Button {
                blockers = engine.blockingApps(for: picked)
                confirm = true
            } label: {
                Label(L("Clean") + "…", systemImage: Icon.clean).fontWeight(.semibold).frame(minWidth: 90)
            }
            .actionStyle(permanent ? .destructive : .primary)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(picked.isEmpty)
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .floatingGlass(in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.tileHighlight, lineWidth: 1))
        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
        .frame(maxWidth: .infinity)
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
                Button {
                    optimizeStatus[task] = "Running…"
                    engine.run(task) { _, msg in optimizeStatus[task] = msg }
                } label: { Label("Run", systemImage: Icon.run) }
                .actionStyle(.secondary)
                .controlSize(.small)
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
                    IconButton(Icon.remove, help: "Remove from Keep list") { engine.unkeep(path) }
                }
            }
            Button {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.allowsMultipleSelection = true
                if panel.runModal() == .OK { panel.urls.forEach(engine.keep) }
            } label: { Label("Add Folder…", systemImage: Icon.add) }
            .actionStyle(.secondary)
            .controlSize(.small)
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

    private func neverOffer(_ item: CleanupItem) {
        engine.keep(item.url)
        items.removeAll { $0.url == item.url }
        selected.remove(item.url)
        if focused == item.url { focused = nil }
        CleanupBoard.shared.update(with: items)
    }

    private func scan() {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { scanning = true }
        foundBytes = 0
        foundCount = 0
        items = []
        selected = []
        focused = nil
        let keep = engine.keepList
        let ids = Set(catalog.apps.map(\.bundleID).filter { !$0.isEmpty })
        DispatchQueue.global(qos: .userInitiated).async {
            let found = CleanupScanner.scan(keepList: keep, installedBundleIDs: ids, found: { bytes, count in
                DispatchQueue.main.async { foundBytes = bytes; foundCount = count }
            }) { step in
                DispatchQueue.main.async { scanStep = step }
            }
            DispatchQueue.main.async {
                items = found.sorted { $0.size > $1.size }
                CleanupBoard.shared.update(with: found)
                // Only Safe items are preselected. Check first and Your files stay unticked.
                selected = Set(found.filter { $0.category.level == .safe && !$0.category.reviewOnly }.map(\.url))
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { scanning = false }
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
            if let f = focused, removed.contains(f) { focused = nil }
            CleanupBoard.shared.update(with: items)
            guard !outcome.failed.isEmpty else {
                celebrate = (outcome.freed, outcome.removed.count)
                return
            }
            var msg = "Freed \(Format.bytes(outcome.freed))."
            msg += "\n\(outcome.failed.count) items couldn't be removed:\n"
                + outcome.failed.prefix(5).map { "\($0.0.lastPathComponent): \($0.1)" }.joined(separator: "\n")
            result = msg
        }
    }
}
