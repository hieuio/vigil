# Vigil Ledgerly-inspired restyle — Design

**Date:** 2026-11-15  
**Status:** Approved (conversation)  
**Scope:** Full-app visual restyle (token-first, phased), following System appearance  
**Reference:** Ledgerly finance dashboard mock (layout/density/card language only — not a product clone)

## Decisions (locked)

| Topic | Choice |
|---|---|
| Scope | Full app restyle (shell + all pages), not shell-only |
| Appearance | Follow System (Settings › Appearance) |
| Brand accent | **Teal in dark**, **Vigil green in light** |
| Delivery | **A — Token-first, then pages** |

## Goals

- Borrow Ledgerly’s density: charcoal/off-white cards, active nav pill, KPI strip, large chart + side widgets, AI entry card in the sidebar footer.
- Keep Vigil’s job: live system monitoring (CPU, memory, processes, disks, etc.).
- Keep native macOS chrome: `NavigationSplitView`, toolbar, menu bar extra.
- Preserve existing observation patterns (do not re-bind `SystemMonitor` on `ContentView`).

## Non-goals

- Fake SaaS metrics (MRR, churn, cohorts, revenue).
- Custom web-like shell that abandons native sidebar/toolbar.
- Dark-only mode.
- Changing samplers, history schema, or helper/XPC behaviour.
- Cloning Ledgerly copy, workspace switcher, or board-pack folders.

## 1. Design tokens

Update `Theme.swift` (and call sites that hard-code colours):

| Token | Dark | Light |
|---|---|---|
| Window / canvas | Near-black | Soft off-white / system background |
| Card / tile | Charcoal elevated surface | Opaque light tile |
| Border | Low-opacity white hairline | Existing `tileBorder` family |
| Brand | Teal (Ledgerly-like) | Current Vigil green |
| Ink primary / secondary / muted | High-contrast ladder | Existing ladder, tuned if needed |

- Status colours (good / warning / critical) unchanged in meaning; always with icon + label.
- Metric series colours remain distinct; charts stay on **solid** tiles (no glass data surfaces).
- Glass remains only on floating controls (toolbar search, etc.), with existing availability fallbacks.

## 2. Shell

- **Sidebar:** denser rows; **active pill** (muted fill + brand-tinted icon); trailing counts kept.
- **Footer (bottom inset):** Ask AI promo card (wires to existing Ask AI) → trial/license badge → Settings (+ Help if we already have a target; else Settings only).
- **Top consumer** card kept; restyled to card language.
- **Status bar** kept (CPU / memory / pressure / process count); denser chrome only.
- **Toolbar:** ⌘K search kept; no finance date-range controls.

## 3. Summary (dashboard mapping)

| Ledgerly pattern | Vigil content |
|---|---|
| KPI strip (4) | CPU · Memory · GPU · Temperature — big value, sparkline, optional delta vs recent average when history exists |
| Large line chart | CPU / load history (live); second series only if we already have comparable history |
| Donut | Memory breakdown (App / Wired / Compressed) or power split when available |
| Movement / waterfall | Top apps by CPU or memory (existing top-apps data) |
| Cohort heatmap | **Out** — optional later: compact per-core heat strip |
| AI Insights list | Entry to Ask AI + results only after the user runs it (no fabricated insights) |

Page header: title + one-line hardware/uptime-style subtitle (not a billing date range).

## 4. Other pages (after Summary)

Shared card chrome first, then:

1. Performance — device list + detail cards; metric-coloured charts  
2. Processes — keep pills/row actions/inspector; denser styling  
3. Apps, Bluetooth, Cleanup, Disk space — surfaces/spacing only; no layout reinvention  
4. Menu bar panel — same tokens so it matches the window  

## 5. Rollout order

1. Tokens + shell  
2. Summary dashboard layout  
3. Performance  
4. Processes  
5. Remaining pages  
6. Menu bar panel polish  

Each phase should leave the app buildable and usable.

## 6. Testing

- Light and dark System appearance; accent switches green ↔ teal.  
- Sidebar: pages selectable; Ask AI + Settings reachable; top consumer updates.  
- Summary: KPIs and chart populate from live monitor; no hang from shell observing every tick.  
- Smoke: Performance, Processes, Ask AI sheet.  

## 7. Spec / DESIGN.md note

This restyle **overrides** the Tidix-equal-card Summary look and the single green brand in dark mode. Update `DESIGN.md` in the same effort when tokens land so agents don’t fight the new direction.
