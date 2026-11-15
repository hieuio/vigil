# Ledgerly-Inspired Vigil Restyle Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Restyle Vigil to Ledgerly-like density and card chrome (teal dark / green light brand), with a dashboard Summary, without cloning finance metrics or abandoning native macOS chrome.

**Architecture:** Token-first in `Theme.swift`, then shell (`ContentView` sidebar/footer), then Summary layout rewrite using existing `SystemMonitor` histories and `AppUsage`. Later pages only adopt shared surfaces/spacing. Keep `ContentView` free of `@EnvironmentObject SystemMonitor`.

**Tech Stack:** SwiftUI, AppKit colors via `Theme.dynamic`, Swift Charts / existing `Sparkline`, existing Ask AI popover.

**Spec:** `docs/superpowers/specs/2026-11-15-ledgerly-restyle-design.md`

## Global Constraints

- Appearance follows System (Settings › Appearance) — not dark-only
- Brand: teal in dark (`0x4FD1C5` family), Vigil green in light (`0x13985f` / `0x2fc27f`)
- No fake MRR / churn / cohort data
- Do not reintroduce ContentView-wide `@EnvironmentObject SystemMonitor`
- No new third-party dependencies
- Each task must leave `cd Vigil && scripts/bundle.sh` succeeding
- No XCTest suite in repo — verify with release bundle + manual smoke

## File map

| File | Role |
|---|---|
| `Vigil/Sources/Vigil/Views/Theme.swift` | Surfaces, brand, canvas, card helpers |
| `DESIGN.md` | Document override of Tidix/green-only dark brand |
| `Vigil/Sources/Vigil/Views/ContentView.swift` | Active nav pill, Ask AI footer card |
| `Vigil/Sources/Vigil/Views/Components.swift` | Optional `KPIStatCard`, status bar density |
| `Vigil/Sources/Vigil/Views/SummaryView.swift` | Dashboard layout |
| `Vigil/Sources/Vigil/Views/PerformanceView.swift` | Card chrome / spacing |
| `Vigil/Sources/Vigil/Views/ProcessesView.swift` | Density / surfaces |
| `Vigil/Sources/Vigil/Views/AppsView.swift`, `BluetoothView.swift`, `CleanupView.swift`, `DiskSpaceView.swift` | Light surface pass |
| `Vigil/Sources/Vigil/Views/MenuBarPanel.swift` | Match tokens |

---

### Task 1: Design tokens + DESIGN.md

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/Theme.swift`
- Modify: `DESIGN.md`

**Interfaces:**
- Produces: `Theme.brand` (teal dark / green light), `Theme.canvas` (optional), updated `Theme.tile` dark charcoal, keep `tileSurface()`

- [ ] **Step 1: Update brand and tile surfaces**

In `Theme.swift`, change:

```swift
static let canvas = dynamic(light: 0xf4f4f2, dark: 0x0b0b0c)
static let tile = dynamic(light: 0xfcfcfb, dark: 0x171718)
/// App accent: green in light, teal in dark (Ledgerly-inspired).
static let brand = dynamic(light: 0x13985f, dark: 0x4fd1c5)
```

Keep `Metric.cpu` returning `Theme.brand` so CPU follows the accent. Leave status + series colours as-is unless contrast fails in dark.

- [ ] **Step 2: Update DESIGN.md**

Add a short revision note under §7 (or new §8) stating: dark brand is teal; Summary moves to KPI strip + chart dashboard; Tidix equal 3×2 grid superseded for Summary.

- [ ] **Step 3: Build**

```bash
cd Vigil && scripts/bundle.sh
```

Expected: `Build succeeded` / `Built build/Vigil.app`

- [ ] **Step 4: Commit**

```bash
git add Vigil/Sources/Vigil/Views/Theme.swift DESIGN.md
git commit -m "Restyle Theme tokens: teal dark brand, denser charcoal tiles."
```

---

### Task 2: Shell — active pill + Ask AI footer

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/ContentView.swift`

