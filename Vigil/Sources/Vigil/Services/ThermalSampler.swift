import Foundation
import IOKit

struct TemperatureReading: Identifiable {
    let name: String
    let celsius: Double
    var id: String { name }
}

/// Temperatures: HID sensors on Apple silicon (private IOHIDEventSystemClient
/// API loaded with dlsym), SMC keys on Intel. Missing sensors return nothing.
final class ThermalSampler {
    private let hid = HIDThermal()
    private let smc = SMC()

    func sample() -> [TemperatureReading] {
        let readings = hid.sample()
        return readings.isEmpty ? smc.temperatures() : readings
    }

    /// The hottest CPU-like sensor, shown as "CPU die" on Summary.
    static func cpuDie(_ readings: [TemperatureReading]) -> Double? {
        let cpu = readings.filter {
            $0.name.localizedCaseInsensitiveContains("pACC") || $0.name.localizedCaseInsensitiveContains("eACC")
                || $0.name.localizedCaseInsensitiveContains("CPU") || $0.name.hasPrefix("PMU tdie")
        }
        return (cpu.isEmpty ? readings : cpu).map(\.celsius).max()
    }
}

private final class HIDThermal {
    private typealias ClientCreate = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatching = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias CopyServices = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyProperty = @convention(c) (AnyObject, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEvent = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias FloatValue = @convention(c) (AnyObject, Int32) -> Double

    private var client: AnyObject?
    private var copyServices: CopyServices?
    private var copyProperty: CopyProperty?
    private var copyEvent: CopyEvent?
    private var floatValue: FloatValue?

    private let kTemperatureEvent: Int64 = 15
    private var temperatureField: Int32 { Int32(kTemperatureEvent << 16) }

    init() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return }
        func sym<T>(_ n: String, _: T.Type) -> T? { dlsym(h, n).map { unsafeBitCast($0, to: T.self) } }
        guard let create = sym("IOHIDEventSystemClientCreate", ClientCreate.self),
              let setMatching = sym("IOHIDEventSystemClientSetMatching", SetMatching.self) else { return }
        copyServices = sym("IOHIDEventSystemClientCopyServices", CopyServices.self)
        copyProperty = sym("IOHIDServiceClientCopyProperty", CopyProperty.self)
        copyEvent = sym("IOHIDServiceClientCopyEvent", CopyEvent.self)
        floatValue = sym("IOHIDEventGetFloatValue", FloatValue.self)

        guard let c = create(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        // Apple vendor page 0xff00, usage 5 = temperature sensor.
        setMatching(c, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        client = c
    }

    func sample() -> [TemperatureReading] {
        guard let client, let copyServices, let copyProperty, let copyEvent, let floatValue,
              let services = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return [] }
        var byName: [String: [Double]] = [:]
        for service in services {
            guard let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String,
                  let event = copyEvent(service, kTemperatureEvent, 0, 0)?.takeRetainedValue() else { continue }
            let value = floatValue(event, temperatureField)
            if value > 0, value < 150 { byName[name, default: []].append(value) }
        }
        return byName.map { TemperatureReading(name: $0.key, celsius: $0.value.reduce(0, +) / Double($0.value.count)) }
            .sorted { $0.name < $1.name }
    }
}

/// Minimal AppleSMC reader for Intel Macs (sp78 temperature keys).
private final class SMC {
    private struct KeyData {
        var key: UInt32 = 0
        var vers = (UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt16(0))
        var pLimit = (UInt16(0), UInt16(0), UInt32(0), UInt32(0), UInt32(0))
        var keyInfo = (UInt32(0), UInt32(0), UInt8(0))
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        // char bytes[32] in SMCKeyData_t; kept as bytes so alignment matches the C struct.
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
            (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private var conn: io_connect_t = 0
    private static let keys = ["TC0P": "CPU proximity", "TC0D": "CPU die", "TC0E": "CPU die (PECI)",
                               "TG0P": "GPU proximity", "TG0D": "GPU die", "TB0T": "Battery", "TA0P": "Ambient"]

    init() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        IOServiceOpen(service, mach_task_self_, 0, &conn)
        IOObjectRelease(service)
    }

    deinit { if conn != 0 { IOServiceClose(conn) } }

    func temperatures() -> [TemperatureReading] {
        guard conn != 0 else { return [] }
        return Self.keys.compactMap { key, name in
            guard let v = read(key), v > 0, v < 150 else { return nil }
            return TemperatureReading(name: name, celsius: v)
        }.sorted { $0.name < $1.name }
    }

    private func call(_ input: inout KeyData) -> KeyData? {
        var output = KeyData()
        var size = MemoryLayout<KeyData>.stride
        let r = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<KeyData>.stride, &output, &size)
        return r == KERN_SUCCESS && output.result == 0 ? output : nil
    }

    /// sp78: signed 8.8 fixed point.
    private func read(_ key: String) -> Double? {
        var input = KeyData()
        input.key = key.utf8.reduce(0) { $0 << 8 | UInt32($1) }
        input.data8 = 9 // kSMCGetKeyInfo
        guard let info = call(&input) else { return nil }
        input.keyInfo.0 = info.keyInfo.0
        input.data8 = 5 // kSMCReadKey
        guard let out = call(&input) else { return nil }
        let b0 = out.bytes.0
        let b1 = out.bytes.1
        return Double(Int16(bitPattern: UInt16(b0) << 8 | UInt16(b1))) / 256
    }
}
