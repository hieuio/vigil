# System Monitor for macOS — Feature Spec

Reference product: Tidix (tidix.app), v1.5.0 (Nov 7, 2026). This spec describes the observable feature set so an independent app with its own name and branding ("Vigil" in the sample code) can be built. Do not copy Tidix's name, icons, screenshots, or copy text.

## 1. Platform and principles

| Item | Requirement |
|---|---|
| OS | macOS 13+ |
| Architecture | Universal (Apple silicon + Intel) |
| Stack | Swift, native (AppKit/SwiftUI). No Electron, no third-party dependencies |
| Footprint | A fraction of one CPU core. Sampling runs in the background; pages redraw only while visible |
| Privacy | No telemetry. Monitoring data never leaves the Mac |
| Network use | Open-source builds: update check only (at most once per day). Commercial builds (`VIGIL_COMMERCIAL`): license service (activate / check / deactivate) plus updates |
| Offline | Commercial builds keep working up to 30 days after the last successful license check; open-source builds do not use seat licensing |
| Privileged helper | Optional, enabled in Settings. Needed for other users' processes, energy counters, signalling/renicing processes |

## 2. Navigation

- Sidebar with pages: Summary, Performance, Processes, Apps, Bluetooth, Cleanup, Disk space.
- Sidebar is customisable: show/hide pages, reorder by drag or ⌥⌘↑ / ⌥⌘↓ (licensed feature). Hidden pages still reachable via search, View menu, and keyboard shortcut.
- View menu page shortcuts follow sidebar order.
- Quick search: ⌘F or ⌘K, jumps to a process, app, or disk.
- Global keyboard shortcut to bring the app forward.
- Escape cancels every alert.

## 3. Pages

### 3.1 Summary
- Cards: CPU, memory, GPU, temperature, network, disk.
- Header stats: package power (W), CPU die temperature (°C), process count, thread count, "live" indicator.
- Top apps ranking by **network, CPU, memory, energy, or disk** over **1 h, 24 h, 7 d, or 30 d**, read from a locally stored history.

### 3.2 Performance
- One device list: CPU, memory, GPU, Neural Engine, each physical disk (with SMART status), each active network interface, power, thermals, battery.
- Selecting a device shows its live chart over **1, 5, or 30 minutes**, plus the apps using it most.
- CPU view: a graph per core.
- Intel Macs: physical cores, caches, base clock, CPU/GPU temperatures, GPU name. Readings with no source show "—".

### 3.3 Processes
- Process tree or flat list, with app icons.
- Grouping: Applications vs Background processes.
- Columns: PID, user/owner, CPU %, memory, threads, disk reads, disk writes, power draw (W), wakeups.
- Filters: apps, background processes, owner.
- Actions: Quit, Force Quit, quit whole tree, pause/resume, send signal, change priority, Sample.
- Inspector for the selected process with a "Show App Details" link.

### 3.4 Apps
- **Installed** tab: name, version, source (App Store / direct / system), last opened, Storage (total incl. files outside the bundle).
- **Startup items** tab: login items, launch agents/daemons, system extensions, drivers, kernel extensions; each linked to its owning app, with an on/off switch.

### 3.5 App details (drawer, opens from anywhere an app appears)
- Tabs: **Processes** (default), **Performance**, **Storage**, **Info**. Each tab loads only when shown.
- Info: state, last use, uptime, version, startup items added.
- Performance: live usage and up to 30 days of history.
- Storage: split into App, Preferences, Containers, Application Support, Caches, Logs, Other. "Clear caches" moves only caches to the Trash after confirmation, waits until the app quits, never touches sessions or cookies.
- Uninstall: moves the app and its related files to the Trash.

### 3.6 Bluetooth
- Connected and paired devices with type, signal (RSSI), battery.
- Connect, disconnect, rename, forget. Warn before forgetting the only keyboard.
- "Scan nearby" discovers Classic and Low Energy devices; pairs Classic devices.

