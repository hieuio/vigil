// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Vigil",
    platforms: [.macOS(.v13)],
    targets: [
        // Shared between the app and the privileged helper: XPC protocol and process sampling types.
        .target(
            name: "VigilShared",
            path: "Sources/VigilShared"
        ),
        .executableTarget(
            name: "Vigil",
            dependencies: ["VigilShared"],
            path: "Sources/Vigil",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SystemConfiguration"),
                .linkedLibrary("sqlite3"),
                // Embeds Info.plist into the binary's __TEXT,__info_plist section so the
                // Bluetooth permission prompt works from `swift run` (no .app bundle).
                //
                // Tradeoff: SwiftPM refuses `unsafeFlags` in any package used as a
                // dependency, so Vigil can never be consumed by another package. That is
                // fine for an app; move shared code into VigilShared if that ever changes.
                //
                // The same Info.plist is also copied into the .app by scripts/bundle.sh.
                // Both paths read this one file — keep it the single source of truth.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                              "-Xlinker", "__info_plist", "-Xlinker", "Info.plist"])
            ]
        ),
        // Runs as root via SMAppService.daemon. Only exists inside the .app built by scripts/bundle.sh.
        .executableTarget(
            name: "VigilHelper",
            dependencies: ["VigilShared"],
            path: "Sources/VigilHelper"
        ),
        .testTarget(
            name: "VigilTests",
            dependencies: ["Vigil"],
            path: "Tests/VigilTests"
        )
    ]
)
