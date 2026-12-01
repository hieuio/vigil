import AppKit
import SwiftUI

/// Agents: chat history and git worktrees left by coding agents (Claude Code, Codex, Vigil's own Ask AI).
/// Chats are never preselected because they don't come back; only finished worktrees are.
struct AgentsView: View {
    @ObservedObject private var store = AgentStore.shared
    @State private var tab: AgentItem.Kind = .chats
    @State private var selected = Set<String>()
    @State private var expanded = Set<String>()
    @State private var confirm = false
    @State private var cleaning = false
    @State private var result: String?
    @State private var celebrate: (bytes: Int64, count: Int)?

    /// A project whose chat logs grew this much in a day gets a warning banner.
    private static let growthAlert: Int64 = 5_000_000_000

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(title: L("Agents"), subtitle: subtitle, page: .agents) {
                HStack(spacing: 8) {
                    if store.scanning {
                        ScanPulse()
                        Text(store.step).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    }
                    ScanButton(again: !store.items.isEmpty, disabled: store.scanning || cleaning) { store.scan() }
                }
            }

            ChipPicker(items: [(AgentItem.Kind.chats, "Chats"), (AgentItem.Kind.worktree, "Worktrees")],
                       counts: [.chats: store.items.filter { $0.kind == .chats }.count,
                                .worktree: store.items.filter { $0.kind == .worktree }.count],
                       selection: $tab)
                .fixedSize()

            summary
            if tab == .chats, let grower = fastestGrowing { growthBanner(grower) }

