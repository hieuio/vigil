# Disk space UI consistency — Design

**Date:** 2026-11-18  
**Status:** Approved  
**Scope:** Restyle Disk space so page chrome and treemap match Vigil’s Performance / Cleanup patterns

## Goal

Disk space currently reads as a separate utility (loud solid-green treemap, standalone toolbar row). Bring it in line with the rest of Vigil: Performance-style split shell, Theme surfaces and metric colours, unchanged scan / select / trash behaviour.

## Non-goals

- New Theme tokens (reuse existing)
- Sidebar, Vigil AI card, or other pages
- Scanner / `DiskNode` / data-model changes
- New features (filters, alternate layouts, history)

## Approach

Mirror **Performance**: `PageHeader` with trailing actions + `HSplitView` (folder list | treemap detail). Soften the treemap to Theme washes and categorical metric colours.

## Page shell

| Element | Spec |
|---|---|
| Outer | `PageHeader` + `HSplitView`; horizontal/top padding 24 like Performance |
| Header trailing | Volume `Menu` · Scan / Stop (`.tint(Theme.brand)`) · search when a scan exists · Export CSV (`.glassButtonStyle()`) · Move to Trash… (brand tint, disabled when selection empty) |
| Left pane | ~280 pt; sidebar-style folder `List`; sizes in `Theme.inkSecondary`, monospaced digits |
| Right pane | Breadcrumb on `Theme.tile` with hairline bottom border; treemap fills remainder |
| Surfaces | Solid content (`tileSurface` / `Theme.tile`); no glass on data |
| Empty / scanning | Cleanup-style empty tile: icon + caption; `ProgressView` tinted with brand |

Remove the separate toolbar `HStack` under the header.

## Treemap

| Element | Spec |
|---|---|
| Fill | Soft wash (~0.18–0.28 opacity) over the tile background — not solid brand green |
| Folders | `Theme.Metric.disk` |
| File kinds | video → memory · image → temperature · audio → system · archive → gpu · app → disk · other → `Theme.inkMuted` |
| Borders | Hairline `Theme.tileBorder`; selected → 2 pt `Theme.brand` ring |
| Labels | Name in primary ink, size in secondary; only when cell is large enough (keep current size thresholds) |
| Geometry | Corner radius 6 continuous; small gutter between cells |

Interactions unchanged: click select, ⌘-click multi-select, double-click open folder, context menu (Show in Finder / Open).

## Behaviour (unchanged)

Scan target menu, cancelable scan, search filter of indexed nodes, CSV export, Move to Trash with confirmation, tree size updates after trash.

## Files

- `Vigil/Sources/Vigil/Views/DiskSpaceView.swift` only

## Success

Disk space looks and feels like Performance/Cleanup: same header/action pattern, quiet Theme-coloured map, no solid green wall, all existing actions still work.
