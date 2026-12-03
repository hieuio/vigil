# Vigil

Native macOS system monitor — Swift + SwiftUI, no third-party dependencies, macOS 13+, universal (Apple silicon + Intel).

**Website:** https://vigil-hieu4km.pages.dev/ · **Download:** [Vigil.dmg](https://vigil-hieu4km.pages.dev/download)

**License:** [MIT](LICENSE). This repository ships as open source: all pages are unlocked and Vigil does not contact a license server unless you build with commercial seat licensing enabled.

| Doc | Purpose |
|-----|---------|
| [Vigil/README.md](Vigil/README.md) | Build, bundle, features, Ask AI, design |
| [SPEC.md](SPEC.md) | Feature specification (independent of any reference product branding) |
| [DESIGN.md](DESIGN.md) | UI/UX research and design decisions |
| [CONTRIBUTING.md](CONTRIBUTING.md) | How to contribute and run tests locally |

## Quick start

```sh
cd Vigil
swift run -c release Vigil
```

For a full `.app` with the privileged helper, see [Vigil/README.md](Vigil/README.md).

## Commercial / seat licensing (optional)

The default build is **open source** (`LicenseManager.seatLicensingEnabled == false`). To ship a build that uses the license server described in `LicenseManager.swift`, compile with:

```sh
swift build -c release -Xswiftc -DVIGIL_COMMERCIAL
```

Configure `serverURL`, `publicKey`, and your license server before distributing that variant.