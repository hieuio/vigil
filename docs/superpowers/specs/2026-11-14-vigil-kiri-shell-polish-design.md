# Vigil shell polish (Kiri-inspired) — Design

**Date:** 2026-11-14  
**Status:** Draft for review  
**Scope:** Approach B — shell-wide (sidebar counts + bottom status bar + Processes polish)  
**Reference:** Kiri 0.1.13-dev Containers UI (patterns only; not a clone)

## Goal

Make Vigil’s window frame and Processes list feel denser and more scannable, borrowing Kiri’s information hierarchy patterns while keeping Vigil’s brand green, macOS 27 sidebar/toolbar model, and solid data tiles from `DESIGN.md`.

## Non-goals

- Full dark-theme restyle or Docker/Kiri visual clone
- Kubernetes-style sidebar toggles, Share column, yellow Share CTAs
- Redesigning Summary’s 3×2 card grid or Performance device list layout
- Changing monitoring/sampling behaviour (except UI observation already in place)

## Inspiration → Vigil mapping

| Kiri pattern | Vigil application |
|---|---|
| Sidebar item trailing counts | Trailing monospaced counts on pages that have a natural number |
| Bottom resource strip | Always-on status bar under content |
| Filter pills with counts + status dots | Processes All / Apps / Background chips show counts |
| Group row “N of N running” | Section headers Applications / Background with counts |
| Visible row actions | Quit / Force Quit / More on process rows (inspector kept) |

## 1. Sidebar counts

### Behaviour

Each visible sidebar page may show a trailing count in `Theme.inkSecondary`, `.caption.monospacedDigit()`, right-aligned.

| Page | Count source | When empty / loading |
|---|---|---|
| Summary | *(none)* | — |
| Performance | Number of performance devices/sections Vigil lists (same notion as device rows) | `0` or hide until monitor has data |
| Processes | `monitor.processes.count` | Live; may be `0` briefly |
| Apps | `AppCatalog.shared.apps.count` | Hide until catalog has loaded at least once |
| Bluetooth | Paired device count from `BluetoothManager` | `0` OK |
| Cleanup | Count of current scan result items | Hide until a scan has produced results |
| Disk space | `monitor.volumes.count` | Live |

Selected row: page title/icon keep brand accent; count stays muted (never brand-coloured).

### Implementation notes

- Extract a small `SidebarPageRow` (or equivalent) so only the badge subview observes `SystemMonitor` / catalogs — avoid reintroducing ContentView-wide monitor observation (hang fix).
- Prefer existing shared models (`SystemMonitor`, `AppCatalog`, `BluetoothManager`); do not add new samplers.

## 2. Bottom status bar

### Layout

- Height ~28–32 pt; hairline top border (`Theme.tileBorder`); opaque `Theme.tile` (or window background) — **no glass**.
- Placed under the `NavigationSplitView` (spans full window width: sidebar + detail), or under detail only if spanning proves awkward with split view — prefer **full width**.
- Left cluster (live): `CPU {pct}` · `Memory {used} / {total}` · pressure label (`Normal` / `High` / … using existing pressure wording).
- Middle (optional, if space): process count.
- Right: short helper hint if helper off (`Helper off`) and/or app short version from `Info.plist` — keep minimal; no Feedback button required.

### Behaviour

- Updates on monitor ticks without invalidating the sidebar shell (dedicated observer view, same pattern as `ProcessCountBadge`).
- Does not duplicate the menu bar extra’s job; menu bar stays glanceable outside the window. Status bar is for when the window is focused.
- Respects Reduce Motion / accessibility: text + optional status color, not color alone.

### Out of scope for v1 bar

- Click-to-navigate targets (can add later: click CPU → Performance)
- Sparkline mini charts in the bar

## 3. Processes polish

### Filter pills

Replace plain All / Apps / Background chips with **count-aware** pills:

- `All {n}` · `Apps {n}` · `Background {n}`
- Optional status dot: Apps = brand/green-ish running cue; Background = muted; All = none or neutral
- Reuse / extend `ChipPicker` rather than inventing a second chip system

### Section headers

When tree/sections are shown:

- `Applications — {n}`  
- `Background processes — {n}`  

Match existing collapsible sections; only the header copy gains counts.

### Row actions

On each process row (or on hover/selection if macOS density requires), show compact icon buttons:

1. **Quit** (apps) / omit or disable for non-apps where Quit is meaningless  
2. **Force Quit** (destructive styling)  
3. **More** → existing context actions (Sample, Reveal, Signals, etc.)

Keep the right-hand **ProcessInspector**; row actions are shortcuts, not a replacement.

Confirm Force Quit with the existing alert.

### Unchanged

- Sort columns, tree toggle, user filter, “No access” treatment  
- Inspector content and Sample / Quit / Force Quit there  

## 4. Visual tokens

No new palette. Use existing `Theme`:

- Counts / bar secondary text → `inkSecondary` / `inkMuted`
- Status dots → `Theme.Status` or metric colors already defined
- Hairlines → `tileBorder`
- Do **not** switch the app to Kiri’s navy/charcoal skin

## 5. Acceptance criteria

1. Sidebar shows correct trailing counts for Processes, Apps (after load), Bluetooth, Disk space, Performance; Summary has none; Cleanup only after scan results.
2. Bottom status bar visible whenever the main window is open; CPU and memory update live; no return of the ContentView hang (main thread not pegged by shell observation).
3. Processes filter pills show live counts; section headers show counts; Quit / Force Quit / More available on rows; Force Quit still confirms.
4. Light and dark appearance both readable; brand green selection unchanged.
5. Builds release; app launches; Processes and Summary remain usable.

## 6. Files likely touched

- `Views/ContentView.swift` — status bar host, sidebar row badges  
- `Views/ProcessesView.swift` — pills, headers, row actions  
- `Views/Components.swift` — `ChipPicker` / new `StatusBar` / `SidebarCount` helpers if needed  
- Possibly thin wrappers observing `AppCatalog` / Bluetooth for badges  
- `DESIGN.md` — short revision note pointing at this spec  

## 7. Open points (resolved for v1)

| Topic | Decision |
|---|---|
| Status bar under sidebar + detail vs detail only | Full width under split view |
| Cleanup count | Only after scan has results |
| Row actions always visible vs hover | Prefer always visible on selected row + reasonable density; if cramped, show on selection |
