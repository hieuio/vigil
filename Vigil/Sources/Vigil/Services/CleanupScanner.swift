import AppKit
import Foundation

struct CleanupItem: Identifiable, Hashable {
    enum Category: String, CaseIterable, Identifiable {
        case appCaches = "App caches", browserCaches = "Browser caches", packageCaches = "Package caches",
             buildFolders = "Project build folders", leftovers = "Leftovers of uninstalled apps",
             logsAndTemp = "Old logs and temp files", simulators = "Unavailable iOS simulators",
             homebrew = "Old Homebrew versions",
             // Review only: never selected by default, never cleaned automatically.
             virtualMachines = "Virtual machines", largeMedia = "Large media files",
             oldDownloads = "Old downloads", installers = "Installers", trash = "Trash"
        var id: String { rawValue }
        var reviewOnly: Bool {
            [.virtualMachines, .largeMedia, .oldDownloads, .installers, .trash].contains(self)
        }
    }

    let category: Category
    let url: URL
    let size: Int64
    let note: String?
    /// Bundle ID of an app that must quit before this item is removed.
    let ownerBundleID: String?
    var id: URL { url }
}

/// Finds reclaimable space. Nothing is removed here; `CleanupEngine.clean`
/// does that only after the user confirms.
enum CleanupScanner {
    private static let fm = FileManager.default
    private static let home = fm.homeDirectoryForCurrentUser

    static let browserCacheDirs = [
        "Library/Caches/com.apple.Safari", "Library/Caches/Google/Chrome", "Library/Caches/Firefox",
        "Library/Caches/BraveSoftware", "Library/Caches/Microsoft Edge", "Library/Caches/company.thebrowser.Browser",
        "Library/Caches/company.thebrowser.dia",
    ]
    static let packageCacheDirs = [
        ".npm/_cacache", "Library/Caches/Yarn", "Library/pnpm/store", ".cargo/registry/cache",
        "Library/Caches/pip", ".gradle/caches", "Library/Caches/CocoaPods", "go/pkg/mod/cache",
        "Library/Caches/Homebrew", ".cache/huggingface/hub/.locks", "Library/Caches/org.swift.swiftpm",
    ]
    /// Folder name → the project file that must sit beside it.
    static let buildFolders: [String: [String]] = [
        "node_modules": ["package.json"], "target": ["Cargo.toml", "pom.xml"], ".build": ["Package.swift"],
        "build": ["build.gradle", "build.gradle.kts", "CMakeLists.txt"], ".next": ["package.json"],
        "dist": ["package.json"], "Pods": ["Podfile"], "__pycache__": [],
    ]
    static let projectRoots = ["Developer", "Projects", "Code", "code", "src", "dev", "Documents", "Desktop", "GitHub"]

    static func scan(keepList: Set<String>, installedBundleIDs: Set<String>,
                     found: ((Int64, Int) -> Void)? = nil,
                     progress: @escaping (String) -> Void) -> [CleanupItem] {
        var items: [CleanupItem] = []
        var runningTotal: Int64 = 0
        func add(_ c: CleanupItem.Category, _ url: URL, note: String? = nil, owner: String? = nil) {
            guard fm.fileExists(atPath: url.path), !isKept(url, keepList) else { return }
            let size = InstalledAppsScanner.directorySize(url)
            if size > 1_000_000 || c.reviewOnly && size > 0 {
                items.append(CleanupItem(category: c, url: url, size: size, note: note, ownerBundleID: owner))
                runningTotal += size
                found?(runningTotal, items.count)
            }
        }

        progress("Caches")
        let browser = Set(browserCacheDirs.map { home.appendingPathComponent($0).path })
        for url in children(home.appendingPathComponent("Library/Caches")) {
            let name = url.lastPathComponent
            if browser.contains(url.path) || name.hasPrefix("com.apple.") || name == "Homebrew" || name == "pip" { continue }
            add(.appCaches, url, owner: name.contains(".") ? name : nil)
        }
        for dir in browserCacheDirs {
            let url = home.appendingPathComponent(dir)
            add(.browserCaches, url, note: "Cache only. History, cookies and sessions are not touched.",
                owner: url.lastPathComponent.contains(".") ? url.lastPathComponent : nil)
        }

        progress("Package caches")
        for dir in packageCacheDirs { add(.packageCaches, home.appendingPathComponent(dir)) }

        progress("Build folders")
        add(.buildFolders, home.appendingPathComponent("Library/Developer/Xcode/DerivedData"))
        for root in projectRoots {
            for folder in findBuildFolders(in: home.appendingPathComponent(root), depth: 5) {
                add(.buildFolders, folder, note: folder.deletingLastPathComponent().lastPathComponent)
            }
        }

        progress("Leftovers")
        for url in leftovers(installed: installedBundleIDs) { add(.leftovers, url) }

        progress("Logs and temp files")
        let monthAgo = Date().addingTimeInterval(-30 * 86_400)
        for url in children(home.appendingPathComponent("Library/Logs")) where modified(url) < monthAgo {
            add(.logsAndTemp, url)
        }
        let threeDaysAgo = Date().addingTimeInterval(-3 * 86_400)
        for url in children(fm.temporaryDirectory) where modified(url) < threeDaysAgo { add(.logsAndTemp, url) }

        progress("Simulators")
        for (url, name) in unavailableSimulators() { add(.simulators, url, note: name) }

        progress("Homebrew")
        for url in oldHomebrewVersions() { add(.homebrew, url) }

        progress("Large files")
        for dir in ["Parallels", "Virtual Machines.localized",
                    "Library/Containers/com.utmapp.UTM/Data/Documents",
                    "Library/Containers/com.docker.docker/Data/vms"] {
            add(.virtualMachines, home.appendingPathComponent(dir))
        }
        let downloads = home.appendingPathComponent("Downloads")
        let quarterAgo = Date().addingTimeInterval(-90 * 86_400)
        for url in children(downloads) {
            let ext = url.pathExtension.lowercased()
            if ["dmg", "pkg", "iso", "xip"].contains(ext) { add(.installers, url) }
            else if modified(url) < quarterAgo { add(.oldDownloads, url) }
        }
        for dir in ["Movies", "Downloads", "Desktop"] {
            for url in largeFiles(in: home.appendingPathComponent(dir), over: 1_000_000_000) { add(.largeMedia, url) }
        }
        add(.trash, home.appendingPathComponent(".Trash"))

        // A file found twice (e.g. a large old download) is shown once, under the first category.
        var seen = Set<URL>()
        return items.filter { seen.insert($0.url).inserted }
    }

