import Foundation

struct DiskHealth {
    let device: String
    let model: String
    let smartStatus: String      // "Verified", "Failing", "Not Supported"
    let isSSD: Bool
    let protocolName: String
}

/// Physical disk details via `diskutil info -plist`. SMART status is the
/// verdict the drive reports; raw attributes would need the helper and IOKit's
/// NVMe SMART plugin.
enum DiskHealthSampler {
    private static var cache: [String: DiskHealth] = [:]

    static func health(forVolume url: URL) -> DiskHealth? {
        guard let info = plist(["info", "-plist", url.path]),
              let parent = info["ParentWholeDisk"] as? String else { return nil }
        if let cached = cache[parent] { return cached }

        // APFS volumes sit on a synthesized container; follow it to the physical store.
        var physical = parent
        if let whole = plist(["info", "-plist", parent]),
           let stores = (whole["APFSPhysicalStores"] as? [[String: Any]])?.first?["APFSPhysicalStore"] as? String {
            physical = stores.replacingOccurrences(of: #"s\d+$"#, with: "", options: .regularExpression)
        }
        guard let d = plist(["info", "-plist", physical]) else { return nil }
        let h = DiskHealth(device: physical,
                           model: d["MediaName"] as? String ?? physical,
                           smartStatus: d["SMARTStatus"] as? String ?? "Not Supported",
                           isSSD: d["SolidState"] as? Bool ?? false,
                           protocolName: d["BusProtocol"] as? String ?? "—")
        cache[parent] = h
        return h
    }

    private static func plist(_ args: [String]) -> [String: Any]? {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}

/// Static hardware facts shown in Performance (cores, caches, clocks, chip name).
struct HardwareInfo {
    let chip: String
    let physicalCores: Int
    let logicalCores: Int
    let performanceCores: Int?
    let efficiencyCores: Int?
    let l2Cache: Int?
    let baseClockMHz: Int?
    let isAppleSilicon: Bool

    static let current: HardwareInfo = {
        func int(_ name: String) -> Int? {
            var v: Int64 = 0
            var size = MemoryLayout<Int64>.size
            return sysctlbyname(name, &v, &size, nil, 0) == 0 ? Int(v) : nil
        }
        func string(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var buf = [CChar](repeating: 0, count: size)
            return sysctlbyname(name, &buf, &size, nil, 0) == 0 ? String(cString: buf) : nil
        }
        let arm = int("hw.optional.arm64") == 1
        return HardwareInfo(
            chip: string("machdep.cpu.brand_string") ?? "Unknown CPU",
            physicalCores: int("hw.physicalcpu") ?? 0,
            logicalCores: int("hw.logicalcpu") ?? 0,
            performanceCores: int("hw.perflevel0.physicalcpu"),
            efficiencyCores: int("hw.perflevel1.physicalcpu"),
            l2Cache: int("hw.l2cachesize") ?? int("hw.perflevel0.l2cachesize"),
            baseClockMHz: int("hw.cpufrequency").map { $0 / 1_000_000 },
            isAppleSilicon: arm)
    }()
}
