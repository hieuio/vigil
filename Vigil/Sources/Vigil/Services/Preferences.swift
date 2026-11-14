import AppKit
import SwiftUI

/// User preferences that several views read. Stored in UserDefaults.
final class Preferences: ObservableObject {
    static let shared = Preferences()

    enum ByteBase: String, CaseIterable, Identifiable {
        case decimal, binary
        var id: String { rawValue }
        var title: String { self == .decimal ? "Decimal (1 KB = 1000 B)" : "Binary (1 KiB = 1024 B)" }
    }
    enum TempUnit: String, CaseIterable, Identifiable {
        case celsius, fahrenheit
        var id: String { rawValue }
        var title: String { self == .celsius ? "°C" : "°F" }
    }
    enum RateUnit: String, CaseIterable, Identifiable {
        case bytes, bits
        var id: String { rawValue }
        var title: String { self == .bytes ? "Bytes per second" : "Bits per second" }
    }

    @AppStorage("byteBase") var byteBase = ByteBase.binary { willSet { objectWillChange.send() } }
    @AppStorage("tempUnit") var tempUnit = TempUnit.celsius { willSet { objectWillChange.send() } }
    @AppStorage("rateUnit") var rateUnit = RateUnit.bytes { willSet { objectWillChange.send() } }
    @AppStorage("accentHex") var accentHex = "" { willSet { objectWillChange.send() } }
    @AppStorage("pageOrder") private var pageOrderRaw = "" { willSet { objectWillChange.send() } }
    @AppStorage("hiddenPages") private var hiddenRaw = "" { willSet { objectWillChange.send() } }
    @AppStorage("hotKeyEnabled") var hotKeyEnabled = true { willSet { objectWillChange.send() } }
    @AppStorage("runInBackground") var runInBackground = true { willSet { objectWillChange.send() } }
    /// No `willSet`/`objectWillChange` — MenuBarExtra also writes this key; notifying
    /// here caused a SwiftUI update loop that hung the app.
    @AppStorage("showMenuBarItem") var showMenuBarItem = true

    // MARK: Ask AI

    @AppStorage("aiEnabled") var aiEnabled = true { willSet { objectWillChange.send() } }
    /// Empty means "first installed agent".
    @AppStorage("aiAgent") private var aiAgentRaw = "" { willSet { objectWillChange.send() } }
    @AppStorage("aiOllamaModel") var aiOllamaModel = "llama3.2" { willSet { objectWillChange.send() } }
    @AppStorage("aiCustomCommand") var aiCustomCommand = "" { willSet { objectWillChange.send() } }
    @AppStorage("aiRedact") var aiRedact = true { willSet { objectWillChange.send() } }

    var aiAgentKind: AIAgentKind {
        get {
            if let k = AIAgentKind(rawValue: aiAgentRaw) { return k }
            return AIAgentKind.allCases.first { $0 != .custom && AgentLocator.path(for: $0) != nil } ?? .claude
        }
        set { aiAgentRaw = newValue.rawValue }
    }

    // MARK: Accent colour

    var accent: Color? {
        get { accentHex.isEmpty ? nil : Color(hex: accentHex) }
        set { accentHex = newValue?.hexString ?? "" }
    }

    // MARK: Sidebar layout

    var pageOrder: [Page] {
        get {
            let saved = pageOrderRaw.split(separator: ",").compactMap { Page(rawValue: String($0)) }
            return saved + Page.allCases.filter { !saved.contains($0) }   // new pages appear at the end
        }
        set { pageOrderRaw = newValue.map(\.rawValue).joined(separator: ",") }
    }

    var hiddenPages: Set<Page> {
        get { Set(hiddenRaw.split(separator: ",").compactMap { Page(rawValue: String($0)) }) }
        set { hiddenRaw = newValue.map(\.rawValue).joined(separator: ",") }
    }

    var visiblePages: [Page] { pageOrder.filter { !hiddenPages.contains($0) } }

    func move(_ page: Page, by offset: Int) {
        var order = pageOrder
        guard let i = order.firstIndex(of: page) else { return }
        let j = min(max(i + offset, 0), order.count - 1)
        order.swapAt(i, j)
        pageOrder = order
    }

    func setHidden(_ page: Page, _ hidden: Bool) {
        var h = hiddenPages
        if hidden { h.insert(page) } else { h.remove(page) }
        hiddenPages = h
    }

    func resetSidebar() { pageOrderRaw = ""; hiddenRaw = "" }
}

// MARK: - Formatting that respects units

enum Format {
    static func bytes(_ value: some BinaryInteger) -> String {
        let style: ByteCountFormatter.CountStyle = Preferences.shared.byteBase == .binary ? .memory : .decimal
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: style)
    }

    static func rate(_ bytesPerSec: Double) -> String {
        if Preferences.shared.rateUnit == .bits {
            let bits = bytesPerSec * 8
            let units = ["bit/s", "Kbit/s", "Mbit/s", "Gbit/s"]
            var v = bits, i = 0
            while v >= 1000, i < units.count - 1 { v /= 1000; i += 1 }
            return String(format: i == 0 ? "%.0f %@" : "%.1f %@", v, units[i])
        }
        return bytes(Int64(bytesPerSec)) + "/s"
    }

    static func percent(_ fraction: Double) -> String { String(format: "%.0f%%", fraction * 100) }

    /// One decimal, e.g. "16.3 %", for detail headers where small changes matter.
    static func percent1(_ fraction: Double) -> String { String(format: "%.1f %%", fraction * 100) }

    /// CPU time as h:mm:ss.cc (or m:ss.cc under an hour), like Activity Monitor.
    static func cpuTime(_ seconds: Double) -> String {
        let total = Int(seconds)
        let cs = Int((seconds - Double(total)) * 100)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d.%02d", h, m, s, cs) : String(format: "%d:%02d.%02d", m, s, cs)
    }

    /// Uptime as h:mm:ss.
    static func clock(_ seconds: TimeInterval) -> String {
        let t = Int(max(seconds, 0))
        return String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }

    /// Power in mW below 1 W, as the reference app shows per-process draw.
    static func milliwatts(_ w: Double) -> String {
        w < 1 ? String(format: "%.0f mW", w * 1000) : String(format: "%.2f W", w)
    }

    static func temperature(_ celsius: Double?) -> String {
        guard let c = celsius else { return "—" }
        return Preferences.shared.tempUnit == .celsius
            ? String(format: "%.1f °C", c) : String(format: "%.1f °F", c * 9 / 5 + 32)
    }

    static func watts(_ w: Double?) -> String {
        guard let w else { return "—" }
        return String(format: w < 10 ? "%.2f W" : "%.1f W", w)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = seconds > 86_400 ? [.day, .hour] : [.hour, .minute]
        f.unitsStyle = .abbreviated
        return f.string(from: seconds) ?? "—"
    }
}

extension Color {
    init?(hex: String) {
        var v: UInt64 = 0
        guard Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&v) else { return nil }
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }

    var hexString: String? {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}
