import SwiftUI

/// Bluetooth as a map: this Mac in the middle, each device placed by signal strength
/// (closer means stronger), with its battery drawn as a ring around it. Devices that
/// aren't connected sit on the dashed outer ring.
///
/// Pulses outward from the Mac unless Reduce Motion is on.
struct BluetoothRadar: View {
    let devices: [BluetoothDevice]
    @Binding var selection: BluetoothDevice.ID?
    let symbol: (BluetoothDevice) -> String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @State private var pulse = false

    /// 0 (at the Mac) … 1 (outer ring).
    static func distance(_ d: BluetoothDevice) -> CGFloat {
        guard d.isConnected, let r = d.rssi else { return 1 }
        // −45 dBm or better sits close in; −85 dBm or worse sits at the weak ring.
        return 0.36 + 0.54 * min(1, max(0, CGFloat(-r - 45) / 40))
    }

    static func strength(_ d: BluetoothDevice) -> String {
        guard d.isConnected, let r = d.rssi else { return "No signal" }
        return r > -55 ? "Strong" : r > -67 ? "Good" : r > -80 ? "Weak" : "Very weak"
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let rx = size.width / 2 - 56, ry = size.height / 2 - 52
            ZStack {
                rings(center: center, rx: rx, ry: ry)
                if !reduceMotion && activeState != .inactive {
                    ForEach(0..<2, id: \.self) { i in
                        Ellipse()
                            .fill(Theme.brand.opacity(0.10))
                            .frame(width: rx * 2, height: ry * 2)
                            .scaleEffect(pulse ? 1 : 0.15)
                            .opacity(pulse ? 0 : 0.6)
                            .position(center)
                            .animation(.easeOut(duration: 3.2).repeatForever(autoreverses: false).delay(Double(i) * 1.6), value: pulse)
                    }
                }
                ForEach(Array(devices.enumerated()), id: \.element.id) { i, d in
                    let p = point(i, d, center: center, rx: rx, ry: ry)
                    Path { path in path.move(to: center); path.addLine(to: p) }
                        .stroke(d.isConnected ? Theme.brand.opacity(0.35) : Theme.inkMuted.opacity(0.3),
                                style: StrokeStyle(lineWidth: selection == d.id ? 2 : 1, dash: d.isConnected ? [] : [3, 5]))
                }
                macBadge.position(center)
                ForEach(Array(devices.enumerated()), id: \.element.id) { i, d in
                    node(d)
                        .position(point(i, d, center: center, rx: rx, ry: ry))
                        .animation(.spring(response: 0.6, dampingFraction: 0.7), value: d.rssi)
                }
            }
        }
        .onAppear { pulse = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bluetooth devices around this Mac")
    }

    private func point(_ i: Int, _ d: BluetoothDevice, center: CGPoint, rx: CGFloat, ry: CGFloat) -> CGPoint {
        let n = max(devices.count, 1)
        let a = -Double.pi / 2 + Double(i) * 2 * .pi / Double(n) + 0.4
        let r = Self.distance(d)
        return CGPoint(x: center.x + CGFloat(cos(a)) * rx * r, y: center.y + CGFloat(sin(a)) * ry * r)
    }

    private func rings(center: CGPoint, rx: CGFloat, ry: CGFloat) -> some View {
        ZStack {
            ForEach([0.5, 0.9, 1.0], id: \.self) { f in
                Ellipse()
                    .stroke(Theme.inkMuted.opacity(f == 1 ? 0.25 : 0.15),
                            style: StrokeStyle(lineWidth: 1, dash: f == 1 ? [4, 6] : []))
                    .frame(width: rx * 2 * f, height: ry * 2 * f)
                    .position(center)
            }
            Text("STRONG").position(x: center.x, y: center.y - ry * 0.5 - 8)
            Text("WEAK").position(x: center.x, y: center.y - ry * 0.9 - 8)
            Text("NOT CONNECTED").position(x: center.x, y: center.y + ry + 10)
        }
        .font(.system(size: 9, weight: .bold)).tracking(1)
        .foregroundStyle(Theme.inkMuted)
        .accessibilityHidden(true)
    }

    private var macBadge: some View {
        VStack(spacing: 4) {
            Image(systemName: "laptopcomputer")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(LinearGradient(colors: [Theme.brand, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                .padding(12)
                .background(Circle().fill(.regularMaterial))
                .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1))
                .shadow(color: Theme.brand.opacity(0.3), radius: 10, y: 4)
            Text("This Mac").font(.caption.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
        }
        .accessibilityHidden(true)
    }

    private func node(_ d: BluetoothDevice) -> some View {
        let level = d.battery.lowest
        let ringColor: Color = level.map { $0 <= 15 ? Theme.Status.critical.color : $0 <= 40 ? Theme.Status.warning.color : Theme.brand } ?? .clear
        let on = selection == d.id
        return Button { selection = d.id } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(.background).frame(width: 48, height: 48)
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 5).frame(width: 48, height: 48)
                    if let level {
                        Circle().trim(from: 0, to: CGFloat(level) / 100)
                            .stroke(ringColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 48, height: 48)
                    }
                    Image(systemName: symbol(d))
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(d.isConnected ? Color.primary : Theme.inkMuted)
                }
                .overlay(Circle().strokeBorder(Theme.brand, lineWidth: on ? 2 : 0).frame(width: 62, height: 62))
                .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                Text(d.name).font(.caption.weight(.semibold)).lineLimit(1).frame(maxWidth: 120)
                    .foregroundStyle(d.isConnected ? Color.primary : Theme.inkSecondary)
                Text(d.isConnected ? (level.map { "\($0)%" } ?? "Connected") : "Not connected")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(level.map { $0 <= 15 } == true ? Theme.Status.critical.color : Theme.inkMuted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassHover()
        .accessibilityLabel(d.name)
        .accessibilityValue("\(Self.strength(d)) signal\(level.map { ", battery \($0) percent" } ?? "")")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
