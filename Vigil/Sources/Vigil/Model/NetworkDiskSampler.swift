import Darwin
import Foundation
import IOKit
import SystemConfiguration

struct InterfaceRate: Identifiable {
    let name: String              // BSD name, e.g. en0
    var displayName: String       // "Ethernet", "Wi-Fi", "VPN tunnel"
    var address: String?          // primary IPv4
    var bytesInPerSec: Double
    var bytesOutPerSec: Double
    var id: String { name }
    var title: String { "\(displayName) (\(name))" }
}

/// Byte rates per active network interface from getifaddrs counters.
final class NetworkSampler {
    private var previous: [String: (inBytes: UInt64, outBytes: UInt64, time: Date)] = [:]
    private var names: [String: String] = [:]
    private var lastNameRefresh = Date.distantPast

    /// Bytes moved (in + out, all interfaces) since the previous call; feeds daily totals.
    private(set) var lastDelta: UInt64 = 0

    func sample() -> [InterfaceRate] {
        if Date().timeIntervalSince(lastNameRefresh) > 60 { refreshNames() }

        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let first = addrs else { return [] }
        defer { freeifaddrs(addrs) }

        let now = Date()
        var rates: [InterfaceRate] = []
        var seen: [String: (UInt64, UInt64)] = [:]
        var ipv4: [String: String] = [:]
        var delta: UInt64 = 0

        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("utun") || name.hasPrefix("bridge") else { continue }

            if addr.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    ipv4[name] = String(cString: host)
                }
                continue
            }
            guard addr.pointee.sa_family == UInt8(AF_LINK),
                  let data = ifa.ifa_data?.assumingMemoryBound(to: if_data.self) else { continue }
            let inBytes = UInt64(data.pointee.ifi_ibytes)
            let outBytes = UInt64(data.pointee.ifi_obytes)
            seen[name] = (inBytes, outBytes)

            if let old = previous[name] {
                let dt = now.timeIntervalSince(old.time)
                let dIn = inBytes &- old.inBytes, dOut = outBytes &- old.outBytes
                // Counters are 32-bit on some interfaces and wrap; ignore absurd jumps.
                if dt > 0, dIn < 1 << 34, dOut < 1 << 34 {
                    delta += dIn + dOut
                    rates.append(InterfaceRate(name: name, displayName: displayName(for: name), address: nil,
                                               bytesInPerSec: Double(dIn) / dt, bytesOutPerSec: Double(dOut) / dt))
                }
            }
        }

        previous = seen.mapValues { (inBytes: $0.0, outBytes: $0.1, time: now) }
        lastDelta = delta
        for i in rates.indices { rates[i].address = ipv4[rates[i].name] }
        // Show interfaces that are up with an address, or that moved data.
        return rates.filter { $0.address != nil || $0.bytesInPerSec + $0.bytesOutPerSec > 0 }
            .sorted { order($0) < order($1) }
    }

    private func order(_ r: InterfaceRate) -> (Int, String) {
        (r.name.hasPrefix("utun") ? 2 : r.name.hasPrefix("bridge") ? 1 : 0, r.name)
    }

    private func displayName(for bsd: String) -> String {
        if let n = names[bsd] { return n }
        if bsd.hasPrefix("utun") { return "VPN tunnel" }
        if bsd.hasPrefix("bridge") { return "Bridge" }
        return "Network"
    }

    private func refreshNames() {
        lastNameRefresh = Date()
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return }
        for iface in all {
            guard let bsd = SCNetworkInterfaceGetBSDName(iface) as String?,
                  let name = SCNetworkInterfaceGetLocalizedDisplayName(iface) as String? else { continue }
            names[bsd] = name
        }
    }
}

struct VolumeInfo: Identifiable {
    let url: URL
    let name: String
    let total: Int64
    let available: Int64
    var id: URL { url }
    var used: Int64 { total - available }
    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

enum DiskSampler {
    static func volumes() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey,
                                      .volumeAvailableCapacityForImportantUsageKey, .volumeIsBrowsableKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                                          options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsBrowsable == true,
                  let total = v.volumeTotalCapacity else { return nil }
            return VolumeInfo(url: url,
                              name: v.volumeName ?? url.lastPathComponent,
                              total: Int64(total),
                              available: v.volumeAvailableCapacityForImportantUsage ?? 0)
        }
    }
}

struct DiskIORate: Identifiable {
    let name: String          // BSD name of the whole disk, e.g. disk0
    var model: String
    var readPerSec: Double
    var writePerSec: Double
    var id: String { name }
}

/// System-wide read/write rates per physical disk from IOBlockStorageDriver statistics.
final class DiskIOSampler {
    private var previous: [String: (read: UInt64, write: UInt64, time: Date)] = [:]

    func sample() -> [DiskIORate] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iter) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iter) }

        let now = Date()
        var out: [DiskIORate] = []
        var next: [String: (UInt64, UInt64, Date)] = [:]
        var driver = IOIteratorNext(iter)
        while driver != 0 {
            defer { IOObjectRelease(driver); driver = IOIteratorNext(iter) }
            guard let stats = IORegistryEntryCreateCFProperty(driver, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any],
                  let read = (stats["Bytes (Read)"] as? NSNumber)?.uint64Value,
                  let write = (stats["Bytes (Write)"] as? NSNumber)?.uint64Value else { continue }

            // The IOMedia child carries the BSD name; the parent device carries the model.
            var child: io_registry_entry_t = 0
            guard IORegistryEntryGetChildEntry(driver, kIOServicePlane, &child) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(child) }
            guard let bsd = IORegistryEntryCreateCFProperty(child, "BSD Name" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? String else { continue }
            // Prefer whole disks (disk0); skip slices (disk0s1) when IOMedia reports them.
            let wholeProp = IORegistryEntryCreateCFProperty(child, "Whole" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue()
            let isWhole: Bool = {
                if let b = wholeProp as? Bool { return b }
                if let n = wholeProp as? NSNumber { return n.boolValue }
                return bsd.range(of: #"^disk\d+$"#, options: .regularExpression) != nil
            }()
            guard isWhole else { continue }

            var parent: io_registry_entry_t = 0
            var model = bsd
            var virtual = false
            if IORegistryEntryGetParentEntry(driver, kIOServicePlane, &parent) == KERN_SUCCESS {
                let chars = IORegistryEntryCreateCFProperty(parent, "Device Characteristics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any]
                if let name = chars?["Product Name"] as? String { model = name.trimmingCharacters(in: .whitespaces) }
                let proto = IORegistryEntryCreateCFProperty(parent, "Protocol Characteristics" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any]
                let interconnect = (proto?["Physical Interconnect"] as? String) ?? ""
                // Mounted .dmg / sparsebundle / other virtual media clutter Performance.
                virtual = model.localizedCaseInsensitiveContains("Disk Image")
                    || interconnect.localizedCaseInsensitiveContains("Virtual")
                IOObjectRelease(parent)
            }
            if virtual { continue }

            next[bsd] = (read, write, now)
            if let old = previous[bsd] {
                let dt = max(now.timeIntervalSince(old.time), 0.001)
                out.append(DiskIORate(name: bsd, model: model,
                                      readPerSec: Double(read &- old.read) / dt,
                                      writePerSec: Double(write &- old.write) / dt))
            }
        }
        previous = next.mapValues { (read: $0.0, write: $0.1, time: $0.2) }
        return out.sorted { $0.name < $1.name }
    }
}
