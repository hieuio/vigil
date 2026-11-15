# Sidebar top consumer — Design

**Date:** 2026-11-15  
**Status:** Approved  
**Scope:** Fill the empty sidebar region between page list and Settings with one useful live card

## Goal

Keep Settings pinned at the bottom of the sidebar (per `DESIGN.md`) and replace the empty middle strip with a compact “top consumer” glance — the app or process using the most CPU right now.

## Non-goals

- Duplicating the bottom status bar (CPU / memory / pressure)
- Health-hint empty states as the primary content
- Full top-N lists or charts in the sidebar
- Changing sampling intervals or menu bar behaviour

## Layout

```
[ Vigil brand ]
[ page rows… ]
────────────────────────
[ Top consumer card ]   ← fills remaining height (top-aligned)
[ Trial / license ]     ← when applicable
[ Settings ]            ← pinned to column bottom
```

- Page `List` hugs its content (does not stretch into a void).
- Card + license + Settings sit below; a `Spacer` keeps Settings at the column bottom.
- Card uses a solid tile surface (`Theme.tile` / `tileSurface`), not glass.

## Card content

| Element | Detail |
|---|---|
| Caption | “Using most CPU” |
| Icon | App icon if bundled; otherwise executable icon |
| Name | App display name or process name, one line |
| Metrics | CPU % and memory, monospaced, muted |
| Empty | “Waiting for process data…” until the first sample |

**Ranking:** Prefer `AppUsage.group(processes)` sorted by CPU; if none qualify, fall back to the highest-CPU `ProcessRow` (skip pid 0 / kernel_task if present).

**Tap:** Bundle → `Navigator.showDetails(forBundlePath:)`. Bare process → set `focusPID`, go to Processes.

## Observation / performance

- Dedicated `SidebarTopConsumer` view observes `SystemMonitor` (same pattern as `SidebarCountBadge` / `WindowStatusBar`).
- Do **not** make `ContentView` an `@EnvironmentObject` of the monitor (avoids reintroducing the split-view rebuild hang).
- While the main window is open, keep `wantsProcesses = true` so the card stays live on every page (Summary / Performance / Processes already needed this).

## Out of scope for v1

- Memory / energy ranking toggle
- Quit / Force Quit on the card
- Click-through sparkline
