import CoreBluetooth
import Foundation
import IOBluetooth
import IOKit

struct BluetoothDevice: Identifiable {
    enum Transport: String { case classic = "Classic", lowEnergy = "Low Energy" }

    /// Single-cell devices use `main`; AirPods-style devices report left/right/case.
    struct Battery: Equatable {
        var main: Int?
        var left: Int?
        var right: Int?
        var caseLevel: Int?
        var lowest: Int? { [main, left, right].compactMap { $0 }.min() }
        var isEmpty: Bool { main == nil && left == nil && right == nil && caseLevel == nil }
    }

    let address: String
    let name: String
    let type: String
    let transport: Transport
    let isConnected: Bool
    let rssi: Int?
    var battery: Battery
    let classic: IOBluetoothDevice?
    var id: String { address }
}

/// Classic devices via IOBluetooth, nearby Low Energy devices via CoreBluetooth,
/// and battery levels from the HID registry plus `system_profiler` (which is
/// where macOS exposes per-earbud AirPods levels).
final class BluetoothManager: NSObject, ObservableObject, IOBluetoothDeviceInquiryDelegate, CBCentralManagerDelegate {
    static let shared = BluetoothManager()

    @Published private(set) var paired: [BluetoothDevice] = []
    @Published private(set) var nearby: [BluetoothDevice] = []
    @Published private(set) var isScanning = false
    @Published private(set) var poweredOn = true

    var connected: [BluetoothDevice] { paired.filter(\.isConnected) }
    var notConnected: [BluetoothDevice] { paired.filter { !$0.isConnected } }

    private var inquiry: IOBluetoothDeviceInquiry?
    private var central: CBCentralManager?
    private var stopWork: DispatchWorkItem?
    private var profilerBatteries: [String: BluetoothDevice.Battery] = [:]
    private var profilerTypes: [String: String] = [:]