**Interfaces:**
- Consumes: `Theme.brand`, `Theme.tile`, existing `AskAIButton` / open Settings
- Produces: sidebar rows with active background; footer Ask AI card above top consumer / license / Settings

- [ ] **Step 1: Active nav pill on page rows**

On each page `HStack` in the sidebar `List`, add:

```swift
.listRowBackground(
    RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(nav.page == p ? Theme.brand.opacity(0.14) : Color.clear)
        .padding(.horizontal, 6)
)
```

Selected icon already uses `Theme.brand`; keep trailing `SidebarCountBadge`.

- [ ] **Step 2: Ask AI promo card in `safeAreaInset` footer**

Above `SidebarTopConsumer` (or between consumer and license — prefer **above** top consumer so order is: Ask AI → Top consumer → license → Settings):

```swift
SidebarAskAICard(page: nav.page)
    .padding(.horizontal, 12)
    .padding(.top, 8)
```

Implement `SidebarAskAICard` in the same file (or `AskAIView.swift`):

```swift
struct SidebarAskAICard: View {
    let page: Page
    @ObservedObject private var prefs = Preferences.shared
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Vigil AI", systemImage: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.inkSecondary)
            Text("Get recommendations for \(page.title).")
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            if prefs.aiEnabled {
                Button("Ask AI…") { open = true }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brand)
                    .controlSize(.small)
                    .popover(isPresented: $open, arrowEdge: .trailing) {
                        AskAIPanel(page: page)
                    }
            } else {
                Text("Enable AI in Settings.")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileSurface()
    }
}
```

Do **not** observe `SystemMonitor` here.

- [ ] **Step 3: Build + smoke**

```bash
cd Vigil && scripts/bundle.sh && open build/Vigil.app
```

Check: selection pill, Ask AI card opens panel, page list still intact, Settings still at bottom.

- [ ] **Step 4: Commit**

```bash
git add Vigil/Sources/Vigil/Views/ContentView.swift Vigil/Sources/Vigil/Views/AskAIView.swift
git commit -m "Polish sidebar: active pill and Ask AI footer card."
```

---

### Task 3: Summary dashboard layout

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/SummaryView.swift`
- Modify: `Vigil/Sources/Vigil/Views/Components.swift` (add `KPIStatCard` if needed)

**Interfaces:**
- Consumes: `monitor.totalCPU`, `memory`, `gpus`, `cpuDie`, histories, `AppUsage.group`, existing `Sparkline` / `PageHeader`
- Produces: KPI strip + large CPU chart + memory donut/breakdown + top apps panel

- [ ] **Step 1: Add compact KPI card helper**

In `Components.swift`:

```swift
struct KPIStatCard: View {
    let title: String
    let value: String
    var delta: String? = nil
    var deltaPositive: Bool? = nil
    let metric: Theme.Metric
    let values: [Double]
    var maxValue: Double? = 1
    var interval: Double = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.inkMuted)
            Text(value)
                .font(.system(size: 22, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
            if let delta {
                Text(delta)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(deltaPositive == false ? Theme.Status.critical.color : Theme.brand)
            }
            Sparkline(values: values, maxValue: maxValue, interval: interval, color: metric.color)
                .frame(height: 36)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileSurface()
    }
}
```

Delta: compare latest sample vs mean of last N history points when `values.count >= 8`; otherwise omit delta.

- [ ] **Step 2: Rewrite `SummaryView` body layout**

Replace 3×2 equal `MetricCard` grid with:

1. `PageHeader` (keep `machineLine` subtitle)
2. `LazyVGrid` 4 columns: CPU, Memory, GPU, Temperature via `KPIStatCard`
3. `HStack` / `Grid`: wide CPU history chart card (reuse `Sparkline` taller or existing chart pattern from Performance) + memory breakdown card (App / Wired / Compressed as labelled rows or simple stacked bar if one already exists)
4. Keep **Top apps** section below (existing ranking UI)
5. Network + Disk: either two smaller cards under the chart row **or** fold into footer of chart — prefer two compact cards under top apps or beside top apps so we don’t drop data

Do not invent cohort heatmap. Ask AI stays in sidebar + toolbar (no fake insights list).

- [ ] **Step 3: Build + smoke Summary in light and dark**

```bash
cd Vigil && scripts/bundle.sh && open build/Vigil.app
```

Toggle Appearance in Settings; confirm brand green ↔ teal; Summary populates.

- [ ] **Step 4: Commit**

```bash
git add Vigil/Sources/Vigil/Views/SummaryView.swift Vigil/Sources/Vigil/Views/Components.swift
git commit -m "Restyle Summary as KPI strip and dashboard chart layout."
```

---

### Task 4: Performance page chrome

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/PerformanceView.swift`

