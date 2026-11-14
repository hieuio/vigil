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
                // Embeds Info.plist so permission prompts work from `swift run`.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                              "-Xlinker", "__info_plist", "-Xlinker", "Info.plist"])
            ]
        ),
        // Runs as root via SMAppService.daemon. Only exists inside the .app built by scripts/bundle.sh.
        .executableTarget(
            name: "VigilHelper",
            dependencies: ["VigilShared"],
            path: "Sources/VigilHelper"
        )
    ]
)
