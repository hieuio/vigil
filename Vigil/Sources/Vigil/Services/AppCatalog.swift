import Foundation
import SwiftUI

/// Installed apps and startup items, loaded once and shared by Apps, app
/// details, Cleanup (to spot leftovers) and quick search.
final class AppCatalog: ObservableObject {
    static let shared = AppCatalog()

    @Published private(set) var apps: [InstalledApp] = []
    @Published private(set) var startupItems: [StartupItem] = []
    @Published private(set) var loading = false
    private var loaded = false

    func loadIfNeeded() { if !loaded { reload() } }

    func reload() {
        loading = true
        loaded = true
        DispatchQueue.global(qos: .utility).async {
            let apps = InstalledAppsScanner.scan()
            let items = StartupItemsScanner.scan(installedApps: apps)
            DispatchQueue.main.async {
                self.apps = apps
                self.startupItems = items
                self.loading = false
            }
            // Fill sizes after the list is visible so the Apps page stays responsive.
            let sized = apps.map { app -> InstalledApp in
                var copy = app
                copy.size = InstalledAppsScanner.directorySize(app.url)
                return copy
            }
            DispatchQueue.main.async { self.apps = sized }
        }
    }

    func reloadStartupItems() {
        let apps = self.apps
        DispatchQueue.global(qos: .utility).async {
            let items = StartupItemsScanner.scan(installedApps: apps)
            DispatchQueue.main.async { self.startupItems = items }
        }
    }

    func app(atPath path: String) -> InstalledApp? { apps.first { $0.url.path == path } }

    /// Apps outside the standard folders (e.g. run from Downloads) still get a details view.
    func appOrAdHoc(atPath path: String) -> InstalledApp? {
        if let a = app(atPath: path) { return a }
        let url = URL(fileURLWithPath: path)
        guard let bundle = Bundle(url: url) else { return nil }
        let info = bundle.infoDictionary ?? [:]
        return InstalledApp(url: url,
                            name: (info["CFBundleDisplayName"] ?? info["CFBundleName"]) as? String
                                ?? url.deletingPathExtension().lastPathComponent,
                            version: info["CFBundleShortVersionString"] as? String ?? "—",
                            bundleID: bundle.bundleIdentifier ?? "",
                            source: "Direct",
                            lastOpened: InstalledAppsScanner.lastUsed(url),
                            size: InstalledAppsScanner.directorySize(url),
                            developer: InstalledAppsScanner.developer(of: url, source: "Direct", info: info))
    }

    func removeApp(_ app: InstalledApp) { apps.removeAll { $0.id == app.id } }

    func update(_ item: StartupItem) {
        if let i = startupItems.firstIndex(where: { $0.id == item.id }) { startupItems[i] = item }
    }
}

/// Which page is showing and whether the app details drawer or quick search is open.
final class Navigator: ObservableObject {
    static let shared = Navigator()
    @Published var page: Page = .summary
    @Published var detailApp: InstalledApp?
    @Published var showQuickSearch = false
    /// Set by quick search so the target page can select the item.
    @Published var focusPID: pid_t?
    @Published var focusVolume: URL?

    func showDetails(forBundlePath path: String) {
        if let app = AppCatalog.shared.appOrAdHoc(atPath: path) { detailApp = app }
    }
}

enum Page: String, CaseIterable, Identifiable {
    case summary, performance, processes, apps, bluetooth, cleanup, agents, diskSpace
    var id: String { rawValue }

    var title: String {
        switch self {
        case .summary: return L("Summary")
        case .performance: return L("Performance")
        case .processes: return L("Processes")
        case .apps: return L("Apps")
        case .bluetooth: return L("Bluetooth")
        case .cleanup: return L("Cleanup")
        case .agents: return L("Agents")
        case .diskSpace: return L("Disk space")
        }
    }

    var icon: String {
        switch self {
        case .summary: return "square.grid.2x2"
        case .performance: return "waveform.path.ecg"
        case .processes: return "list.bullet.indent"
        case .apps: return "app.badge"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        case .cleanup: return "sparkles"
        case .agents: return "terminal"
        case .diskSpace: return "square.grid.3x3.square"
        }
    }

    var needsProcesses: Bool { self == .summary || self == .performance || self == .processes }
    var needsSensors: Bool { self == .summary || self == .performance }
}
