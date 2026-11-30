# Contributing to Vigil

Thanks for helping improve Vigil. This project is released under the [MIT License](LICENSE).

## Setup

- macOS 13 or later, Xcode or Swift 5.9+ toolchain
- Clone the repo and run from the `Vigil` package directory:

```sh
cd Vigil
swift build
swift run Vigil
```

Release build:

```sh
swift run -c release Vigil
```

Full app bundle (helper included): `scripts/bundle.sh` — see [Vigil/README.md](Vigil/README.md).

## Guidelines

- Match existing Swift and SwiftUI style in the file you edit.
- No third-party dependencies without discussion in an issue first.
- `SPEC.md` describes observable behavior; `DESIGN.md` describes UI direction. Prefer small, focused changes.
- Do not commit secrets (`.env`, keys, provisioning profiles). Placeholders like `com.example.vigil` are intentional until you fork for distribution.

## Pull requests

1. Describe what changed and why.
2. Note how you tested (e.g. `swift build`, manual UI check on which page).
3. Keep unrelated refactors out of the same PR when possible.

## Reference products

Vigil is an independent implementation. Do not copy another product’s name, icons, screenshots, or marketing copy (see [SPEC.md](SPEC.md)).