# Disk space UI consistency Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Restyle Disk space so page chrome and treemap match Vigil’s Performance / Cleanup patterns without changing scan/select/trash behaviour.

**Architecture:** Single-file UI pass in `DiskSpaceView.swift`. Move actions into `PageHeader` trailing; use Performance-style outer padding + `HSplitView` (sidebar list | breadcrumb + treemap). Soften treemap fills to Theme metric washes with brand selection rings.

**Tech Stack:** SwiftUI, AppKit (`NSOpenPanel` / `NSWorkspace`), existing `Theme`, `PageHeader`, `Format`, `DiskScanner` / `DiskNode`

## Global Constraints

- Touch only `Vigil/Sources/Vigil/Views/DiskSpaceView.swift` (plus this plan’s commits)
- No new Theme tokens; reuse `Theme.brand`, `Theme.Metric.*`, `Theme.tile`, `Theme.tileBorder`, `Theme.inkSecondary`, `Theme.inkMuted`
- No glass on data surfaces; Export CSV uses `.glassButtonStyle()`
- Scanner / `DiskNode` / selection / trash / export behaviour unchanged
- Spec: `docs/superpowers/specs/2026-11-18-disk-space-ui-consistency-design.md`

## File map

| File | Role |
|---|---|
| `Vigil/Sources/Vigil/Views/DiskSpaceView.swift` | Page shell (`DiskSpaceView`) + `Treemap` visuals |

---