- [ ] **Step 1: Apply denser padding / `tileSurface` consistency**

Ensure detail panels and device list rows use `Theme.tile` / hairlines consistently; selected device row can use brand tint at low opacity (same idea as sidebar pill). Do not change sampling or device model.

- [ ] **Step 2: Build + smoke Performance**

```bash
cd Vigil && scripts/bundle.sh && open build/Vigil.app
```

- [ ] **Step 3: Commit**

```bash
git add Vigil/Sources/Vigil/Views/PerformanceView.swift
git commit -m "Align Performance page surfaces with Ledgerly card chrome."
```

---

### Task 5: Processes page chrome

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/ProcessesView.swift`

- [ ] **Step 1: Density pass**

Keep filter pills, Quit / Force Quit / More, inspector. Tighten row vertical padding if oversized; ensure inspector uses `tileSurface` / Theme ink. No behaviour changes.

- [ ] **Step 2: Build + smoke Processes**

```bash
cd Vigil && scripts/bundle.sh && open build/Vigil.app
```

- [ ] **Step 3: Commit**

```bash
git add Vigil/Sources/Vigil/Views/ProcessesView.swift
git commit -m "Tighten Processes list density for restyle."
```

---

### Task 6: Remaining pages + menu bar

**Files:**
- Modify: `Vigil/Sources/Vigil/Views/AppsView.swift`
- Modify: `Vigil/Sources/Vigil/Views/BluetoothView.swift`
- Modify: `Vigil/Sources/Vigil/Views/CleanupView.swift`
- Modify: `Vigil/Sources/Vigil/Views/DiskSpaceView.swift`
- Modify: `Vigil/Sources/Vigil/Views/MenuBarPanel.swift`
- Modify: `Vigil/Sources/Vigil/Views/Components.swift` (`WindowStatusBar` if needed)

- [ ] **Step 1: Light surface pass**

Replace ad-hoc backgrounds with `Theme.tile` / `tileSurface` where cards exist; keep layouts. Menu bar mini tiles should use `Theme.tile` + `Theme.brand` accents.

- [ ] **Step 2: Status bar**

Slightly denser caption styling only; keep metrics.

- [ ] **Step 3: Full smoke**

```bash
cd Vigil && scripts/bundle.sh && open build/Vigil.app
```

Walk: Summary, Performance, Processes, Apps, Bluetooth, Cleanup, Disk, menu bar panel, Ask AI, light/dark.

- [ ] **Step 4: Commit**

```bash
git add Vigil/Sources/Vigil/Views/
git commit -m "Finish Ledgerly restyle pass on remaining pages and menu bar."
```

---

## Spec coverage checklist

| Spec section | Task |
|---|---|
| Tokens / brand teal-dark green-light | Task 1 |
| Shell active pill + Ask AI footer | Task 2 |
| Summary KPI / chart / memory / top apps | Task 3 |
| Performance | Task 4 |
| Processes | Task 5 |
| Other pages + menu bar | Task 6 |
| DESIGN.md override note | Task 1 |
| No ContentView monitor observe | All tasks |
| No fake finance metrics | Task 3 |

## Self-review notes

- No test-suite placeholders — verification is `scripts/bundle.sh` + smoke (matches repo reality).
- Ask AI card reuses `AskAIPanel`, does not fabricate insights.
- Cohort heatmap explicitly out of Task 3.
