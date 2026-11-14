import Foundation
import IOKit

/// Apple silicon power via the private IOReport library (the same source
/// powermetrics uses). Loaded with dlopen so the app still launches if it is
/// missing; every reading is then nil and the UI shows "—".
final class IOReportPower {
    struct Reading { var cpu: Double; var gpu: Double; var ane: Double; var dram: Double
        var package: Double { cpu + gpu + ane + dram } }

    private typealias CopyChannelsInGroup = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias CreateSubscription = @convention(c) (UnsafeMutableRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> OpaquePointer?
    private typealias CreateSamples = @convention(c) (OpaquePointer, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias CreateSamplesDelta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias GetString = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias GetInteger = @convention(c) (CFDictionary, Int32) -> Int64

    private var copyChannels: CopyChannelsInGroup?
    private var createSub: CreateSubscription?
    private var createSamples: CreateSamples?
    private var createDelta: CreateSamplesDelta?
    private var channelName: GetString?
    private var channelUnit: GetString?
    private var integerValue: GetInteger?

    private var subscription: OpaquePointer?
    private var channels: CFMutableDictionary?
    private var lastSample: CFDictionary?
    private var lastTime = Date()

    init() {
        guard let h = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return }
        func sym<T>(_ name: String, _: T.Type) -> T? { dlsym(h, name).map { unsafeBitCast($0, to: T.self) } }
        copyChannels = sym("IOReportCopyChannelsInGroup", CopyChannelsInGroup.self)
        createSub = sym("IOReportCreateSubscription", CreateSubscription.self)
        createSamples = sym("IOReportCreateSamples", CreateSamples.self)
        createDelta = sym("IOReportCreateSamplesDelta", CreateSamplesDelta.self)
        channelName = sym("IOReportChannelGetChannelName", GetString.self)
        channelUnit = sym("IOReportChannelGetUnitLabel", GetString.self)
        integerValue = sym("IOReportSimpleGetIntegerValue", GetInteger.self)

        guard let copyChannels, let createSub,
              let group = copyChannels("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue() else { return }
        var subbed: Unmanaged<CFMutableDictionary>?
        subscription = createSub(nil, group, &subbed, 0, nil)
        channels = subbed?.takeRetainedValue()
    }

    var isAvailable: Bool { subscription != nil }

    /// Average watts since the previous call. First call returns nil.
    func sample() -> Reading? {
        guard let subscription, let channels, let createSamples, let createDelta,
              let now = createSamples(subscription, channels, nil)?.takeRetainedValue() else { return nil }
        let time = Date()
        defer { lastSample = now; lastTime = time }
        guard let last = lastSample,
              let delta = createDelta(last, now, nil)?.takeRetainedValue(),
              let items = (delta as NSDictionary)["IOReportChannels"] as? [NSDictionary] else { return nil }

        let dt = max(time.timeIntervalSince(lastTime), 0.001)
        var r = Reading(cpu: 0, gpu: 0, ane: 0, dram: 0)
        for item in items {
            let ch = item as CFDictionary
            guard let name = channelName?(ch)?.takeUnretainedValue() as String?,
                  let value = integerValue?(ch, 0) else { continue }
            let unit = (channelUnit?(ch)?.takeUnretainedValue() as String?) ?? "mJ"
            let joules = Double(value) / (unit == "nJ" ? 1e9 : unit == "uJ" ? 1e6 : 1e3)
            let watts = joules / dt
            // Channel names vary by chip; match on the documented suffixes.
            if name.hasSuffix("CPU Energy") { r.cpu += watts }
            else if name == "GPU Energy" || name.hasPrefix("GPU") && name.hasSuffix("Energy") { r.gpu += watts }
            else if name.hasPrefix("ANE") { r.ane += watts }
            else if name.hasPrefix("DRAM") { r.dram += watts }
        }
        return r
    }
}

/// GPU utilisation from the IOAccelerator service (Apple silicon and Intel).
enum GPUSampler {
    struct Reading { let name: String; let utilization: Double?; var memoryInUse: UInt64? = nil; var cores: Int? = nil }

    static func sample() -> [Reading] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iter) }
        var out: [Reading] = []
        var entry = IOIteratorNext(iter)
        while entry != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any] {
                let stats = dict["PerformanceStatistics"] as? [String: Any]
                let util = (stats?["Device Utilization %"] ?? stats?["GPU Activity(%)"]) as? Int
                let name = (dict["model"] as? String)
                    ?? (dict["IOClass"] as? String)?.replacingOccurrences(of: "AGXAccelerator", with: "Apple GPU")
                    ?? "GPU"
                out.append(Reading(name: name, utilization: util.map { Double($0) / 100 },
                                   memoryInUse: (stats?["In use system memory"] as? NSNumber)?.uint64Value,
                                   cores: dict["gpu-core-count"] as? Int))
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iter)
        }
        return out
    }
}