    /// Local display names. macOS has no public API to rename a remote device,
    /// so renames are stored here and shown everywhere in Vigil.
    private var aliases: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "btAliases") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "btAliases") }
    }

    func refresh() {
        let hid = Self.batteryLevels()
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        paired = devices.map { d in
            var w = wrap(d, battery: hid[d.name ?? ""])
            let key = Self.normalize(w.address)
            if let b = profilerBatteries[key], !b.isEmpty { w.battery = b }
            return w
        }
        .sorted { ($0.isConnected ? 0 : 1, $0.name) < ($1.isConnected ? 0 : 1, $1.name) }
        poweredOn = IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON
        loadProfilerDetails()
    }

    /// `system_profiler` takes about a second, so it runs in the background and
    /// merges in when done.
    private func loadProfilerDetails() {
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            let pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return }

            var batteries: [String: BluetoothDevice.Battery] = [:]
            var types: [String: String] = [:]
            func pct(_ v: Any?) -> Int? { (v as? String).flatMap { Int($0.replacingOccurrences(of: "%", with: "")) } }
            for c in controllers {
                for key in ["device_connected", "device_not_connected"] {
                    for entry in c[key] as? [[String: Any]] ?? [] {
                        for (_, value) in entry {
                            guard let d = value as? [String: Any], let addr = d["device_address"] as? String else { continue }
                            let k = Self.normalize(addr)
                            batteries[k] = .init(main: pct(d["device_batteryLevelMain"]), left: pct(d["device_batteryLevelLeft"]),
                                                 right: pct(d["device_batteryLevelRight"]), caseLevel: pct(d["device_batteryLevelCase"]))
                            if let t = d["device_minorType"] as? String { types[k] = t }
                        }
                    }
                }
            }
            DispatchQueue.main.async {
                guard batteries != self.profilerBatteries || types != self.profilerTypes else { return }
                self.profilerBatteries = batteries
                self.profilerTypes = types
                self.paired = self.paired.map { d in
                    var d = d
                    if let b = batteries[Self.normalize(d.address)], !b.isEmpty { d.battery = b }
                    return d
                }
            }
        }
    }

    /// Detailed type for the row subtitle ("AirPods · Audio", "Mouse / trackpad").
    func typeLabel(_ d: BluetoothDevice) -> String {
        let minor = profilerTypes[Self.normalize(d.address)]
        switch d.type {
        case "Mouse": return "Mouse / trackpad"
        case "Audio": return minor.map { $0 == "Headphones" ? "Audio" : "\($0) · Audio" } ?? "Audio"
        default: return minor ?? d.type
        }
    }

    private static func normalize(_ address: String) -> String {
        address.uppercased().replacingOccurrences(of: "-", with: ":")
    }

    func toggleConnection(_ d: BluetoothDevice) {
        guard let c = d.classic else { return }
        if d.isConnected { c.closeConnection() } else { c.openConnection() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.refresh() }
    }

    func rename(_ d: BluetoothDevice, to name: String) {
        var a = aliases
        a[d.address] = name.isEmpty ? nil : name
        aliases = a
        refresh()
    }

    /// True when forgetting this device would leave the Mac without any keyboard.
    /// Built-in keyboards on laptops don't count as Bluetooth but do count as a keyboard.
    func isOnlyKeyboard(_ d: BluetoothDevice) -> Bool {
        guard d.type == "Keyboard" else { return false }
        let otherBT = paired.filter { $0.type == "Keyboard" && $0.id != d.id }.count
        return otherBT == 0 && !Self.hasBuiltInKeyboard
    }

    private static var hasBuiltInKeyboard: Bool {
        let matching = IOServiceMatching("AppleHIDKeyboardEventDriverV2") as NSMutableDictionary
        matching["Built-In"] = true
        let s = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        defer { if s != 0 { IOObjectRelease(s) } }
        return s != 0
    }

    /// IOBluetooth has no public unpair API; the private `remove` selector is what
    /// System Settings uses. Guarded so it fails safely if Apple removes it.
    func forget(_ d: BluetoothDevice) {
        let sel = Selector(("remove"))
        if let c = d.classic, c.responds(to: sel) { c.perform(sel) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refresh() }
    }

    // MARK: Scanning

    func startScan() {
        nearby = []
        isScanning = true
        let inq = IOBluetoothDeviceInquiry(delegate: self)
        inq?.updateNewDeviceNames = true
        inq?.inquiryLength = 10
        inquiry = inq
        inq?.start()
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        else if central?.state == .poweredOn { central?.scanForPeripherals(withServices: nil) }

        stopWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.stopScan() }
        stopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    func stopScan() {
        inquiry?.stop()
        central?.stopScan()
        isScanning = false
    }

    /// Classic devices pair through IOBluetooth. LE devices pair on first
    /// secure connection, which their own app normally starts.
    func pair(_ d: BluetoothDevice) {
        guard let c = d.classic else { return }
        IOBluetoothDevicePair(device: c)?.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.refresh() }
    }

    func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!) {
        guard let device, !device.isPaired() else { return }
        upsertNearby(wrap(device, battery: nil, rssiOverride: Int(device.rssi())))
    }

    func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry!, error: IOReturn, aborted: Bool) {}

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn, isScanning { central.scanForPeripherals(withServices: nil) }
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        let name = p.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard let name else { return }   // unnamed beacons are noise
        upsertNearby(BluetoothDevice(address: p.identifier.uuidString, name: name, type: "Device",
                                     transport: .lowEnergy, isConnected: false,
                                     rssi: rssi.intValue == 127 ? nil : rssi.intValue, battery: .init(), classic: nil))
    }

    private func upsertNearby(_ d: BluetoothDevice) {
        if let i = nearby.firstIndex(where: { $0.id == d.id }) { nearby[i] = d } else { nearby.append(d) }
        nearby.sort { ($0.rssi ?? -200) > ($1.rssi ?? -200) }
    }

    // MARK: Helpers

    private func wrap(_ d: IOBluetoothDevice, battery: Int?, rssiOverride: Int? = nil) -> BluetoothDevice {
        let raw = rssiOverride ?? (d.isConnected() ? Int(d.rawRSSI()) : 127)
        let address = d.addressString ?? UUID().uuidString
        return BluetoothDevice(address: address,
                               name: aliases[address] ?? d.name ?? "Unknown device",
                               type: Self.typeName(major: d.deviceClassMajor, minor: d.deviceClassMinor),
                               transport: .classic,
                               isConnected: d.isConnected(),
                               rssi: raw == 127 || raw == 0 ? nil : raw,
                               battery: .init(main: battery),
                               classic: d)
    }

    /// Battery % keyed by product name from AppleDeviceManagementHIDEventService
    /// (Magic Keyboard/Mouse/Trackpad, many headphones publish BatteryPercent).
    static func batteryLevels() -> [String: Int] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("AppleDeviceManagementHIDEventService"), &iter) == KERN_SUCCESS
        else { return [:] }
        defer { IOObjectRelease(iter) }
        var out: [String: Int] = [:]
        var s = IOIteratorNext(iter)
        while s != 0 {
            let name = IORegistryEntryCreateCFProperty(s, "Product" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            let pct = IORegistryEntryCreateCFProperty(s, "BatteryPercent" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
            if let name, let pct { out[name] = pct }
            IOObjectRelease(s)
            s = IOIteratorNext(iter)
        }
        return out
    }

    private static func typeName(major: BluetoothDeviceClassMajor, minor: BluetoothDeviceClassMinor) -> String {
        switch Int(major) {
        case kBluetoothDeviceClassMajorAudio: return "Audio"
        case kBluetoothDeviceClassMajorPhone: return "Phone"
        case kBluetoothDeviceClassMajorComputer: return "Computer"
        case kBluetoothDeviceClassMajorPeripheral:
            let m = Int(minor)
            if m & 0x10 != 0 { return "Keyboard" }
            if m & 0x20 != 0 { return "Mouse" }
            return "Peripheral"
        default: return "Device"
        }
    }
}
