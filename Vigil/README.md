# Vigil

A native macOS system monitor built from `../SPEC.md`. Swift + SwiftUI, no third-party dependencies, macOS 13+, universal (Apple silicon + Intel).

Licensed under [MIT](../LICENSE). Default builds from this repo are **open source**: all pages unlocked, no license server. For optional seat licensing, see [../README.md](../README.md) (`-DVIGIL_COMMERCIAL`).

## Run

Quick try (no helper, no launch at login):

```sh
cd Vigil
swift run -c release Vigil
```

Full app bundle with the privileged helper:

```sh
scripts/bundle.sh                                   # ad-hoc signed
open build/Vigil.app
```

Release build, signed and notarized:

```sh
SIGN_ID="Developer ID Application: You (TEAMID)" NOTARY_PROFILE=vigil scripts/bundle.sh
```

Or open `Package.swift` in Xcode and run the `Vigil` scheme.

## Before you ship

| What | Where |
|---|---|
| Bundle ID `com.hieu4km.vigil` | `Info.plist`, `Resources/com.hieu4km.vigil.helper.plist`, `Sources/VigilShared/HelperProtocol.swift` |
| Your Team ID (helper only accepts your signed app) | `HelperConstants.clientRequirement` |
| Update feed URL and public key | `Sources/Vigil/Services/UpdateChecker.swift` |
| License server URL and public key | `Sources/Vigil/Services/LicenseManager.swift` |
| App icon | Run `sh scripts/make-icns.sh` for `Resources/AppIcon.icns`; build `Resources/AppIcon.icon` in Icon Composer for Liquid Glass. See `Resources/Icon/README.md` |

Generate keys with `swift scripts/SignTool.swift keygen`. The same tool signs update archives (`sign-update`) and license tokens (`license-token`). You run the license server yourself (or wire `/activate`, `/check`, `/deactivate` to Paddle webhooks); the contract is documented at the top of `LicenseManager.swift`.

## Features

| Page | What it does |
|---|---|
| Summary | CPU, memory, GPU, thermals, network, each disk, battery; package power, CPU die temperature, process and thread counts; top apps by network, CPU, memory, energy or disk over 1 h / 24 h / 7 d / 30 d from local history |
| Performance | CPU (chip, P/E cores, cache, clock, per-core tiles), memory, GPU, Neural Engine, network interfaces, each disk with SMART, power breakdown, every temperature sensor, battery. 1 / 5 / 30 min charts and top apps per device. Missing readings show "—" |
| Processes | Table or tree; filters for apps, background and owner; CPU, memory, threads, disk read/write, power, wakeups. Quit, force quit, quit tree, pause/resume, signals, priority, sample, show in Finder, app details |
| Apps | Installed apps (version, source, last opened, storage). Startup items: launch agents, launch daemons, system extensions, kernel extensions, each linked to its app, with on/off switches where macOS allows |
| App details | Processes, Performance (live + 30-day history), Storage (App, Preferences, Containers, Application Support, Caches, Logs, Other) with Clear caches, Info (state, uptime, last use, startup items). Uninstall |
| Bluetooth | Paired devices with type, signal bars, battery; connect, disconnect, rename, forget (with only-keyboard warning). Scan nearby for Classic and Low Energy devices; pair Classic |
| Cleanup | App, browser and package caches; project build folders (only beside their project file, never Git-tracked or holding a repo or key); leftovers of uninstalled apps; old logs and temp files; unavailable simulators; old Homebrew versions. Review tab for VMs, large media, old downloads, installers, Trash. Every item is marked Safe, Check first or Your files and explained in a detail pane (what it is, whether it comes back, where it goes); only Safe items are preselected, so package caches and build folders are opt-in. Keep list, history, permanent delete, quit-blocking-apps prompt. Optimize: Quick Look, DNS, verify disk |
| Agents | Chat history and git worktrees left by coding agents. **Chats:** Claude Code (`~/.claude/projects`, per project; moved to the Trash, `~/.claude.json` kept), Codex (`$CODEX_HOME/sessions` and `archived_sessions`, per project; removed with `codex delete --force <id>`), and Vigil's own Ask AI transcripts. Never preselected; anything written in the last 2 minutes is locked; warns when a project wrote 5 GB or more in a day. **Worktrees:** linked worktrees of repos under the project roots, plus `~/.claude/worktrees` and `~/.codex/worktrees`. Uncommitted changes are locked; clean worktrees merged into the default branch are preselected; removal is `git worktree remove` (never `--force`) then `prune`, and branches are kept |
| Disk space | Scan a disk or folder; squarified treemap; hard links and APFS clones counted once; folder tree; search; multi-select (⌘-click) and move to Trash; CSV export |
| Settings | Monitoring profile, language (EN/ES/FR/DE, no restart), launch at login, background running, global shortcut, units, appearance + accent colour, Dock icon, sidebar order/visibility, history on/off, helper, permissions, license, updates, Ask AI agent |
| Ask AI (every page) | ✨ toolbar button or ⌘J. Sends a text snapshot of the current page (live numbers, top apps/processes, startup items, cleanup results, folder sizes, Bluetooth signal and batteries) to the agent you pick and streams back ranked recommendations. Suggested questions per page, free-text questions, "What was sent" view, Copy |

