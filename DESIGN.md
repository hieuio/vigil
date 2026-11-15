# Vigil — UI/UX research and design direction

Researched 14 November 2026. Current macOS is 27 "Golden Gate" (released 14 September 2026, 27.2.1 on 9 November).

## 1. What changed in macOS design

| Release | What it did | What it means for Vigil |
|---|---|---|
| macOS 26 Tahoe (2025) | Introduced Liquid Glass: a translucent, light-bending layer for controls and navigation that floats above content. Floating sidebars, very rounded windows. | Glass belongs on the navigation/control layer only. Apple: "it is best reserved for the navigation layer that floats above the content"; "always avoid glass on glass"; a table view made of glass "would compete with other elements and muddy the hierarchy." |
| macOS 26 complaints | Bloomberg (May 2026): transparency and shadows "can make lists and other text-heavy areas harder to read… especially noticeable in Control Center, Finder, and apps with sidebars and dense lists." | A system monitor *is* dense lists and numbers. Readability beats translucency. |
| macOS 27 Golden Gate (2026) | A "slight redesign" that pulls back: a Liquid Glass transparency slider in System Settings › Appearance; more opaque glass that diffuses busy content; darker edges and brighter highlights for separation; **uniform toolbars**; **one corner radius for all windows** (the extra-round Tahoe corners are gone); **sidebars no longer float, they run edge to edge**; **coloured sidebar icons are back**; fewer icons in menus; clearer active vs inactive windows; **no Intel Mac support**. | Follow the system: native sidebar and toolbar, coloured sidebar symbols, solid content surfaces, inactive-window dimming. Keep macOS 13–15 and Intel working with fallbacks, since Golden Gate dropped Intel but Vigil supports it. |
| SwiftUI 2027 (WWDC26) | Apps pick up the refreshed glass with no code changes and follow the transparency slider. Custom glass can be marked `.interactive()` and is tuned for the pointer. New toolbar APIs: `visibilityPriority`, `ToolbarOverflowMenu`, pinned items. Menus default to fewer icons. | Use native containers so the system does the work. Use custom glass only for one or two floating controls. |

Sources: Apple, "Meet Liquid Glass" (WWDC25); Apple, "What's new in SwiftUI" (WWDC26); MacRumors macOS Golden Gate roundup; MacRumors, 10 May 2026 (citing Bloomberg).

## 2. How the leading system monitors present data

| App | Pattern worth copying |
|---|---|
| **iStat Menus 7.5** (Bjango) | Lives in the menu bar. Each item has a compact menu-bar readout and a detailed drop-down: per-core usage, history graphs, top apps per resource, P and E cores styled differently. **Rules** send notifications (for example CPU over 60% for more than 10 seconds, or low disk space). 7.5 adds Liquid Glass menus on macOS 27. Very configurable: what's shown, colours, order. |
| **Stats** (open source) | Free menu-bar monitor; the default recommendation in 2026 comparisons. Sets user expectations for a menu-bar presence. |
| **Tidix** (reference product) | A full window: sidebar pages, Summary cards, a device list with 1/5/30-minute charts, and "apps using it most" on every device. |

**Takeaway:** the category has two surfaces. There is a **glanceable menu-bar readout**, which iStat Menus and Stats are built around, and a **deep window**, which is Tidix's model. Vigil had only the window, so it now has both.

## 3. Dashboard patterns in 2026

- **Bento grid = hierarchy through size.** "If all tiles are the same size, you have a card layout with rounded corners, not a bento grid. Hierarchy comes from size variation." The old Summary had equal cards. It now has one large hero tile and smaller supporting tiles.
- **One message per small tile.** "If you are reducing font size inside small tiles to make content fit, the tile is doing too much."
- **16 pt gaps** keep tiles reading as one system: below 8 they merge, above 32 they feel scattered.
- **Glassy tiles fail contrast**, especially in dark mode. Grey text on translucent tiles often falls below 4.5:1. That's another reason data tiles stay solid.

## 4. Design decisions applied to Vigil

