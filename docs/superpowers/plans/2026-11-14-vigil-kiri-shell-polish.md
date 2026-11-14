# Vigil Kiri Shell Polish Implementation Plan

> **For agentic workers:** Implement task-by-task. Steps use checkbox syntax.

**Goal:** Add sidebar trailing counts, a bottom status bar, and Processes list polish inspired by Kiri.

**Architecture:** Thin observer subviews for counts/status (avoid ContentView observing SystemMonitor). Extend ChipPicker and ProcessTableRow; host status bar under NavigationSplitView.

**Tech Stack:** SwiftUI, existing Theme / SystemMonitor / AppCatalog / BluetoothManager.

**Spec:** `docs/superpowers/specs/2026-11-14-vigil-kiri-shell-polish-design.md`

## Global Constraints

- Keep brand green and solid tiles; no Kiri navy skin
- Do not reintroduce ContentView-wide `@EnvironmentObject SystemMonitor`
- Release build must succeed

---

### Task 1: Status bar + ChipPicker counts API

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/Components.swift`
- Modify: `Vigil/Sources/Vigil/Views/ContentView.swift`

- [x] Add `WindowStatusBar` observing monitor via EnvironmentObject (only that subview)
- [x] Host it under NavigationSplitView in ContentView
- [x] Extend `ChipPicker` with optional count + dot color per item

### Task 2: Sidebar counts

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/ContentView.swift`
- Create small badge helpers or inline observer views

- [x] Replace ProcessCountBadge with per-page `SidebarCountBadge`
- [x] Wire Performance (device count), Processes, Apps, Bluetooth, Disk, Cleanup (via shared board)

### Task 3: Processes polish

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/ProcessesView.swift`

- [x] Count-aware filter chips
- [x] Section headers already have counts — keep / clarify “—” wording if needed
- [x] Row Quit / Force Quit / More on hover or selection

### Task 4: Verify

- [x] `swift build -c release`
- [x] Launch app; smoke-check sidebar, status bar, Processes
