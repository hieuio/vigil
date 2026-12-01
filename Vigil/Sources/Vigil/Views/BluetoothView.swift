import AppKit
import SwiftUI

/// Bluetooth, laid out like the reference app: "Controller on <Mac>" header with
/// Bluetooth Settings… and Refresh; then Connected, Paired-not-connected and
/// Nearby sections, each a Device | Signal | Battery table with row actions.
struct BluetoothView: View {
    @ObservedObject private var bt = BluetoothManager.shared
    @State private var confirmForget: BluetoothDevice?
    @State private var renaming: BluetoothDevice?
    @State private var newName = ""
    @AppStorage("bluetoothLayout") private var layout: Layout = .map
    @State private var picked: BluetoothDevice.ID?

    enum Layout: String { case map, list }

    private var lowBattery: [BluetoothDevice] { bt.connected.filter { ($0.battery.lowest ?? 100) <= 15 } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            PageHeader(title: L("Bluetooth"), subtitle: "\(bt.connected.count) connected · closer to your Mac means a stronger signal", page: .bluetooth) {
                HStack(spacing: 8) {
                    Button {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
                    } label: { Label("Bluetooth Settings…", systemImage: Icon.systemSettings) }
                    Button { bt.refresh() } label: { Label("Refresh", systemImage: Icon.refresh) }
                }
                .actionStyle(.secondary)
            }

            if !bt.poweredOn {
                Label("Bluetooth is off. Turn it on in Bluetooth Settings.", systemImage: Theme.Status.warning.symbol)
                    .foregroundStyle(Theme.Status.warning.color)
            }
            if !lowBattery.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "battery.25").foregroundStyle(Theme.Status.critical.color)
                    Text("\(lowBattery.map(\.name).joined(separator: ", ")) \(lowBattery.count == 1 ? "is" : "are") almost out of battery.")
                        .fontWeight(.semibold)
                    Text("Charge \(lowBattery.count == 1 ? "it" : "them") soon.").foregroundStyle(Theme.inkSecondary)
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Theme.Status.critical.color.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            ChipPicker(items: [(Layout.map, "Map"), (Layout.list, "List")], selection: $layout).fixedSize()

