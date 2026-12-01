import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DiskSpaceView: View {
    @EnvironmentObject var monitor: SystemMonitor
    @State private var root: DiskNode?
    @State private var current: DiskNode?
    @State private var selected = Set<URL>()
    @State private var scanning = false
    @State private var progress = ""
    @State private var filter = ""
    @State private var confirmTrash = false
    @State private var scanner = DiskScanner()
    @State private var scanTarget: URL = URL(fileURLWithPath: "/")
    @State private var refreshToken = 0
    /// URL → node, built once per scan so selection and search don't re-walk the tree.
    @State private var index: [URL: DiskNode] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(
                    title: L("Disk space"),
                    subtitle: root.map { "\(Format.bytes($0.size)) · \(scanner.filesScanned) files" }
                        ?? "Scan a disk or folder to see what takes up space",
                    page: .diskSpace
                ) {
                    HStack(spacing: 8) {
                        Menu(scanTarget.path == "/" ? "Startup disk" : scanTarget.lastPathComponent) {
                            ForEach(monitor.volumes) { v in Button(v.name) { scanTarget = v.url } }
                            Divider()
                            Button("Home folder") { scanTarget = FileManager.default.homeDirectoryForCurrentUser }
                            Button("Choose Folder…") {
                                let p = NSOpenPanel()
                                p.canChooseDirectories = true
                                p.canChooseFiles = false
                                if p.runModal() == .OK, let url = p.url { scanTarget = url }
                            }
                        }
                        .frame(minWidth: 100, idealWidth: 140, maxWidth: 180)

                        if scanning {
                            ScanPulse()
                            StopButton { scanner.cancel() }
                        } else {
                            ScanButton(again: root != nil, action: scan)
                        }
                    }
                }

                // Secondary actions only after a scan — keeps empty state clean and avoids
                // clipping Trash/Export beside the title.
                if root != nil {
                    HStack(spacing: 10) {
                        TextField(L("Search"), text: $filter)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 240)
                        Spacer(minLength: 0)
                        Button { exportCSV() } label: { Label(L("Export CSV"), systemImage: Icon.export) }
                            .actionStyle(.secondary)
                            .fixedSize()
                        Button { confirmTrash = true } label: { Label(L("Move to Trash") + "…", systemImage: Icon.trash) }
                            .actionStyle(.primary)
                            .disabled(selected.isEmpty)
                            .fixedSize()
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 12)

            if let current {
                HSplitView {
                    folderTree
                        .scrollContentBackground(.hidden)
                        .tileSurface()
                        .padding(.leading, 24).padding(.trailing, 6).padding(.bottom, 20)
                        .frame(minWidth: 240, idealWidth: 300, maxWidth: 340)
                    VStack(spacing: 0) {
                        breadcrumb(current)
                        Treemap(nodes: visibleChildren(current), selected: $selected) { node in
                            if node.isDirectory, !node.children.isEmpty {
                                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                                    self.current = node
                                    selected = []
                                }
                            }
                        }
                        .id(refreshToken)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        TreemapLegend()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .tileSurface()
                    .padding(.leading, 6).padding(.trailing, 24).padding(.bottom, 20)
                    .frame(minWidth: 380)
                    .glassAppear(2)
                }
            } else {
                VStack(spacing: 12) {
                    if scanning {
                        let parts = progress.components(separatedBy: " · ")
                        ScanStage(title: "Measuring \(scanTarget.path == "/" ? "your startup disk" : scanTarget.lastPathComponent)",
                                  steps: [],
                                  current: "",
                                  found: parts.first.flatMap { Int($0.components(separatedBy: " ").first ?? "") }
                                      .map { "\($0.formatted()) files" },
                                  foundCaption: "read so far",
                                  detail: parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : "Starting…",
                                  tint: Theme.sidebarColor(.diskSpace))
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    } else {
                        Image(systemName: Icon.diskMap)
                            .font(.system(size: 36, weight: .light))
                            .foregroundStyle(Theme.inkMuted)
                        Text("Pick a disk or folder and scan it to see what takes up space.")
                            .foregroundStyle(Theme.inkSecondary)
                        Text("Grant Full Disk Access in Settings for complete results.")
                            .font(.caption)
                            .foregroundStyle(Theme.inkMuted)
                        Button(action: scan) { Label(L("Scan"), systemImage: Icon.scan).fontWeight(.semibold) }
                            .actionStyle(.primary)
                            .controlSize(.large)
                            .padding(.top, 4)
                    }
                }
                .padding(Theme.tilePadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tileSurface()
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .aiContext(.diskSpace) { AISnapshot.diskSpace(root: root, current: current, volumes: monitor.volumes) }
        .destructiveConfirm(
            "Move \(selected.count) items to the Trash?",
            isPresented: $confirmTrash,
            confirmTitle: L("Move to Trash"),
            message: Format.bytes(selectedNodes.reduce(0) { $0 + $1.size }) + " will be moved to the Trash.",
            action: trashSelected
        )
    }

    private func breadcrumb(_ node: DiskNode) -> some View {
        var chain: [DiskNode] = []
        var n: DiskNode? = node
        while let x = n { chain.insert(x, at: 0); n = x.parent }
        return HStack(spacing: 4) {
            ForEach(chain) { c in
                Button(c.name) { current = c; selected = [] }.actionStyle(.link)
                if c !== chain.last { Image(systemName: Icon.disclosure).font(.caption2).foregroundStyle(Theme.inkMuted) }
            }
            Spacer()
            Text(Format.bytes(node.size)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.tileBorder.opacity(0.6)).frame(height: 1)
        }
    }

    private var folderTree: some View {
        List(selection: Binding(get: { current?.url }, set: { url in
            if let url, let node = index[url] {
                current = node.isDirectory ? node : node.parent
                selected = node.isDirectory ? [] : [url]
            }
        })) {
            if let root {
                if filter.isEmpty {
                    OutlineGroup([root], children: \.childrenOrNil) { node in treeRow(node).tag(node.url) }
                } else {
                    ForEach(index.values.filter { $0.name.localizedCaseInsensitiveContains(filter) }
                        .sorted { $0.size > $1.size }.prefix(300)) { node in
                        treeRow(node, showPath: true).tag(node.url)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accentColor(Theme.brand)
    }

    private func treeRow(_ node: DiskNode, showPath: Bool = false) -> some View {
        HStack {
            Image(nsImage: NSWorkspace.shared.icon(forFile: node.url.path)).resizable().frame(width: 16, height: 16)
            VStack(alignment: .leading) {
                Text(node.name).lineLimit(1)
                if showPath {
                    Text(node.url.deletingLastPathComponent().path)
                        .font(.caption2).foregroundStyle(Theme.inkMuted).lineLimit(1)
                }
            }
            Spacer()
            Text(Format.bytes(node.size)).monospacedDigit().foregroundStyle(Theme.inkSecondary)
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
            Button(L("Move to Trash") + "…") { selected = [node.url]; confirmTrash = true }
        }
    }

    private func visibleChildren(_ node: DiskNode) -> [DiskNode] {
        Array(node.children.filter { $0.size > 0 }.prefix(150))
    }

    private var selectedNodes: [DiskNode] { selected.compactMap { index[$0] } }

    private func scan() {
        progress = ""
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { scanning = true }
        root = nil
        current = nil
        selected = []
        let target = scanTarget
        let s = DiskScanner()
        scanner = s
        DispatchQueue.global(qos: .userInitiated).async {
            let tree = s.scan(target) { count, path in
                DispatchQueue.main.async { progress = "\(count) files · \(path)" }
            }
            let built = Dictionary(tree.flatten().map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
            DispatchQueue.main.async {
                root = tree
                current = tree
                index = built
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { scanning = false }
            }
        }
    }

    private func trashSelected() {
        for node in selectedNodes {
            guard (try? FileManager.default.trashItem(at: node.url, resultingItemURL: nil)) != nil else { continue }
            // Remove from the tree and shrink every ancestor.
            var p = node.parent
            p?.children.removeAll { $0 === node }
            while let x = p { x.size -= node.size; p = x.parent }
            for gone in node.flatten() { index[gone.url] = nil }
        }
        selected = []
        refreshToken += 1
    }

    private func exportCSV() {
        guard let root else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Disk space \(Date().formatted(date: .numeric, time: .omitted)).csv"
            .replacingOccurrences(of: "/", with: "-")
        if panel.runModal() == .OK, let url = panel.url {
            try? DiskScanner.csv(root).write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

/// Squarified treemap (Bruls et al.). Click selects, ⌘-click adds to the
/// selection, double-click opens a folder.
struct Treemap: View {
    let nodes: [DiskNode]
    @Binding var selected: Set<URL>
    let open: (DiskNode) -> Void

    var body: some View {
        GeometryReader { geo in
            let rects = Self.layout(nodes.map { Double($0.size) }, in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(nodes, rects)), id: \.0.url) { node, rect in
                    tile(node, rect)
                }
            }
        }
        .padding(6)
    }

    private func tile(_ node: DiskNode, _ rect: CGRect) -> some View {
        let isSelected = selected.contains(node.url)
        let gap: CGFloat = 2
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(color(for: node).opacity(isSelected ? 0.28 : 0.18))
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    isSelected ? Theme.brand : Theme.tileBorder,
                    lineWidth: isSelected ? 2 : 1
                )
            if rect.width > 60 && rect.height > 30 {
                VStack(alignment: .leading, spacing: 1) {
                    Text(node.name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(Format.bytes(node.size))
                        .font(.caption2)
                        .foregroundStyle(Theme.inkSecondary)
                }
                .padding(6)
            }
        }
        .frame(width: max(rect.width - gap, 0), height: max(rect.height - gap, 0))
        .offset(x: rect.minX + gap / 2, y: rect.minY + gap / 2)
        .help("\(node.url.path)\n\(Format.bytes(node.size))")
        .onTapGesture(count: 2) { open(node) }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) {
                if isSelected { selected.remove(node.url) } else { selected.insert(node.url) }
            } else {
                selected = [node.url]
            }
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) }
            if node.isDirectory { Button("Open") { open(node) } }
        }
    }

    private func color(for node: DiskNode) -> Color {
        if node.isDirectory { return Theme.Metric.disk.color }
        switch node.url.pathExtension.lowercased() {
        case "mov", "mp4", "mkv", "avi", "m4v": return Theme.Metric.memory.color
        case "jpg", "jpeg", "png", "heic", "raw", "psd": return Theme.Metric.temperature.color
        case "mp3", "m4a", "wav", "aiff", "flac": return Theme.Metric.system.color
        case "zip", "dmg", "pkg", "iso", "tar", "gz", "xip": return Theme.Metric.gpu.color
        case "app": return Theme.Metric.disk.color
        default: return Theme.inkMuted
        }
    }

    // MARK: Squarified layout

    static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
        let scale = Double(rect.width * rect.height) / total
        let areas = values.map { $0 * scale }
        var result = [CGRect](repeating: .zero, count: values.count)
        var free = rect
        var i = 0
        while i < areas.count {
            let short = Double(min(free.width, free.height))
            var row = [i]
            var j = i + 1
            while j < areas.count, worst(row.map { areas[$0] }, short) >= worst((row + [j]).map { areas[$0] }, short) {
                row.append(j)
                j += 1
            }
            free = place(row, areas, in: free, into: &result)
            i = j
        }
        return result
    }

    private static func worst(_ row: [Double], _ side: Double) -> Double {
        let s = row.reduce(0, +)
        guard s > 0, let mx = row.max(), let mn = row.min(), mn > 0 else { return .infinity }
        return max(side * side * mx / (s * s), (s * s) / (side * side * mn))
    }

    private static func place(_ row: [Int], _ areas: [Double], in free: CGRect, into result: inout [CGRect]) -> CGRect {
        let sum = row.reduce(0) { $0 + areas[$1] }
        if free.width >= free.height {
            let w = CGFloat(sum / Double(free.height))
            var y = free.minY
            for k in row {
                let h = CGFloat(areas[k]) / w
                result[k] = CGRect(x: free.minX, y: y, width: w, height: h)
                y += h
            }
            return CGRect(x: free.minX + w, y: free.minY, width: free.width - w, height: free.height)
        } else {
            let h = CGFloat(sum / Double(free.width))
            var x = free.minX
            for k in row {
                let w = CGFloat(areas[k]) / h
                result[k] = CGRect(x: x, y: free.minY, width: w, height: h)
                x += w
            }
            return CGRect(x: free.minX, y: free.minY + h, width: free.width, height: free.height - h)
        }
    }
}

/// What the treemap colours mean. Matches `Treemap.color(for:)`.
struct TreemapLegend: View {
    private let items: [(String, Color)] = [
        ("Folders & apps", Theme.Metric.disk.color),
        ("Videos", Theme.Metric.memory.color),
        ("Photos", Theme.Metric.temperature.color),
        ("Music", Theme.Metric.system.color),
        ("Archives & installers", Theme.Metric.gpu.color),
        ("Other files", Theme.inkMuted),
    ]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(items, id: \.0) { name, color in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color.opacity(0.55))
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(color, lineWidth: 1))
                        .frame(width: 11, height: 11)
                    Text(name).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.caption).foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Theme.tileBorder.opacity(0.6)).frame(height: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Colour key: folders and apps, videos, photos, music, archives and installers, other files")
    }
}
