import AppKit
import Foundation
import ServiceManagement

struct StartupItem: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        case loginItem = "Login item"
        case userAgent = "Launch agent (you)"
        case globalAgent = "Launch agent (all users)"
        case daemon = "Launch daemon"
        case systemExtension = "System extension"
        case kernelExtension = "Kernel extension"
    }

    let kind: Kind
    let label: String
    let path: String?          // plist or bundle on disk
    let program: String?
    var appPath: String?       // owning .app, if we can tell
    var isEnabled: Bool
    let canToggle: Bool
    var id: String { "\(kind.rawValue):\(label)" }

    var appName: String? {
        appPath.map { FileManager.default.displayName(atPath: $0).replacingOccurrences(of: ".app", with: "") }
    }
}

/// Collects launchd jobs, system extensions, and third-party kexts.
/// Apple's own items are excluded. User agents toggle with `launchctl`
/// directly; daemons go through the helper; extensions are read-only.
enum StartupItemsScanner {
    static func scan(installedApps: [InstalledApp]) -> [StartupItem] {
        let byBundleID = Dictionary(installedApps.map { ($0.bundleID, $0.url.path) }, uniquingKeysWith: { a, _ in a })
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let userDisabled = disabledLabels(domain: "gui/\(getuid())")
        let systemDisabled = disabledLabels(domain: "system")

        var items: [StartupItem] = []
        items += launchd(dir: home + "/Library/LaunchAgents", kind: .userAgent, disabled: userDisabled, canToggle: true, apps: byBundleID)
        items += launchd(dir: "/Library/LaunchAgents", kind: .globalAgent, disabled: userDisabled, canToggle: true, apps: byBundleID)
        items += launchd(dir: "/Library/LaunchDaemons", kind: .daemon, disabled: systemDisabled,
                         canToggle: HelperClient.shared.isEnabled, apps: byBundleID)
        items += systemExtensions(apps: byBundleID)
        items += kernelExtensions()
        return items.sorted { ($0.kind.rawValue, $0.label) < ($1.kind.rawValue, $1.label) }
    }

    private static func launchd(dir: String, kind: StartupItem.Kind, disabled: Set<String>,
                                canToggle: Bool, apps: [String: String]) -> [StartupItem] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        return files.filter { $0.hasSuffix(".plist") }.compactMap { file in
            let path = dir + "/" + file
            guard let dict = NSDictionary(contentsOfFile: path) as? [String: Any],
                  let label = dict["Label"] as? String, !label.hasPrefix("com.apple.") else { return nil }
            let program = dict["Program"] as? String ?? (dict["ProgramArguments"] as? [String])?.first
            let associated = (dict["AssociatedBundleIdentifiers"] as? [String])?.first
                ?? (dict["AssociatedBundleIdentifiers"] as? String)
            var app = associated.flatMap { apps[$0] }
            if app == nil, let program, let r = program.range(of: ".app/") { app = String(program[..<r.lowerBound]) + ".app" }
            if app == nil {
                // Fall back to matching the label's reverse-DNS prefix to a bundle ID.
                app = apps.first { !$0.key.isEmpty && label.hasPrefix($0.key) }?.value
            }
            let isDisabled = disabled.contains(label) || (dict["Disabled"] as? Bool ?? false)
            return StartupItem(kind: kind, label: label, path: path, program: program, appPath: app,
                               isEnabled: !isDisabled, canToggle: canToggle)
        }
    }

    /// Parses `launchctl print-disabled <domain>`: lines like `"com.foo.bar" => disabled`.
    private static func disabledLabels(domain: String) -> Set<String> {
        let out = run("/bin/launchctl", ["print-disabled", domain])
        var labels = Set<String>()
        for line in out.split(separator: "\n") where line.contains("=> disabled") || line.contains("=> true") {
            if let first = line.firstIndex(of: "\""), let last = line[line.index(after: first)...].firstIndex(of: "\"") {
                labels.insert(String(line[line.index(after: first)..<last]))
            }
        }
        return labels
    }

    /// Parses `systemextensionsctl list` rows: `*  *  TEAMID  com.foo.ext (1.0/1)  Name  [activated enabled]`.
    private static func systemExtensions(apps: [String: String]) -> [StartupItem] {
        run("/usr/bin/systemextensionsctl", ["list"]).split(separator: "\n").compactMap { line in
            let cols = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count >= 6, let bundleID = cols[3].split(separator: " ").first.map(String.init),
                  bundleID.contains(".") else { return nil }
            let owner = apps.first { !$0.key.isEmpty && bundleID.hasPrefix($0.key) }?.value
            return StartupItem(kind: .systemExtension, label: bundleID, path: nil, program: cols[4],
                               appPath: owner, isEnabled: cols[5].contains("enabled"), canToggle: false)
        }
    }

    private static func kernelExtensions() -> [StartupItem] {
        run("/usr/bin/kmutil", ["showloaded", "--list-only", "--variant-suffix", "release"])
            .split(separator: "\n").compactMap { line in
                guard let id = line.split(separator: " ").first(where: { $0.contains(".") && !$0.contains("/") }),
                      !id.hasPrefix("com.apple.") else { return nil }
                return StartupItem(kind: .kernelExtension, label: String(id), path: nil, program: nil,
                                   appPath: nil, isEnabled: true, canToggle: false)
            }
    }

    /// Enables or disables a launchd job. Takes effect at next login/boot;
    /// for a user agent we also stop it now when disabling.
    static func setEnabled(_ item: StartupItem, _ enabled: Bool, completion: @escaping (Bool) -> Void) {
        switch item.kind {
        case .userAgent, .globalAgent:
            let domain = "gui/\(getuid())"
            let ok = runStatus("/bin/launchctl", [enabled ? "enable" : "disable", "\(domain)/\(item.label)"]) == 0
            if ok, !enabled { _ = runStatus("/bin/launchctl", ["bootout", "\(domain)/\(item.label)"]) }
            if ok, enabled, let path = item.path { _ = runStatus("/bin/launchctl", ["bootstrap", domain, path]) }
            completion(ok)
        case .daemon:
            HelperClient.shared.setLaunchDaemon(item.label, enabled: enabled) { ok in
                DispatchQueue.main.async { completion(ok) }
            }
        default:
            completion(false)
        }
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> String {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func runStatus(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