            if layout == .map {
                HStack(alignment: .top, spacing: Theme.gap) {
                    BluetoothRadar(devices: bt.paired, selection: $picked, symbol: symbol(for:))
                        .padding(Theme.tilePadding)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .tileSurface()
                    deviceCard(bt.paired.first { $0.id == picked } ?? bt.connected.first ?? bt.paired.first)
                        .frame(width: 280)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                .frame(maxHeight: .infinity)
                .glassAppear(2)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.gap) {
                        section("Connected", bt.connected, empty: "No devices connected.")
                        section("Paired, not connected", bt.notConnected, empty: "No other paired devices.")
                        nearbySection
                    }
                }
            }
        }
        .padding(24)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: layout)
        .onAppear { bt.refresh() }
        .aiContext(.bluetooth) { AISnapshot.bluetooth(bt) }
        .onDisappear { bt.stopScan() }
        .destructiveConfirm(
            { "Forget \($0.name)?" },
            item: $confirmForget,
            confirmTitle: "Forget",
            message: (confirmForget.map { bt.isOnlyKeyboard($0) } ?? false)
                ? "This is your only keyboard. Without it you may not be able to type until you pair another one."
                : "You'll need to pair it again to use it."
        ) { d in bt.forget(d) }
        .alert("Rename device", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let d = renaming { bt.rename(d, to: newName) } }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text("The new name is shown in Vigil. Leave it empty to restore the device's own name.")
        }
    }

    // MARK: Map detail card

    @ViewBuilder
    private func deviceCard(_ d: BluetoothDevice?) -> some View {
        if let d {
            let strength = BluetoothRadar.strength(d)
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: symbol(for: d)).font(.title2).frame(width: 44, height: 44)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name).font(.headline).lineLimit(1)
                        Text("\(bt.typeLabel(d)) · \(d.isConnected ? "Connected" : "Paired, not connected")")
                            .font(.caption).foregroundStyle(Theme.inkSecondary)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Battery").font(.caption).foregroundStyle(Theme.inkMuted)
                    if let l = d.battery.left, let r = d.battery.right {
                        batteryRow("L", l); batteryRow("R", r)
                        if let c = d.battery.caseLevel { batteryRow("Case", c) }
                    } else if let m = d.battery.main ?? d.battery.left ?? d.battery.right {
                        batteryRow(nil, m)
                    } else {
                        Text("Not reported by this device").font(.callout).foregroundStyle(Theme.inkSecondary)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Signal").font(.caption).foregroundStyle(Theme.inkMuted)
                    HStack(spacing: 6) {
                        SignalBars(rssi: d.isConnected ? d.rssi : nil)
                        Text(strength).fontWeight(.semibold)
                        if d.isConnected, let r = d.rssi { Text("\(r) dBm").font(.caption.monospacedDigit()).foregroundStyle(Theme.inkMuted) }
                    }
                    Text(strength.hasPrefix("Weak") || strength == "Very weak" ? "Move it closer to your Mac if it cuts out."
                         : d.isConnected ? "Close enough for a steady connection." : "Turn it on and bring it near to connect.")
                        .font(.caption).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if d.classic != nil {
                    Button { bt.toggleConnection(d) } label: {
                        Label(d.isConnected ? L("Disconnect") : L("Connect"),
                              systemImage: d.isConnected ? "minus.circle" : "link").frame(maxWidth: .infinity)
                    }
                    .actionStyle(d.isConnected ? .secondary : .primary)
                }
                HStack(spacing: 8) {
                    Button { newName = d.name; renaming = d } label: { Text(L("Rename…")).frame(maxWidth: .infinity) }
                    Button { confirmForget = d } label: { Text(L("Forget…")).frame(maxWidth: .infinity) }
                        .foregroundStyle(Theme.Status.critical.color)
                }
                .actionStyle(.secondary)
                .controlSize(.small)
            }
            .padding(Theme.tilePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .tileSurface()
            .id(d.id)
            .transition(.opacity)
        } else {
            EmptyState(icon: Icon.nearby, title: "No paired devices",
                       message: "Pair a device in Bluetooth Settings and it appears on the map.")
                .tileSurface()
        }
    }

    private func batteryRow(_ label: String?, _ level: Int) -> some View {
        let low = level <= 15
        let color = low ? Theme.Status.critical.color : level <= 40 ? Theme.Status.warning.color : Theme.brand
        return HStack(spacing: 8) {
            if let label { Text(label).font(.caption.weight(.bold)).frame(width: 30, alignment: .leading) }
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Theme.inkSecondary, lineWidth: 1.5)
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color)
                    .frame(width: max(2, 31 * CGFloat(level) / 100)).padding(2.5)
            }
            .frame(width: 36, height: 17)
            Text("\(level)%").fontWeight(.semibold).monospacedDigit().foregroundStyle(low ? color : .primary)
            if low { Text("Charge soon").font(.caption).foregroundStyle(color) }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Sections

    private func section(_ title: String, _ devices: [BluetoothDevice], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(title, devices.count)
            VStack(spacing: 0) {
                columnHeader
                Divider()
                if devices.isEmpty {
                    Text(empty).foregroundStyle(Theme.inkSecondary).padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(devices) { d in
                    row(d)
                    if d.id != devices.last?.id { Divider().padding(.leading, 52) }
                }
            }
            .tileSurface()
            .glassAppear(2)
        }
    }

    private var nearbySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("Nearby", bt.nearby.count)
                Spacer()
                if bt.isScanning {
                    ScanPulse()
                    StopButton { bt.stopScan() }
                } else {
                    Button { bt.startScan() } label: {
                        Label(L("Scan nearby"), systemImage: Icon.nearby)
                    }
                    .actionStyle(.secondary)
                }
            }
            VStack(spacing: 0) {
                if bt.nearby.isEmpty {
                    Text(bt.isScanning ? "Looking for devices in pairing mode…"
                         : "Scan to find devices in pairing mode near your Mac, then pair them here. Devices you already paired are listed above.")
                        .foregroundStyle(Theme.inkSecondary).padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    columnHeader
                    Divider()
                    ForEach(bt.nearby) { d in
                        row(d)
                        if d.id != bt.nearby.last?.id { Divider().padding(.leading, 52) }
                    }
                }
            }
            .tileSurface()
            .glassAppear(2)
        }
    }

    private func sectionTitle(_ title: String, _ count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.headline)
            Text("\(count)").font(.callout.monospacedDigit()).foregroundStyle(Theme.inkSecondary)
        }
    }

    private var columnHeader: some View {
        HStack {
            Text("Device").frame(maxWidth: .infinity, alignment: .leading)
            Term("Signal", Explain.signal).frame(width: 110, alignment: .leading)
            Term("Battery", Explain.battery).frame(width: 130, alignment: .leading)
            Spacer().frame(width: 150)
        }
        .font(.caption.weight(.medium)).foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    // MARK: Row

    private func row(_ d: BluetoothDevice) -> some View {
        HStack {
            HStack(spacing: 12) {
                Image(systemName: symbol(for: d))
                    .font(.title3).frame(width: 26)
                    .foregroundStyle(d.isConnected ? Color.primary : Theme.inkSecondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(d.name).lineLimit(1)
                    Text(d.transport == .lowEnergy ? "Low Energy" : bt.typeLabel(d))
                        .font(.caption).foregroundStyle(Theme.inkSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                SignalBars(rssi: d.rssi)
                if let r = d.rssi { Text("\(r) dBm").font(.caption.monospacedDigit()).foregroundStyle(Theme.inkSecondary) }
            }
            .frame(width: 110, alignment: .leading)

            BatteryCell(battery: d.battery).frame(width: 130, alignment: .leading)

            HStack(spacing: 6) {
                if d.classic != nil && (d.isConnected || bt.paired.contains { $0.id == d.id }) {
                    Button(d.isConnected ? L("Disconnect") : L("Connect")) { bt.toggleConnection(d) }
                } else if d.transport == .classic {
                    Button("Pair") { bt.pair(d) }
                }
                if bt.paired.contains(where: { $0.id == d.id }) {
                    IconMenu(help: "More actions for \(d.name)") {
                        Button(L("Rename…")) { newName = d.name; renaming = d }
                        Divider()
                        Button(L("Forget…"), role: .destructive) { confirmForget = d }
                    }
                }
            }
            .actionStyle(.secondary)
            .frame(width: 150, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .accessibilityElement(children: .contain)
    }

    private func symbol(for d: BluetoothDevice) -> String {
        let label = bt.typeLabel(d).lowercased()
        if label.contains("airpods") { return "airpods" }
        if label.contains("watch") { return "applewatch" }
        switch d.type {
        case "Keyboard": return "keyboard"
        case "Mouse": return "computermouse"
        case "Audio": return "headphones"
        case "Phone": return "iphone"
        case "Computer": return "laptopcomputer"
        default: return "dot.radiowaves.left.and.right"
        }
    }
}

/// Four bars; filled bars in the brand colour, the rest muted. Greyed out with no reading.
struct SignalBars: View {
    let rssi: Int?
    private var bars: Int {
        guard let r = rssi else { return 0 }
        return r > -55 ? 4 : r > -67 ? 3 : r > -80 ? 2 : 1
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i <= bars ? Theme.brand : Theme.inkMuted.opacity(0.35))
                    .frame(width: 3, height: CGFloat(3 * i + 2))
            }
        }
        .accessibilityLabel(rssi.map { "Signal \($0) dBm" } ?? "No signal reading")
    }
}

/// "83%", or "L 97% · R 98%" for earbuds; "—" when the device doesn't report.
struct BatteryCell: View {
    let battery: BluetoothDevice.Battery

    var body: some View {
        Group {
            if let l = battery.left, let r = battery.right {
                Text("L \(l)% · R \(r)%")
            } else if let m = battery.main ?? battery.left ?? battery.right {
                Text("\(m)%")
            } else {
                Text("—").foregroundStyle(Theme.inkMuted)
            }
        }
        .font(.callout.monospacedDigit())
        .foregroundStyle((battery.lowest ?? 100) <= 15 ? Theme.Status.critical.color : Color.primary)
        .help(battery.caseLevel.map { "Case \($0)%" } ?? "")
    }
}
