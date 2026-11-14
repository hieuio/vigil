import AppKit
import Foundation

/// Where an app's files live outside its bundle, split the way the app
/// details Storage tab shows them.
struct AppStorageBreakdown {
    enum Category: String, CaseIterable, Identifiable {
        case app = "App", preferences = "Preferences", containers = "Containers",
             support = "Application Support", caches = "Caches", logs = "Logs", other = "Other"
        var id: String { rawValue }
    }

    var sizes: [Category: Int64] = [:]
    var paths: [Category: [URL]] = [:]
    var total: Int64 { sizes.values.reduce(0, +) }

    static func compute(for app: InstalledApp) -> AppStorageBreakdown {
        var b = AppStorageBreakdown()
        let fm = FileManager.default
        let lib = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let id = app.bundleID
        let name = app.name

        func add(_ cat: Category, _ urls: [URL]) {
            let existing = urls.filter { fm.fileExists(atPath: $0.path) }
            guard !existing.isEmpty else { return }
            b.paths[cat, default: []] += existing
            b.sizes[cat, default: 0] += existing.reduce(0) { $0 + InstalledAppsScanner.directorySize($1) }
        }

        add(.app, [app.url])
        guard !id.isEmpty else { return b }
        add(.preferences, [lib.appendingPathComponent("Preferences/\(id).plist")]
            + matching(lib.appendingPathComponent("Preferences/ByHost"), prefix: id))
        add(.containers, [lib.appendingPathComponent("Containers/\(id)")]
            + matching(lib.appendingPathComponent("Group Containers"), contains: id))
        add(.support, [lib.appendingPathComponent("Application Support/\(id)"),
                       lib.appendingPathComponent("Application Support/\(name)")])
        add(.caches, [lib.appendingPathComponent("Caches/\(id)"),
                      lib.appendingPathComponent("Caches/\(name)")])
        add(.logs, [lib.appendingPathComponent("Logs/\(id)"), lib.appendingPathComponent("Logs/\(name)")])
        add(.other, [lib.appendingPathComponent("Saved Application State/\(id).savedState"),
                     lib.appendingPathComponent("HTTPStorages/\(id)"),
                     lib.appendingPathComponent("WebKit/\(id)")])
        return b
    }

    private static func matching(_ dir: URL, prefix: String? = nil, contains: String? = nil) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return items.filter { url in
            let n = url.lastPathComponent
            return (prefix.map { n.hasPrefix($0) } ?? false) || (contains.map { n.contains($0) } ?? false)
        }
    }

    /// Moves only cache folders to the Trash. Session and cookie stores
    /// (HTTPStorages, WebKit, Cookies) are never in `.caches`. Waits for the
    /// app to quit so it can't rewrite them mid-clear.
    static func clearCaches(_ b: AppStorageBreakdown, for app: InstalledApp,
                            completion: @escaping (Result<Int64, Error>) -> Void) {
        let caches = b.paths[.caches] ?? []
        let freed = b.sizes[.caches] ?? 0
        DispatchQueue.global(qos: .userInitiated).async {
            while NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
                    .contains(where: { !$0.isTerminated }) {
                Thread.sleep(forTimeInterval: 0.5)
            }
            do {
                for url in caches { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                DispatchQueue.main.async { completion(.success(freed)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }
}

/// App-level details shown in the Info tab.
struct AppInfoDetails {
    var isRunning: Bool
    var launchDate: Date?
    var startupItems: [StartupItem]

    static func load(for app: InstalledApp, startupItems: [StartupItem]) -> AppInfoDetails {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
        return AppInfoDetails(isRunning: !running.isEmpty,
                              launchDate: running.compactMap(\.launchDate).min(),
                              startupItems: startupItems.filter { $0.appPath == app.url.path })
    }
}
