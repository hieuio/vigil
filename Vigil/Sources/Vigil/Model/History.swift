import Foundation

/// Fixed-size buffer of recent samples, used for the 1/5/30-minute charts.
struct History<T> {
    private(set) var values: [T] = []
    let capacity: Int

    init(capacity: Int) { self.capacity = capacity }

    mutating func append(_ value: T) {
        values.append(value)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }

    func last(_ n: Int) -> ArraySlice<T> { values.suffix(n) }
}

enum MonitoringProfile: String, CaseIterable, Identifiable {
    case powerSaving, normal, diagnostic
    var id: String { rawValue }

    var title: String {
        switch self {
        case .powerSaving: return "Power saving"
        case .normal: return "Normal"
        case .diagnostic: return "Diagnostic"
        }
    }

    /// Seconds between samples.
    var interval: TimeInterval {
        switch self {
        case .powerSaving: return 5
        case .normal: return 2
        case .diagnostic: return 1
        }
    }
}

enum ChartWindow: Int, CaseIterable, Identifiable {
    case one = 1, five = 5, thirty = 30
    var id: Int { rawValue }
    var title: String { "\(rawValue) min" }
}
