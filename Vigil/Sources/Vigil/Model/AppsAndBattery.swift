import AppKit
import CoreServices
import IOKit.ps
import Security

struct BatteryInfo {
    let percent: Int
    let isCharging: Bool
    let onAC: Bool

    static func current() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  desc[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let current = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            return BatteryInfo(percent: max > 0 ? current * 100 / max : 0,
                               isCharging: desc[kIOPSIsChargingKey] as? Bool ?? false,
                               onAC: desc[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}

struct InstalledApp: Identifiable, Hashable {
    let url: URL
    let name: String
    let version: String
    let bundleID: String
    /// How it was installed: "System", "App Store" or "Direct". Gates Uninstall.
    let source: String
    let lastOpened: Date?
    /// Filled asynchronously after the initial catalog scan.
    var size: Int64
    /// Who signed it ("Apple", "AgileBits Inc."); shown in the Source column.
    var developer: String = "—"
    var id: URL { url }
    /// Never-opened apps sort as oldest.
    var lastOpenedSort: Date { lastOpened ?? .distantPast }
}

enum InstalledAppsScanner {
    static let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                        "/Applications/Utilities", NSHomeDirectory() + "/Applications"]

    /// Walks the application folders. Slow for large apps, so call off the main thread.
    static func scan() -> [InstalledApp] {
        let fm = FileManager.default
        var result: [InstalledApp] = []
        var seen = Set<String>()
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: root),
                                                         includingPropertiesForKeys: nil) else { continue }
            for url in items where url.pathExtension == "app" && seen.insert(url.resolvingSymlinksInPath().path).inserted {
                let bundle = Bundle(url: url)
                let info = bundle?.infoDictionary ?? [:]
                let receipt = url.appendingPathComponent("Contents/_MASReceipt/receipt")
                let source = root.hasPrefix("/System") ? "System"
                    : fm.fileExists(atPath: receipt.path) ? "App Store" : "Direct"
                // Size is filled in a second pass — full tree walks of every app
                // at once pegged a CPU core for minutes and made launch feel hung.
                result.append(InstalledApp(
                    url: url,
                    name: (info["CFBundleDisplayName"] ?? info["CFBundleName"]) as? String
                        ?? url.deletingPathExtension().lastPathComponent,
                    version: info["CFBundleShortVersionString"] as? String ?? "—",
                    bundleID: bundle?.bundleIdentifier ?? "",
                    source: source,
                    lastOpened: lastUsed(url),
                    size: 0,
                    developer: developer(of: url, source: source, info: info)))
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Signer name from the leaf certificate, e.g. "Developer ID Application: AgileBits Inc. (2BUA8C4S2C)"
    /// → "AgileBits Inc.". App Store apps are re-signed by Apple, so for those fall back
    /// to the copyright line's owner.
    static func developer(of url: URL, source: String, info: [String: Any]) -> String {
        var code: SecStaticCode?
        var signing: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let dict = signing as? [String: Any] else { return source == "System" ? "Apple" : "Unsigned" }

        if let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first,
           let summary = SecCertificateCopySubjectSummary(leaf) as String? {
            if summary.hasPrefix("Software Signing") || summary.hasPrefix("Apple Mac OS Application Signing") && source == "System" {
                return "Apple"
            }
            if summary.hasPrefix("Apple Mac OS Application Signing") || summary.hasPrefix("Apple iPhone OS Application Signing") {
                return copyrightOwner(info) ?? "App Store"
            }
            var name = summary
            for prefix in ["Developer ID Application: ", "Apple Development: ", "Apple Distribution: ", "Mac Developer: "]
                where name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
            if let paren = name.range(of: " (", options: .backwards) { name = String(name[..<paren.lowerBound]) }
            return name
        }
        // Ad-hoc signed (no certificate chain).
        return source == "System" ? "Apple" : "Ad-hoc signed"
    }

    private static func copyrightOwner(_ info: [String: Any]) -> String? {
        guard var s = info["NSHumanReadableCopyright"] as? String else { return nil }
        for token in ["Copyright", "©", "(c)", "(C)"] { s = s.replacingOccurrences(of: token, with: "") }
        s = s.replacingOccurrences(of: #"\d{4}(\s*[-–]\s*\d{4})?"#, with: "", options: .regularExpression)
        s = s.components(separatedBy: CharacterSet(charactersIn: ".")).first { $0.contains(where: \.isLetter) } ?? s
        s = s.replacingOccurrences(of: "All rights reserved", with: "", options: .caseInsensitive)
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return trimmed.isEmpty ? nil : trimmed
    }

    static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    static func directorySize(_ url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in e {
            total += Int64((try? file.resourceValues(forKeys: Set(keys)))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Moves the app and its per-user support files to the Trash.
    static func uninstall(_ app: InstalledApp) throws {
        let fm = FileManager.default
        let lib = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        var targets = [app.url]
        if !app.bundleID.isEmpty {
            targets += ["Application Support/\(app.bundleID)", "Caches/\(app.bundleID)",
                        "Containers/\(app.bundleID)", "Preferences/\(app.bundleID).plist",
                        "Logs/\(app.bundleID)", "Saved Application State/\(app.bundleID).savedState"]
                .map { lib.appendingPathComponent($0) }
                .filter { fm.fileExists(atPath: $0.path) }
        }
        for url in targets { try fm.trashItem(at: url, resultingItemURL: nil) }
    }
}
