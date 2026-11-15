# Sidebar top consumer Implementation Plan

> **For agentic workers:** Implement task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fill the sidebar gap with a live “Using most CPU” card; keep Settings pinned at the bottom.

**Architecture:** Dedicated `SidebarTopConsumer` observes `SystemMonitor`. `ContentView` restores VStack: hugging page List → card → spacer → license → Settings. Main window always sets `wantsProcesses = true`.

**Tech Stack:** SwiftUI, existing `AppUsage` / `Navigator` / `Theme`

## Global Constraints

- Do not observe `SystemMonitor` from `ContentView` itself
- Settings stays at the bottom of the sidebar column
- No new dependencies

---

### Task 1: Sidebar shell layout

**Files:** `Vigil/Sources/Vigil/Views/ContentView.swift`

- [x] Restore VStack: `List` (brand + pages only) with `.fixedSize(horizontal: false, vertical: true)`
- [x] Below List: `SidebarTopConsumer`, `Spacer(minLength: 0)`, license badge, Settings button
- [x] Set `monitor?.wantsProcesses = true` while main window is up (replace page-only toggle in `applyPageNeeds`)

### Task 2: Top consumer card

**Files:** `Vigil/Sources/Vigil/Views/ContentView.swift` (or Components if preferred)

- [x] Add `SidebarTopConsumer` observing `SystemMonitor`
- [x] Rank apps by CPU; fall back to top process
- [x] Show icon, name, CPU %, memory; tap → details or Processes
- [x] Empty / loading copy when no rows yet

### Task 3: Verify

- [x] `scripts/bundle.sh` && `open build/Vigil.app`
- [x] Sidebar: pages packed at top, card in middle, Settings at bottom; card updates live