Shortcuts: ⌘K or ⌘F quick search · ⌘J Ask AI · ⌘1… pages · ⌥⌘↑/↓ move the current page in the sidebar · ⌥⌘M (global) bring Vigil forward.

## Ask AI

Uses an agent CLI you already have and are signed in to. Vigil finds it through your login shell's PATH and the usual install folders. Pick one in Settings › AI.

| Agent | How Vigil runs it (one-shot, read-only) |
|---|---|
| Claude Code | `claude -p --output-format text --permission-mode plan --disallowedTools Bash,Edit,Write,…` (prompt on stdin) |
| Codex | `codex exec --sandbox read-only --skip-git-repo-check --ephemeral -` |
| Cursor | `cursor-agent -p --mode ask --output-format text "<prompt>"` |
| Pi | `pi --print --no-tools --no-session --no-context-files` (prompt on stdin) |
| Ollama | `ollama run <model>`; the only option that keeps data on the Mac |
| Custom | Any command run with your login shell; prompt on stdin, answer on stdout |

Every run happens in an empty folder (`~/Library/Caches/Vigil/ai-workspace`), times out after 3 minutes, and can be stopped. Vigil never executes what the agent suggests. By default your user name, home folder and Mac name are replaced before sending. Each page builds its snapshot in `Services/AISnapshots.swift`; the prompt and runner are in `Services/AIAgent.swift`.

## Design

Follows the macOS 27 direction researched in `../DESIGN.md`: solid data tiles with glass only on floating controls, a layout matching the reference app (3×2 Summary cards, grouped Performance device list, Processes inspector, Bluetooth sections; see DESIGN.md §7), controls and ⌘K search in the toolbar, Swift Charts with hover tooltips, status shown as icon plus label plus colour, and a menu bar readout with a quick panel. Design tokens live in `Sources/Vigil/Views/Theme.swift`. Liquid Glass is used on macOS 26+ and falls back to standard materials on 13–25.

## How it reads the system

| Data | Source |
|---|---|
| CPU per core, memory | Mach host statistics |
| Processes, disk I/O, energy, wakeups | libproc + `proc_pid_rusage` (as root through the helper when on) |
| Per-app network (history) | `/usr/bin/nettop`, once a minute |
| Power (CPU, GPU, ANE, DRAM) | IOReport "Energy Model", loaded at runtime |
| GPU utilisation | IOAccelerator `PerformanceStatistics` |
| Temperatures | HID sensor services (Apple silicon), AppleSMC (Intel) |
| SMART, disk model | `diskutil info -plist` |
| Startup items | launchd plists, `launchctl print-disabled`, `systemextensionsctl`, `kmutil` |
| Bluetooth | IOBluetooth, CoreBluetooth, HID battery registry |
| History | SQLite at `~/Library/Application Support/Vigil/history.sqlite`, 30 days |

## Known limits

- **Not compiled here.** It was written without a Swift toolchain, so expect compiler errors to fix on the first build, mostly type mismatches in the private IOKit/IOReport bridges and SwiftUI availability.
- **Private APIs:** IOReport, HID temperature sensors and Bluetooth "forget" are undocumented. They're loaded defensively (the app shows "—" or does nothing if they vanish), but a future macOS can break them. They also rule out the Mac App Store.
- **Neural Engine** is shown as power draw. macOS has no public utilisation percentage.
- **Per-app GPU** isn't exposed, so the GPU page ranks apps by energy.
- **Bluetooth rename** is a name stored in Vigil. macOS has no public API to rename the remote device.
- **Login items** registered through SMAppService by other apps aren't listed; they need root access to the background task database.
- **System and kernel extensions** are read-only. Only System Settings can switch them.
- **Translations** cover navigation, settings and common actions. Longer sentences inside pages are still English.
- **Full Disk Access** is needed for complete Cleanup and Disk space results.

## Layout

```
Package.swift
Info.plist
Resources/                     helper launchd plist, entitlements, Icon/ (app icon layers + variants)
scripts/bundle.sh              build, sign, notarize the .app
scripts/make-icns.sh           render the app icon to AppIcon.icns
scripts/SignTool.swift         Ed25519 keys, update feed, license tokens
Sources/VigilShared/           ProcessSampler + XPC protocol (app and helper)
Sources/VigilHelper/main.swift root daemon
Sources/Vigil/
  VigilApp.swift               app entry, menus, background running
  Model/                       CPU, memory, network, disk, apps, battery, Bluetooth, sampling loop
  Services/                    helper client, history, power, thermals, SMART, startup items,
                               cleanup, disk scan, licensing, updates, preferences, translations
  Views/                       one file per page + app details, quick search, settings
```
