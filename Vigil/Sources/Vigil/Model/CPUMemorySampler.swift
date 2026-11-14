import Darwin
import Foundation

struct CoreSample {
    var user: Double
    var system: Double
    var total: Double { user + system }
}

/// Per-core CPU usage from Mach tick counters, split into user (incl. nice) and system.
final class CPUSampler {
    private var previous: [(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)] = []

    /// Returns usage per core in 0...1. First call returns zeros.
    func sample() -> [CoreSample] {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                  &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        var current: [(UInt32, UInt32, UInt32, UInt32)] = []
        for i in 0..<Int(cpuCount) {
            let base = Int(CPU_STATE_MAX) * i
            current.append((UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                            UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                            UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                            UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])))
        }

        defer { previous = current.map { (user: $0.0, system: $0.1, idle: $0.2, nice: $0.3) } }
        guard previous.count == current.count else {
            return Array(repeating: CoreSample(user: 0, system: 0), count: current.count)
        }

        return zip(previous, current).map { old, new in
            let user = Double(new.0 &- old.user) + Double(new.3 &- old.nice)
            let system = Double(new.1 &- old.system)
            let idle = Double(new.2 &- old.idle)
            let total = user + system + idle
            return total > 0 ? CoreSample(user: user / total, system: system / total) : CoreSample(user: 0, system: 0)
        }
    }
}

struct MemoryStats {
    var total: UInt64 = 0
    var used: UInt64 = 0
    /// Anonymous memory owned by apps (Activity Monitor's "App Memory").
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var swapUsed: UInt64 = 0
    var pressure: Pressure = .normal
    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    enum Pressure: String { case normal = "Normal", warning = "Elevated", critical = "Critical" }
}

enum MemorySampler {
    static func sample() -> MemoryStats {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return MemoryStats() }

        let page = UInt64(vm_kernel_page_size)
        let `internal` = UInt64(stats.internal_page_count) * page
        let purgeable = UInt64(stats.purgeable_count) * page
        let wired = UInt64(stats.wire_count) * page
        let compressed = UInt64(stats.compressor_page_count) * page
        let app = `internal` > purgeable ? `internal` - purgeable : 0

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)

        // kern.memorystatus_vm_pressure_level: 1 normal, 2 warning, 4 critical.
        var level: Int32 = 1
        var levelSize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0)

        return MemoryStats(total: ProcessInfo.processInfo.physicalMemory,
                           used: app + wired + compressed,
                           app: app,
                           wired: wired,
                           compressed: compressed,
                           swapUsed: swap.xsu_used,
                           pressure: level >= 4 ? .critical : level >= 2 ? .warning : .normal)
    }
}
