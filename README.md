<div align="center">

# Vigil

**A free Mac monitor and cleaner that explains itself.**

[![Swift](https://img.shields.io/badge/Swift-5.9-orange.svg)](https://swift.org)
[![macOS](https://img.shields.io/badge/macOS-13%2B-000000.svg)](https://www.apple.com/macos)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

[Website](https://vigil-hieu4km.pages.dev/) · [Download Vigil.dmg](https://vigil-hieu4km.pages.dev/download) · [Feature spec](SPEC.md)

</div>

Vigil watches your Mac — CPU, memory, disks, Bluetooth, apps — and shows what you can safely clean. Its rule is simple: **every item says what it is, whether it comes back, and where it goes.** Nothing is deleted blindly, and your own files are never ticked for you.

Native macOS app: Swift + SwiftUI, **zero third-party dependencies**, universal (Apple silicon + Intel), signed and notarized.

## Why Vigil

Most cleaners guess. Vigil explains:

- **Safe / Check first / Your files** — every cleanup item is marked, with a detail pane: what it is, whether it comes back, where it goes. Only *Safe* items are preselected.
- **Real system monitoring** — per-core CPU tiles, memory, GPU, Neural Engine, SMART per disk, every temperature sensor, battery and power. 1 min to 30-day charts from local history.
- **Processes and apps** — table or tree view; quit, force quit, pause/resume, sample. App details with storage breakdown (caches, containers, support files) and uninstall.
- **AI agent cleanup** — the first cleaner that tidies up after coding agents: Claude Code and Codex chat histories, plus orphaned git worktrees. Uncommitted work is never touched.
- **Ask AI on every page** (⌘J) — sends a text snapshot of what you're looking at to the agent you pick (Claude Code, Codex, Cursor, Pi, Ollama or custom) and streams back ranked advice. Local via Ollama if you want data to stay on the Mac.
- **Disk space treemap** — squarified, hard links and APFS clones counted once, multi-select to Trash, CSV export.

## Install

**Download** — [Vigil.dmg](https://vigil-hieu4km.pages.dev/download) (macOS 13+, signed + notarized, no account).

**Build from source:**

```sh
git clone https://github.com/hieuio/vigil
cd vigil/Vigil
swift run -c release Vigil        # quick try, no privileged helper
# or a full .app bundle:
scripts/bundle.sh && open build/Vigil.app
```

Open `Package.swift` in Xcode to use the IDE. For signing, notarization and the privileged helper, see [Vigil/README.md](Vigil/README.md).

## The pages

| Page | What it does |
|---|---|
| Summary | CPU, memory, GPU, thermals, network, battery; top apps by network/CPU/memory over 1 h – 30 d |
| Performance | Per-core tiles, SMART per disk, power breakdown, every sensor; 1/5/30-min charts |
| Processes | Filter, sort, inspect; quit, force quit, pause/resume, sample, priority |
| Apps | Installed apps with storage; startup items (agents, daemons, extensions) with on/off switches |
| Bluetooth | Paired devices with signal and battery; scan nearby, pair, rename |
| Cleanup | Caches, build folders, leftovers, logs, simulators — each marked Safe / Check first / Your files, explained before deletion |
| Agents | Claude Code / Codex chat histories and git worktrees; locks anything uncommitted |
| Disk space | Treemap scan of any disk or folder, search, multi-select to Trash, CSV export |
| Ask AI | ⌘J on every page: snapshot + question to your agent, ranked answers |

Shortcuts: **⌘K** quick search · **⌘J** Ask AI · **⌘1…** pages · **⌥⌘M** (global) bring Vigil forward.

## Privacy

Vigil has no account, no telemetry SDK, and no "cloud cleaning". Monitoring history stays on your Mac (and can be turned off). Ask AI sends one text snapshot per question, only when you ask — and Ollama keeps even that local. Update checks hit your own update feed; the optional license server only exists in commercial builds compiled with `-DVIGIL_COMMERCIAL` and is never contacted by default builds.

## Documentation

| Doc | Purpose |
|---|---|
| [Vigil/README.md](Vigil/README.md) | Build, bundle, features, Ask AI, design, system APIs |
| [SPEC.md](SPEC.md) | Feature specification |
| [DESIGN.md](DESIGN.md) | UI/UX research and design decisions |
| [CONTRIBUTING.md](CONTRIBUTING.md) | How to contribute and run tests locally |

## Contributing

Issues and PRs are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md). Tests run with `swift test` inside `Vigil/`.

## License

[MIT](LICENSE) — free to read, build, fork and ship. The Vigil name and icon are © the author.

---

<div align="center">
Made with Swift. Every file explained. Nothing deleted blindly.

**[⭐ Star on GitHub](https://github.com/hieuio/vigil)** · **[Download for Mac](https://vigil-hieu4km.pages.dev/download)**
</div>
