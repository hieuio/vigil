import AppKit
import Foundation

struct CleanRecord: Codable, Identifiable {
    let date: Date
    let bytes: Int64
    let itemCount: Int
    let permanent: Bool
    var id: Date { date }
}

/// Removes confirmed cleanup items and keeps the keep-list and the history of space freed.
final class CleanupEngine: ObservableObject {
    static let shared = CleanupEngine()

    @Published private(set) var history: [CleanRecord] = []
    @Published var keepList: Set<String> = [] { didSet { save() } }

    private let defaults = UserDefaults.standard

    init() {
        keepList = Set(defaults.stringArray(forKey: "cleanupKeepList") ?? [])
        if let data = defaults.data(forKey: "cleanupHistory"),
           let h = try? JSONDecoder().decode([CleanRecord].self, from: data) { history = h }
    }

    private func save() {
        defaults.set(Array(keepList), forKey: "cleanupKeepList")
        defaults.set(try? JSONEncoder().encode(history), forKey: "cleanupHistory")
    }

    var totalFreed: Int64 { history.reduce(0) { $0 + $1.bytes } }

    /// Running apps that own any of these items. The UI offers to quit them first.
    func blockingApps(for items: [CleanupItem]) -> [NSRunningApplication] {
        let ids = Set(items.compactMap(\.ownerBundleID))
        return NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier.map(ids.contains) ?? false }
    }

    struct Outcome { var freed: Int64 = 0; var removed: [URL] = []; var failed: [(URL, String)] = [] }

    func clean(_ items: [CleanupItem], permanently: Bool, completion: @escaping (Outcome) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var outcome = Outcome()
            let fm = FileManager.default
            for item in items {
                do {
                    if item.category == .simulators {
                        // Let simctl remove the device so CoreSimulator's state stays consistent.
                        let udid = item.url.lastPathComponent
                        guard StartupItemsScanner.runStatus("/usr/bin/xcrun", ["simctl", "delete", udid]) == 0 else {
                            throw CocoaError(.fileWriteUnknown)
                        }
                    } else if item.category == .trash {
                        // Emptying the Trash is always permanent; remove its contents, not the folder.
                        for child in try fm.contentsOfDirectory(at: item.url, includingPropertiesForKeys: nil) {
                            try fm.removeItem(at: child)
                        }
                    } else if permanently {
                        try fm.removeItem(at: item.url)
                    } else {
                        try fm.trashItem(at: item.url, resultingItemURL: nil)
                    }
                    outcome.freed += item.size
                    outcome.removed.append(item.url)
                } catch {
                    outcome.failed.append((item.url, error.localizedDescription))
                }
            }
            DispatchQueue.main.async {
                if outcome.freed > 0 {
                    self.history.insert(CleanRecord(date: Date(), bytes: outcome.freed,
                                                    itemCount: outcome.removed.count, permanent: permanently), at: 0)
                    self.save()
                }
                completion(outcome)
            }
        }
    }

    func keep(_ url: URL) { keepList.insert(url.path) }
    func unkeep(_ path: String) { keepList.remove(path) }

    // MARK: Optimize

    enum OptimizeTask: String, CaseIterable, Identifiable {
        case quickLook = "Refresh Quick Look thumbnails"
        case dns = "Flush DNS cache"
        case verifyDisk = "Verify startup disk (read-only)"
        var id: String { rawValue }
        var needsHelper: Bool { self == .dns }
    }

    func run(_ task: OptimizeTask, completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            func finish(_ ok: Bool, _ msg: String) { DispatchQueue.main.async { completion(ok, msg) } }
            switch task {
            case .quickLook:
                let a = StartupItemsScanner.runStatus("/usr/bin/qlmanage", ["-r", "cache"])
                let b = StartupItemsScanner.runStatus("/usr/bin/qlmanage", ["-r"])
                finish(a == 0 && b == 0, "Quick Look thumbnails will be regenerated as you browse.")
            case .dns:
                HelperClient.shared.flushDNS { ok in finish(ok, ok ? "DNS cache flushed." : "Turn on the privileged helper to flush DNS.") }
            case .verifyDisk:
                let out = StartupItemsScanner.run("/usr/sbin/diskutil", ["verifyVolume", "/"])
                let ok = out.contains("appears to be OK") || out.contains("exit code is 0")
                finish(ok, ok ? "The startup disk appears to be OK." : out.split(separator: "\n").suffix(3).joined(separator: "\n"))
            }
        }
    }
}
