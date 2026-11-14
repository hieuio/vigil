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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(title: L("Bluetooth"), subtitle: "Controller on \(Host.current().localizedName ?? "this Mac")") {
                    HStack(spacing: 8) {
                        Button("Bluetooth Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
                        }
                        Button { bt.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    }
                    .glassButtonStyle()
                }

                if !bt.poweredOn {
                    Label("Bluetooth is off. Turn it on in Bluetooth Settings.", systemImage: Theme.Status.warning.symbol)
                        .foregroundStyle(Theme.Status.warning.color)
                }

                section("Connected", bt.connected, empty: "No devices connected.")
                section("Paired, not connected", bt.notConnected, empty: "No other paired devices.")
                nearbySection
            }
            .padding(24)
        }
        .onAppear { bt.refresh() }
        .aiContext(.bluetooth) { AISnapshot.bluetooth(bt) }
        .onDisappear { bt.stopScan() }
        .alert("Forget \(confirmForget?.name ?? "")?", isPresented: Binding(
            get: { confirmForget != nil }, set: { if !$0 { confirmForget = nil } })) {
            Button("Forget", role: .destructive) { if let d = confirmForget { bt.forget(d) } }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            if let d = confirmForget, bt.isOnlyKeyboard(d) {
                Text("This is your only keyboard. Without it you may not be able to type until you pair another one.")
            } else {
                Text("You'll need to pair it again to use it.")
            }
        }
        .alert("Rename device", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let d = renaming { bt.rename(d, to: newName) } }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text("The new name is shown in Vigil. Leave it empty to restore the device's own name.")
        }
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
        }
    }

    private var nearbySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("Nearby", bt.nearby.count)
                Spacer()
                if bt.isScanning {
                    ProgressView().controlSize(.small)
                    Button("Stop") { bt.stopScan() }.glassButtonStyle()
                } else {
                    Button { bt.startScan() } label: {
                        Label(L("Scan nearby"), systemImage: "dot.radiowaves.left.and.right")
                    }
                    .glassButtonStyle()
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
            Text("Signal").frame(width: 110, alignment: .leading)
            Text("Battery").frame(width: 130, alignment: .leading)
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
                    Menu {
                        Button(L("Rename…")) { newName = d.name; renaming = d }
                        Divider()
                        Button(L("Forget…"), role: .destructive) { confirmForget = d }
                    } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28)
                }
            }
            .glassButtonStyle()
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
                    .fill(i <= bars ? Theme.brand : Color.secondary.opacity(0.3))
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