### Task 1: Page shell — header actions + Performance layout

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/DiskSpaceView.swift` (`body`, replace `toolbar`, `folderTree`)

**Interfaces:**
- Consumes: `PageHeader`, `Theme`, `monitor.volumes`, existing `scan` / `exportCSV` / `confirmTrash` / `filter` / `scanning` / `scanTarget`
- Produces: Actions live in `PageHeader` trailing; no separate `toolbar` view; split uses Performance-like padding

- [ ] **Step 1: Replace `body` layout**

Replace the outer `VStack` + `.padding(24)` so the header is padded like Performance and the split fills the rest. Move former toolbar controls into `PageHeader` trailing. Remove the `toolbar` property entirely after this step.

```swift
var body: some View {
    VStack(alignment: .leading, spacing: 0) {
        PageHeader(
            title: L("Disk space"),
            subtitle: root.map { "\(Format.bytes($0.size)) · \(scanner.filesScanned) files" }
                ?? "Scan a disk or folder to see what takes up space"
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
                .frame(width: 160)

                if scanning {
                    ProgressView().controlSize(.small)
                    Button("Stop") { scanner.cancel() }
                        .glassButtonStyle()
                } else {
                    Button(L("Scan"), action: scan)
                        .tint(Theme.brand)
                }

                if root != nil {
                    TextField(L("Search"), text: $filter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 160)
                }

                Button(L("Export CSV")) { exportCSV() }
                    .glassButtonStyle()
                    .disabled(root == nil)

                Button(L("Move to Trash") + "…") { confirmTrash = true }
                    .tint(Theme.brand)
                    .disabled(selected.isEmpty)
            }
        }
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 12)

        if let current {
            HSplitView {
                folderTree.frame(minWidth: 220, idealWidth: 280, maxWidth: 320)
                VStack(spacing: 0) {
                    breadcrumb(current)
                    Treemap(nodes: visibleChildren(current), selected: $selected) { node in
                        if node.isDirectory, !node.children.isEmpty {
                            self.current = node
                            selected = []
                        }
                    }
                    .id(refreshToken)
                }
                .frame(minWidth: 400)
            }
        } else {
            VStack(spacing: 12) {
                if scanning {
                    ProgressView().tint(Theme.brand)
                    Text(progress)
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Image(systemName: "square.grid.3x3.square")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.inkMuted)
                    Text("Pick a disk or folder and scan it to see what takes up space.")
                        .foregroundStyle(Theme.inkSecondary)
                    Text("Grant Full Disk Access in Settings for complete results.")
                        .font(.caption)
                        .foregroundStyle(Theme.inkMuted)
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
```

- [ ] **Step 2: Sidebar-style folder list**

Update `folderTree` to use `.listStyle(.sidebar)` and brand accent (same as Performance device list):

```swift
private var folderTree: some View {
    List(selection: Binding(get: { current?.url }, set: { url in
        if let url, let node = index[url] {
            current = node.isDirectory ? node : node.parent
            selected = node.isDirectory ? [] : [url]
        }
    })) {
        if let root {
            if filter.isEmpty {
                OutlineGroup([root], children: \.childrenOrNil) { node in
                    treeRow(node).tag(node.url)
                }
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
```

Keep `treeRow`, `breadcrumb`, `scan`, `trashSelected`, `exportCSV`, and helpers unchanged.

- [ ] **Step 3: Delete the old `toolbar` property**

Remove `private var toolbar: some View { ... }` entirely so there is no duplicate action row.

- [ ] **Step 4: Build check**

Run: `scripts/bundle.sh`  
Expected: build succeeds (exit 0). If the script is missing, use the project’s usual SwiftPM / Xcode build path and confirm compile success.

- [ ] **Step 5: Commit**

```bash
git add Vigil/Sources/Vigil/Views/DiskSpaceView.swift
git commit -m "$(cat <<'EOF'
Align Disk space page shell with Performance header and split.

EOF
)"
```

---

### Task 2: Treemap — soft Theme washes and selection ring

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/DiskSpaceView.swift` (`Treemap.tile`, `Treemap.color`, padding/gutter)

**Interfaces:**
- Consumes: `Theme.Metric`, `Theme.brand`, `Theme.tileBorder`, `Theme.inkMuted`, `Theme.inkSecondary`
- Produces: Quiet wash fills; folder colour = `Theme.Metric.disk`; selected = 2 pt brand ring; labels in primary/secondary ink

- [ ] **Step 1: Restyle `tile`**

Replace `Treemap.tile` with softer geometry, wash opacity, brand selection ring, and readable ink labels:

```swift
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
```

- [ ] **Step 2: Folder colour → Metric.disk**

In `color(for:)`, change the directory branch from `Theme.brand` to `Theme.Metric.disk.color`. Keep the existing file-extension mapping (video → memory, image → temperature, audio → system, archive → gpu, app → disk, default → inkMuted).

```swift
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
```

- [ ] **Step 3: Keep outer treemap padding**

Leave `.padding(6)` on the `GeometryReader` container so cells keep a small outer inset (bento gutter against the pane edge).

- [ ] **Step 4: Build check**

Run: `scripts/bundle.sh`  
Expected: build succeeds.

- [ ] **Step 5: Commit**

```bash
git add Vigil/Sources/Vigil/Views/DiskSpaceView.swift
git commit -m "$(cat <<'EOF'
Soften Disk space treemap with Theme metric washes.

EOF
)"
```

---

### Task 3: Manual verify

**Files:** none (run only)

- [ ] **Step 1: Launch app**

Run: `scripts/bundle.sh && open build/Vigil.app`  
(Adjust path if the bundle script writes elsewhere.)

- [ ] **Step 2: Visual checklist**

1. Open **Disk space** — no separate toolbar row under the title; Scan / volume / Export / Trash sit in the header.
2. Empty state still shows icon + Full Disk Access caption inside a tiled surface.
3. Scan Home (or a small folder) — sidebar-style list on the left, breadcrumb + quiet treemap on the right (soft colour washes, not a solid green wall).
4. Click / ⌘-click tiles — brand ring selection; double-click a folder drills in; breadcrumb navigates up.
5. Search filters the list; Export CSV still works; Move to Trash still confirms and removes.

- [ ] **Step 3: Done**

If anything fails the checklist, fix in `DiskSpaceView.swift` and amend only if the failed commit was created in this session and not pushed; otherwise a new fix commit.