### 3.7 Cleanup
- Finds reclaimable space: app and browser caches; package caches (npm, Cargo, etc.); project build folders (node_modules, DerivedData, …); leftovers of uninstalled apps; old logs and temp files; iOS simulators; old Homebrew versions.
- Build folders offered only next to their project file; never when Git-tracked or containing a repository or key.
- Review-only list (never auto-cleaned): virtual machines, large media files, old downloads, installers, Trash.
- Keep-list of folders never to offer; history of space freed per clean; optional permanent delete that skips the Trash; offer to quit an app that holds an item.
- Nothing moves to the Trash until the user confirms.
- Optimize: refresh Quick Look thumbnails, flush DNS cache, verify the startup disk (read-only).

### 3.8 Disk space
- Scans the disk and shows a treemap of tiles; hard links and APFS clones counted once.
- Multi-select tiles and move to Trash; folder tree browser; search within scan; export scan as CSV.

## 4. Settings
- Monitoring profiles: Power saving, Normal, Diagnostic (sampling rate / depth), with saved metrics history.
- Launch at login, keep running in background, show/hide Dock icon.
- Units preference.
- Appearance: Light / Dark / System, custom accent colour.
- Language: English, Spanish, French, German, switchable without restart.
- Permissions page: status of Bluetooth, Location (needed to read Wi-Fi network name), Full Disk Access, with a button to request each or open System Settings.
- Privileged helper toggle.

## 5. Licensing and updates
- One-time purchase, per-Mac seats. Re-activating the same Mac uses no extra seat. Deactivate in-app to free a seat immediately.
- Account page lists all keys for the purchase email.
- Merchant of record handles payment and tax (Tidix uses Paddle).
- Updates: check at most daily, install only with user consent and after signature verification. Notarized by Apple.

## 6. Data sources (implementation notes)

| Metric | macOS API |
|---|---|
| Per-core CPU | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` |
| Memory | `host_statistics64(HOST_VM_INFO64)`, `sysctl hw.memsize` |
| Processes | `proc_listallpids`, `proc_pidinfo(PROC_PIDTASKINFO)`, `proc_pid_rusage(RUSAGE_INFO_V4)` (disk I/O, energy, wakeups) |
| Network | `getifaddrs` + `if_data` byte counters |
| Disk usage | `URLResourceValues.volumeAvailableCapacityForImportantUsage` |
| Disk I/O, SMART | IOKit `IOBlockStorageDriver` statistics, `IONVMeSMARTInterface` |
| GPU | IOKit `IOAccelerator` `PerformanceStatistics` |
| Power, temps | IOKit `AppleSMC` keys (Intel) / IOReport + HID sensors (Apple silicon) |
| Battery | `IOPSCopyPowerSourcesInfo` |
| Bluetooth | `IOBluetooth` (Classic), `CoreBluetooth` (LE) |
| Installed apps | Spotlight `kMDItemContentType == com.apple.application-bundle`, `Bundle` info |
| Startup items | `SMAppService`, `~/Library/LaunchAgents`, `/Library/Launch*`, `systemextensionsctl` |
| History | Local SQLite / ring buffers, 30-day retention |

## 7. Build status

All five phases are implemented in `Vigil/` (not yet compiled; see its README for known limits):

1. Shell, Summary, Performance, Processes, Apps, Bluetooth, Settings.
2. App details drawer, 30-day SQLite history, top apps over time, ⌘K/⌘F quick search.
3. Privileged helper (SMAppService daemon over XPC), power via IOReport, GPU, temperatures, SMART.
4. Startup items, Cleanup (with Review, Optimize, keep list, history), Disk space treemap.
5. Runtime language switching (EN/ES/FR/DE), seat licensing with 30-day offline grace, signed daily-checked updates, notarization script.

Added beyond Tidix: **Ask AI** on every page (⌘J). It sends a text snapshot of the page to a locally installed agent the user picks (Claude Code, Codex, Cursor, Pi, Ollama or a custom command), run one-shot and read-only, and shows its recommendations. See the Vigil README.

Known gaps against this spec: other apps' SMAppService login items aren't listed; system/kernel extensions can't be toggled; Bluetooth rename is local only; Neural Engine shows power, not utilisation; translations don't yet cover every sentence.
