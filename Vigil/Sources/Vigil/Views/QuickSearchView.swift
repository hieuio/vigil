import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VigilShared

/// ⌘K palette: jump to a page, a process, an app, or a disk.
struct QuickSearchView: View {
    @EnvironmentObject var monitor: SystemMonitor
    @ObservedObject private var nav = Navigator.shared
    @ObservedObject private var catalog = AppCatalog.shared
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    struct Result: Identifiable {
        enum Kind { case page(Page), process(ProcessRow), app(InstalledApp), disk(VolumeInfo) }
        let id: String
        let title: String
        let subtitle: String
        let icon: NSImage
        let kind: Kind
    }

    private var results: [Result] {
        let q = query.trimmingCharacters(in: .whitespaces)
        func match(_ s: String) -> Bool { q.isEmpty || s.localizedCaseInsensitiveContains(q) }
        var out: [Result] = []
        for p in Page.allCases where match(p.title) {
            out.append(Result(id: "page:\(p.rawValue)", title: p.title, subtitle: "Page",
                              icon: NSImage(systemSymbolName: p.icon, accessibilityDescription: nil) ?? NSImage(), kind: .page(p)))
        }
        guard !q.isEmpty else { return out }
        for a in catalog.apps where match(a.name) {
            out.append(Result(id: "app:\(a.url.path)", title: a.name, subtitle: "App · \(a.version)",
                              icon: NSWorkspace.shared.icon(forFile: a.url.path), kind: .app(a)))
        }
        for p in monitor.processes where match(p.name) || "\(p.pid)" == q {
            let icon = NSRunningApplication(processIdentifier: p.pid)?.icon ?? NSWorkspace.shared.icon(for: .unixExecutable)
            out.append(Result(id: "pid:\(p.pid)", title: p.name, subtitle: "Process \(p.pid) · \(p.user)", icon: icon, kind: .process(p)))
        }
        for v in monitor.volumes where match(v.name) {
            out.append(Result(id: "disk:\(v.url.path)", title: v.name, subtitle: "Disk · \(Format.bytes(v.available)) free",
                              icon: NSWorkspace.shared.icon(forFile: v.url.path), kind: .disk(v)))
        }
        return Array(out.prefix(40))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: Icon.search).font(.title3).foregroundStyle(Theme.brand)
                TextField("Search processes, apps, disks, pages", text: $query)
                    .textFieldStyle(.plain).font(.title3)
                    .focused($focused)
                    .onSubmit { open(at: highlighted) }
            }
            .padding(12)
            .floatingGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.tileHighlight, lineWidth: 1))
            .padding(12)
            ScrollViewReader { proxy in
                List(Array(results.enumerated()), id: \.element.id) { i, r in
                    HStack(spacing: 10) {
                        Image(nsImage: r.icon).resizable().frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.title).fontWeight(i == highlighted ? .semibold : .regular)
                            Text(r.subtitle).font(.caption).foregroundStyle(Theme.inkSecondary)
                        }
                        Spacer()
                        if i == highlighted {
                            Text("↩").font(.caption.weight(.semibold)).foregroundStyle(Theme.brand)
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(i == highlighted ? Theme.brand.opacity(0.16) : .clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { open(at: i) }
                    .listRowSeparator(.hidden)
                    .id(i)
                }
                .onChange(of: highlighted) { proxy.scrollTo($0) }
                .overlay {
                    if results.isEmpty {
                        EmptyState(icon: Icon.search, title: "No matches",
                                   message: "Try a process name, an app, a disk, or a page like Cleanup.")
                    }
                }
            }
            HStack(spacing: 14) {
                Text("↑↓ to move"); Text("↩ to open"); Text("esc to close")
                Spacer()
                Text(query.isEmpty ? "Type to search everything" : "\(results.count) results")
            }
            .font(.caption).foregroundStyle(Theme.inkMuted)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(Theme.tileBorder.opacity(0.6)).frame(height: 1) }
        }
        .frame(width: 520, height: 420)
        .onAppear { focused = true; catalog.loadIfNeeded(); monitor.wantsProcesses = true }
        // Sidebar top-consumer keeps processes live while the main window is open.
        .onChange(of: query) { _ in highlighted = 0 }
        .background(keys)
    }

    private var keys: some View {
        Group {
            Button("") { highlighted = min(highlighted + 1, max(results.count - 1, 0)) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") { highlighted = max(highlighted - 1, 0) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .opacity(0)
    }

    private func open(at index: Int) {
        guard results.indices.contains(index) else { return }
        switch results[index].kind {
        case .page(let p): nav.page = p
        case .process(let p): nav.focusPID = p.pid; nav.page = .processes
        case .app(let a): dismiss(); DispatchQueue.main.async { nav.detailApp = a }; return
        case .disk(let v): nav.focusVolume = v.url; nav.page = .performance
        }
        dismiss()
    }
}