| # | Decision | Based on |
|---|---|---|
| 1 | **Content stays solid, controls float.** Tiles, tables and charts use opaque surfaces with a hairline border. Glass is used only on the floating toolbar controls and the live-status pill. On macOS 13–25 those fall back to the standard material. | Apple's navigation-layer rule; Golden Gate's readability pullback; bento contrast findings |
| 2 | **Bento Summary.** A hero CPU tile spans two columns with one large figure (≥48 pt) and a chart. Memory, GPU, temperature and power are smaller one-message tiles. Disks and battery sit in a third row. 16 pt gaps, 16 pt padding. | Bento size hierarchy; dataviz "exactly one hero figure per view" |
| 3 | **Native edge-to-edge sidebar with coloured symbols**, grouped into *Monitor* (Summary, Performance, Processes) and *Manage* (Apps, Bluetooth, Cleanup, Disk space). | Golden Gate sidebar and colour return |
| 4 | **Controls move into the toolbar** (time window, ranking metric and range), with priorities so they collapse correctly in narrow windows. | Uniform toolbars; WWDC26 toolbar APIs |
| 5 | **Charts rebuilt with Swift Charts.** 2 px line, about 10% area wash, hairline solid gridlines, hover crosshair with tooltip, y-axis on clean ticks, VoiceOver summary. Colour reserved for meaning. | Dataviz mark specs and interaction rules |
| 6 | **Status colours only for state**, always paired with an icon and label (good, warning, critical), never used for a series. Meters change colour by severity, and the unfilled track is a lighter step of the same hue. | Dataviz status rules |
| 7 | **Fixed categorical palette** for the only multi-series view, the power breakdown (CPU, GPU, Neural Engine, memory): slots 1–4 in fixed order, with a legend and direct labels. | Reference palette (validated adjacent-pair order) |
| 8 | **Menu bar extra.** A compact CPU and memory readout in the menu bar opens a small panel with live tiles, top apps, and buttons to open Vigil or quick search. You can turn it off in Settings. | iStat Menus / Stats category norm |
| 9 | **Inactive-window dimming** of the live indicator and accents, so the active window is obvious. | Golden Gate active-window emphasis; WWDC26 `appearsActive` guidance |
| 10 | **Live numbers use monospaced digits.** This deliberately differs from the dataviz default (proportional figures for big numbers): values here refresh every second, and proportional digits make the layout jitter. | Readability of live data |
| 11 | **Accessibility built in.** Reduce Motion turns off chart animation; charts have VoiceOver summaries; status uses icon plus text; hit targets are at least 24 pt. | HIG accessibility; dataviz accessibility pass |

## 5a. Shell polish from Kiri (14 Nov 2026)

Borrowed Kiri’s density patterns (not its Docker chrome): sidebar trailing counts, a solid bottom status bar (CPU / memory / pressure / process count), Processes filter pills with counts and status dots, section headers `Title — N`, and Quit / Force Quit / More on process rows. Spec: `docs/superpowers/specs/2026-11-14-vigil-kiri-shell-polish-design.md`.

## 5. Recommended next, not built yet

- **Rules / alerts** in the style of iStat Menus (for example "notify when CPU is above 80% for 30 s" or "disk below 10 GB"). This is the most-praised feature in the category and fits Vigil's existing history store.
- **Desktop and Notification Center widgets** (WidgetKit) for glanceable stats.
- **Customisable menu-bar readout** (which metrics, compact or full).

## 6. Caveats

- Liquid Glass APIs (`glassEffect`, `.glass` button style) need the macOS 26 SDK (Xcode 26 or later). They're behind `#available` and `#if compiler(>=6.2)` checks, so Vigil still builds with older Xcode and runs on macOS 13.
- The colour checker couldn't run in this environment (scripts are blocked). The palette is the reference palette as published, which its authors validated in both light and dark mode. I didn't re-validate it.

## 7. Revision after seeing the reference app (14 Nov 2026)

You shared screenshots of Tidix's own UI. Vigil now follows that layout, and it overrides decisions 2 and 3 above:

| Area | Now matches the reference |
|---|---|
| Overall | Green brand accent (light and dark follow the system), big bold page titles with a one-line subtitle, quick search field with ⌘K in the toolbar, Settings pinned at the bottom of the sidebar, app name and icon at the top, process count badge on Processes. |
| Summary | Six equal cards in a 3×2 grid (CPU, Memory, GPU, Temperature, Network, Disk). Each has a big value, a chart in that metric's colour and three footer figures (for example User / System / Avg today; App / Wired / Compressed; Today / Last 7 days / Last 30 days). Below: Top apps with Network, CPU, Memory, Energy and Disk tabs, a range menu and "Show all N processes ›". |
| Performance | Device list grouped into Compute, Storage, and Network & power. Each row shows a live value and a mini chart. The CPU detail has User, System and Utilization; a two-line User/System chart; performance and efficiency cores with a mini chart each; and a "CPU use by app" table (processes, CPU, threads, CPU time, plus an "Other processes" row). Chart window is 1, 5 or 30 min in the toolbar. |
| Processes | All, Apps and Background chips; a Process tree toggle (on by default); a user menu; and a filter field. The table has collapsible Applications and Background processes sections, a CPU bar, and "No access" for processes macOS won't report. The inspector shows Sample, Quit and Force Quit, a CPU chart, status, parent, UID, start time, uptime, CPU time, CPU and RAM share, and path. |
| Apps | "N of N apps · size", Installed and Startup underline tabs, filter field, Refresh. Source shows the developer from the code signature. |
| Bluetooth | "Controller on <Mac>", Bluetooth Settings… and Refresh. Connected, Paired-not-connected and Nearby sections with Device / Signal / Battery columns, left and right earbud batteries, Connect/Disconnect, and a ⋯ menu. |

Kept from the research: data stays on solid surfaces with glass only on floating controls; status uses an icon and text, not colour alone; hover tooltips; VoiceOver descriptions; Reduce Motion support.

Differs on purpose: each metric keeps its own colour everywhere, as in the reference. To stay readable for colour-blind users, the colours come from the validated palette, and every chart sits next to a text label.

## 8. Ledgerly-inspired restyle (15 Nov 2026)

Revision note: **dark-mode brand accent is teal** (`Theme.brand` dark `0x4fd1c5`; light stays Vigil green `0x13985f`). **Summary** is moving to a KPI strip plus chart dashboard layout; the Tidix-style **equal six-card 3×2 grid described in §7 for Summary is superseded** for that page (tokens and docs only in this pass; layout follows in later tasks).