    // MARK: - Finders

    private static func children(_ dir: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantFuture
    }

    private static func isKept(_ url: URL, _ keep: Set<String>) -> Bool {
        keep.contains { url.path == $0 || url.path.hasPrefix($0 + "/") }
    }

    static func findBuildFolders(in root: URL, depth: Int) -> [URL] {
        guard depth > 0 else { return [] }
        var out: [URL] = []
        for child in children(root) {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                  !child.lastPathComponent.hasPrefix(".") || child.lastPathComponent == ".build" || child.lastPathComponent == ".next"
            else { continue }
            let name = child.lastPathComponent
            if let markers = buildFolders[name] {
                let project = child.deletingLastPathComponent()
                let hasMarker = markers.isEmpty || markers.contains { fm.fileExists(atPath: project.appendingPathComponent($0).path) }
                if hasMarker, isSafeBuildFolder(child, project: project) { out.append(child) }
                continue   // never descend into a build folder
            }
            out += findBuildFolders(in: child, depth: depth - 1)
        }
        return out
    }

    /// Never offer a build folder that holds a repository or a key, or that Git tracks.
    static func isSafeBuildFolder(_ folder: URL, project: URL) -> Bool {
        if fm.fileExists(atPath: folder.appendingPathComponent(".git").path) { return false }
        let keyExtensions: Set<String> = ["pem", "key", "p12", "pfx", "keystore", "jks", "mobileprovision"]
        for f in children(folder) {
            if keyExtensions.contains(f.pathExtension.lowercased()) || f.lastPathComponent.hasPrefix("id_rsa")
                || f.lastPathComponent == ".env" { return false }
        }
        return !isGitTracked(folder, project: project)
    }

    private static func isGitTracked(_ folder: URL, project: URL) -> Bool {
        // Only ask git if developer tools are installed; otherwise /usr/bin/git shows an install prompt.
        guard StartupItemsScanner.runStatus("/usr/bin/xcode-select", ["-p"]) == 0 else { return false }
        let out = StartupItemsScanner.run("/usr/bin/git", ["-C", project.path, "ls-files", "--", folder.lastPathComponent])
        return !out.isEmpty
    }

    /// Support folders named by reverse-DNS bundle IDs whose app is gone.
    private static func leftovers(installed: Set<String>) -> [URL] {
        let lib = home.appendingPathComponent("Library")
        let pattern = #"^[a-z0-9-]+\.[a-z0-9-]+\.[A-Za-z0-9.\-]+$"#
        var out: [URL] = []
        for sub in ["Application Support", "Containers", "Caches", "Saved Application State"] {
            for url in children(lib.appendingPathComponent(sub)) {
                let id = url.lastPathComponent.replacingOccurrences(of: ".savedState", with: "")
                guard id.range(of: pattern, options: .regularExpression) != nil,
                      !id.hasPrefix("com.apple."), !installed.contains(id),
                      !installed.contains(where: { id.hasPrefix($0 + ".") }),   // helper IDs like com.foo.app.helper
                      NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil else { continue }
                out.append(url)
            }
        }
        return out
    }

    private static func unavailableSimulators() -> [(URL, String)] {
        guard StartupItemsScanner.runStatus("/usr/bin/xcode-select", ["-p"]) == 0 else { return [] }
        let json = StartupItemsScanner.run("/usr/bin/xcrun", ["simctl", "list", "devices", "unavailable", "-j"])
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = root["devices"] as? [String: [[String: Any]]] else { return [] }
        return devices.values.flatMap { $0 }.compactMap { d in
            guard let path = d["dataPath"] as? String, let name = d["name"] as? String else { return nil }
            return (URL(fileURLWithPath: path).deletingLastPathComponent(), name)
        }
    }

    private static func oldHomebrewVersions() -> [URL] {
        guard let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: { fm.isExecutableFile(atPath: $0) })
        else { return [] }
        // "Would remove: /opt/homebrew/Cellar/foo/1.2.3 (12 files, 3MB)"
        return StartupItemsScanner.run(brew, ["cleanup", "--dry-run", "--prune=all"]).split(separator: "\n").compactMap { line in
            guard line.hasPrefix("Would remove: ") else { return nil }
            let rest = line.dropFirst("Would remove: ".count)
            let path = rest.components(separatedBy: " (").first ?? String(rest)
            return path.contains("/Cellar/") || path.contains("/Caskroom/") ? URL(fileURLWithPath: path) : nil
        }
    }

    private static func largeFiles(in dir: URL, over bytes: Int64) -> [URL] {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: keys,
                                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        for case let url as URL in e {
            if let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
               Int64(v.fileSize ?? 0) > bytes { out.append(url) }
        }
        return out
    }
}