            VStack(spacing: 0) {
                list
                footer
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: store.scanning)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .tileSurface()
        }
        .padding(24)
        .onAppear { if !store.scanned { store.scan() } }
        .onChange(of: store.items) { applyDefaults($0) }
        .aiContext(.agents) { [store, selected] in AISnapshot.agents(store.items, selected: selected, scanned: store.scanned) }
        .alert(confirmTitle, isPresented: $confirm) {
            Button(tab == .chats ? "Delete Chats" : "Remove Worktrees", role: .destructive, action: clean)
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
        .alert("Agents cleanup finished", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("OK") {}
        } message: { Text(result ?? "") }
        .overlay {
            if let c = celebrate {
                CleanCelebration(bytes: c.bytes, detail: "\(c.count) item\(c.count == 1 ? "" : "s") cleaned up") {
                    celebrate = nil
                }
                .transition(.opacity)
            }
        }
    }

    // MARK: Data

    private var shown: [AgentItem] { store.items.filter { $0.kind == tab } }
    private var selectedItems: [AgentItem] { store.items.filter { selected.contains($0.id) && $0.isSelectable } }
    private func total(_ items: [AgentItem]) -> Int64 { items.reduce(Int64(0)) { $0 + $1.size } }

    private var subtitle: String {
        guard store.scanned else { return "Chat history and worktrees your coding agents leave behind" }
        let chats = store.items.filter { $0.kind == .chats }, trees = store.items.filter { $0.kind == .worktree }
        return "Chats \(Format.bytes(total(chats))) · worktrees \(Format.bytes(total(trees)))"
    }

    private var fastestGrowing: AgentItem? {
        store.items.filter { $0.kind == .chats && $0.recentBytes >= Self.growthAlert }.max { $0.recentBytes < $1.recentBytes }
    }

    private func applyDefaults(_ items: [AgentItem]) {
        let ids = Set(items.map(\.id))
        selected = selected.filter { ids.contains($0) }
        // Finished worktrees are the only thing Vigil picks for you.
        for i in items where i.kind == .worktree && i.level == .safe && i.isSelectable { selected.insert(i.id) }
    }

    // MARK: Summary

    @ViewBuilder private var summary: some View {
        if tab == .chats {
            let chats = shown
            let by = { (t: AgentItem.Tool) in total(chats.filter { $0.tool == t }) }
            HStack(spacing: Theme.gap) {
                tile("Chat history", Format.bytes(total(chats)), "Nothing here comes back once deleted")
                tile("Codex", Format.bytes(by(.codex)), "No automatic cleanup", color: AgentItem.Tool.codex.color)
                tile("Claude Code", Format.bytes(by(.claude)), "Removes old chats on its own after 30 days by default",
                     color: AgentItem.Tool.claude.color)
                tile("Vigil Ask AI", Format.bytes(by(.vigil)), "Ask AI no longer saves chats", color: Theme.brand)
            }
        } else {
            let trees = shown
            HStack(spacing: Theme.gap) {
                tile("Worktrees", Format.bytes(total(trees)), "\(trees.count) linked worktrees found")
                tile("Finished", Format.bytes(total(trees.filter { $0.level == .safe })), "Clean, and merged or empty",
                     color: Theme.brand)
                tile("Kept for you", "\(trees.filter { $0.level == .yours }.count)", "Uncommitted changes, never offered",
                     color: AgentItem.Level.yours.color)
                tile("Check first", "\(trees.filter { $0.level == .check }.count)", "Commits not in the main branch yet",
                     color: AgentItem.Level.check.color)
            }
        }
    }

    private func tile(_ title: String, _ value: String, _ note: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(Theme.inkMuted)
            Text(value).font(.system(size: 24, weight: .bold).monospacedDigit()).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(note).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(2)
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileSurface()
    }

    private func growthBanner(_ item: AgentItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(AgentItem.Level.check.color)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(item.title) wrote \(Format.bytes(item.recentBytes)) of chat logs in the last day")
                    .font(.callout.weight(.semibold))
                Text(item.level == .inUse
                     ? "It's still running, so Vigil can't clean it yet. A resumed thread that keeps spawning sub-agents is the usual cause."
                     : "A long-running thread or many sub-agents is the usual cause. Check it before it fills the disk.")
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
            }
            Spacer()
            Button("Show") { expanded.insert(item.id) }
                .actionStyle(.secondary).controlSize(.small)
        }
        .padding(12)
        .background(AgentItem.Level.check.color.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    // MARK: List

    @ViewBuilder private var list: some View {
        if store.scanning {
            ScanStage(title: "Looking through agent history",
                      steps: ScanStage.agentSteps,
                      current: store.step,
                      found: store.items.isEmpty ? nil : Format.bytes(store.items.reduce(0) { $0 + $1.size }),
                      foundCaption: "found last time",
                      detail: "Reading ~/.claude, ~/.codex and your git repositories",
                      tint: Theme.sidebarColor(.agents))
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
        } else if shown.isEmpty {
            if tab == .chats {
                EmptyState(icon: Icon.chats, title: "No agent chats found",
                           message: "Vigil looks in ~/.claude/projects and ~/.codex for chat history.")
            } else {
                EmptyState(icon: Icon.worktree, title: "No extra worktrees",
                           message: AgentScanner.hasGit
                           ? "Vigil checks repositories under \(CleanupScanner.projectRoots.prefix(4).joined(separator: ", ")) and more."
                           : "Install the Xcode command line tools so Vigil can ask git about worktrees.")
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    Text(tab == .chats
                         ? "Nothing is selected for you. Deleted chats can't be resumed."
                         : "Only finished worktrees are selected for you. Branches are always kept.")
                        .font(.caption).foregroundStyle(Theme.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                    ForEach(shown) { item in
                        Divider()
                        row(item)
                    }
                }
            }
        }
    }

    private func row(_ item: AgentItem) -> some View {
        let open = expanded.contains(item.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle("", isOn: Binding(get: { selected.contains(item.id) },
                                         set: { setSelected(item.id, $0) }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .disabled(!item.isSelectable)
                    .help(item.lockReason ?? "")
                Image(systemName: item.tool.symbol)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(item.tool.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    Text(item.detail).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                LevelBadge(level: item.level)
                Text(item.lastUsed.map(Self.relative) ?? "—")
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
                    .frame(width: 96, alignment: .trailing)
                Text(Format.bytes(item.size)).fontWeight(.semibold).monospacedDigit()
                    .frame(width: 84, alignment: .trailing)
                Image(systemName: Icon.disclosure).font(.caption.weight(.semibold)).foregroundStyle(Theme.inkMuted)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .contentShape(Rectangle())
            .onTapGesture { toggleExpanded(item.id) }

            if open {
                VStack(alignment: .leading, spacing: 4) {
                    detailLine("What it is", item.what)
                    detailLine("Does it come back", item.comesBack)
                    detailLine("How Vigil removes it", item.howRemoved)
                    if item.recentBytes > 0 { detailLine("Last 24 hours", "\(Format.bytes(item.recentBytes)) written") }
                    if let lock = item.lockReason { detailLine("Why it's locked", lock) }
                }
                .padding(.leading, 62)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .contextMenu {
            if case .trash(let url)? = item.removal {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            if case .gitWorktree(_, let path)? = item.removal {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([path]) }
            }
            if case .codexDelete(_, let files)? = item.removal, let first = files.first {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([first]) }
            }
        }
    }

    private func setSelected(_ id: String, _ on: Bool) {
        if on { selected.formUnion([id]) } else { selected.subtract([id]) }
    }

    private func toggleExpanded(_ id: String) {
        withAnimation(.easeOut(duration: 0.15)) {
            if expanded.contains(id) { expanded.subtract([id]) } else { expanded.formUnion([id]) }
        }
    }

    private func detailLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.caption).foregroundStyle(Theme.inkMuted).frame(width: 130, alignment: .leading)
            Text(value).font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    private static func relative(_ d: Date) -> String {
        Date().timeIntervalSince(d) < 60 ? "Now" : relativeFormatter.localizedString(for: d, relativeTo: Date())
    }

    // MARK: Footer and cleaning

    private var footer: some View {
        let picked = selectedItems.filter { $0.kind == tab }
        return HStack {
            Text(tab == .chats ? "Chats are deleted by each tool's own rules: Claude Code to the Trash, Codex permanently."
                               : "Removed with git, never forced. Space shared by APFS clones isn't freed.")
                .font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(2)
            Spacer()
            if cleaning { ScanPulse() }
            Text("\(Format.bytes(total(picked))) selected").monospacedDigit().foregroundStyle(Theme.brand)
                .rollingNumber(total(picked))
            Button { confirm = true } label: {
                Label(L("Clean") + "…", systemImage: Icon.clean).fontWeight(.semibold)
            }
            .actionStyle(.primary)
            .keyboardShortcut(.defaultAction)
            .disabled(picked.isEmpty || cleaning || store.scanning)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.tile)
        .overlay(alignment: .top) { Rectangle().fill(Theme.tileBorder).frame(height: 1) }
    }

    private var confirmTitle: String {
        let n = selectedItems.filter { $0.kind == tab }.count
        return tab == .chats ? "Delete \(n) chat group\(n == 1 ? "" : "s")?" : "Remove \(n) worktree\(n == 1 ? "" : "s")?"
    }

    private var confirmMessage: String {
        let picked = selectedItems.filter { $0.kind == tab }
        var lines = ["About \(Format.bytes(total(picked))) will be freed."]
        if tab == .chats {
            if picked.contains(where: { $0.tool == .codex }) {
                lines.append("Codex sessions are deleted permanently with codex delete and can't be resumed.")
            }
            if picked.contains(where: { $0.tool != .codex }) {
                lines.append("Claude Code transcripts go to the Trash.")
            }
        } else {
            lines.append("Each folder is removed with git worktree remove. Branches and commits stay in the repository.")
        }
        lines += picked.prefix(5).map { "• \($0.title)" }
        if picked.count > 5 { lines.append("• and \(picked.count - 5) more") }
        return lines.joined(separator: "\n")
    }

    private func clean() {
        let picked = selectedItems.filter { $0.kind == tab }
        cleaning = true
        store.clean(picked) { outcome in
            cleaning = false
            picked.forEach { selected.remove($0.id) }
            guard !outcome.failed.isEmpty else {
                celebrate = (outcome.freed, outcome.removed)
                return
            }
            var msg = "Freed about \(Format.bytes(outcome.freed)) from \(outcome.removed) item\(outcome.removed == 1 ? "" : "s")."
            msg += "\n\nNot removed:\n" + outcome.failed.prefix(6).map { "• \($0.0): \($0.1)" }.joined(separator: "\n")
            result = msg
        }
    }
}

private struct LevelBadge: View {
    let level: AgentItem.Level
    var body: some View {
        Text(level.label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(level.color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(level.color.opacity(0.13), in: Capsule())
            .help(level.meaning)
            .frame(width: 96, alignment: .leading)
    }
}

extension AgentItem.Level {
    var label: String {
        switch self {
        case .safe: return "Safe"
        case .check: return "Check first"
        case .yours: return "Your work"
        case .inUse: return "In use"
        }
    }

    var color: Color {
        switch self {
        case .safe: return Theme.brand
        case .check: return .orange
        case .yours: return .red
        case .inUse: return .blue
        }
    }

    var meaning: String {
        switch self {
        case .safe: return "Nothing would be lost: Vigil's own chats, or a worktree that is clean and merged."
        case .check: return "You might want it back: a past chat, or commits that aren't merged. Look first."
        case .yours: return "Has uncommitted changes. git won't remove it, and Vigil never forces it."
        case .inUse: return "A tool is using it right now, so it can't be cleaned yet."
        }
    }
}

extension AgentItem.Tool {
    var symbol: String {
        switch self {
        case .claude: return "asterisk"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .vigil: return "eye"
        case .git: return Icon.worktree
        }
    }

    var color: Color {
        switch self {
        case .claude: return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: return Color(white: 0.25)
        case .vigil: return Theme.brand
        case .git: return Color(red: 0.91, green: 0.40, blue: 0.24)
        }
    }
}
