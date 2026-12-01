import SwiftUI
import VigilShared

/// Processes as bubbles: size is CPU or memory, solid for apps you opened, faded for
/// background tasks. Shows the busiest `limit` processes; the table has the rest.
///
/// Positions are packed once per set of processes (and per metric or size change), so
/// bubbles stay put while live readings change their size.
struct ProcessBubbles: View {
    enum Metric: String, CaseIterable { case cpu = "CPU", memory = "Memory" }

    let rows: [ProcessRow]
    let metric: Metric
    @Binding var selection: pid_t?
    var limit = 28

    @State private var layout: [pid_t: CGPoint] = [:]
    @State private var layoutKey = ""

    private func value(_ r: ProcessRow) -> Double { metric == .cpu ? max(r.cpu, 0.1) : Double(r.memory) }

    private var shown: [ProcessRow] {
        Array(rows.filter { !$0.noAccess }.sorted { value($0) > value($1) }.prefix(limit))
    }

    var body: some View {
        GeometryReader { geo in
            let list = shown
            let top = list.first.map(value) ?? 1
            let maxR = min(geo.size.width, geo.size.height) * 0.17
            let key = "\(metric.rawValue)|\(Int(geo.size.width))x\(Int(geo.size.height))|\(list.map(\.pid).sorted())"
            ZStack {
                ForEach(list) { r in
                    let radius = max(14, maxR * CGFloat(sqrt(value(r) / top)))
                    bubble(r, radius: radius)
                        .position(layout[r.pid] ?? CGPoint(x: geo.size.width / 2, y: geo.size.height / 2))
                }
            }
            .animation(.spring(response: 0.6, dampingFraction: 0.75), value: layoutKey)
            .onAppear { relayout(list, top: top, maxR: maxR, size: geo.size, key: key) }
            .onChange(of: key) { relayout(list, top: top, maxR: maxR, size: geo.size, key: $0) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Busiest processes by \(metric.rawValue.lowercased())")
    }

    /// Greedy spiral packing, biggest first, from the centre outward.
    private func relayout(_ list: [ProcessRow], top: Double, maxR: CGFloat, size: CGSize, key: String) {
        guard size.width > 0, size.height > 0 else { return }
        var placed: [(CGPoint, CGFloat)] = []
        var out: [pid_t: CGPoint] = [:]
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let aspect = size.width / max(size.height, 1)
        for r in list {
            let radius = max(14, maxR * CGFloat(sqrt(value(r) / top)))
            var a: CGFloat = 0, d: CGFloat = 0, p = c
            while d < max(size.width, size.height) {
                p = CGPoint(x: c.x + cos(a) * d * aspect, y: c.y + sin(a) * d)
                let inside = p.x - radius > 2 && p.x + radius < size.width - 2 && p.y - radius > 2 && p.y + radius < size.height - 2
                if inside && placed.allSatisfy({ hypot($0.0.x - p.x, $0.0.y - p.y) > $0.1 + radius + 4 }) { break }
                a += 0.35; d += 0.8
            }
            placed.append((p, radius)); out[r.pid] = p
        }
        layout = out
        layoutKey = key
    }

    private func bubble(_ r: ProcessRow, radius: CGFloat) -> some View {
        let tint = r.isApp ? Theme.Metric.cpu.color : Theme.inkMuted
        let color = metric == .memory ? (r.isApp ? Theme.Metric.memory.color : Theme.inkMuted) : tint
        let on = selection == r.pid
        let label = metric == .cpu ? String(format: "%.0f%%", r.cpu) : Format.bytes(r.memory)
        return Button { selection = r.pid } label: {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [color.opacity(r.isApp ? 0.95 : 0.5), color.opacity(r.isApp ? 0.75 : 0.35)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .topLeading, endPoint: .center)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
                if on {
                    Circle().strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                        .padding(-6)
                }
                if radius > 26 {
                    VStack(spacing: 1) {
                        Text(r.name).font(.system(size: min(13, radius / 3.4), weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(label).font(.system(size: 10.5, weight: .medium).monospacedDigit()).opacity(0.9)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                } else {
                    Text(String(r.name.prefix(1)).uppercased()).font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                }
            }
            .frame(width: radius * 2, height: radius * 2)
            .shadow(color: color.opacity(0.3), radius: on ? 10 : 4, y: 3)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.6, dampingFraction: 0.75), value: radius)
        .help("\(r.name) · \(String(format: "%.1f%%", r.cpu)) CPU · \(Format.bytes(r.memory))")
        .accessibilityLabel(r.name)
        .accessibilityValue("\(String(format: "%.0f percent", r.cpu)) CPU, \(Format.bytes(r.memory)) memory")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One plain sentence about the selected process, for the inspector.
enum ProcessVerdict {
    static func text(_ r: ProcessRow, totalMemory: UInt64) -> (String, Color) {
        if r.cpu > 60 {
            return (r.isApp
                ? "\(r.name) is working hard. That's normal while it builds, exports or loads. If it stays this high when you're not using it, quit and reopen it."
                : "\(r.name) is a busy background task. It usually calms down within a few minutes.",
                Theme.Status.warning.color)
        }
        if totalMemory > 0, Double(r.memory) / Double(totalMemory) > 0.08 {
            return ("\(r.name) is holding a lot of memory. Quitting it would free about \(Format.bytes(r.memory)) for other apps.", Theme.Metric.memory.color)
        }
        if !r.isApp, r.user == "root" || r.user.hasPrefix("_") {
            return ("Part of macOS. It runs as \(r.user). Leave it alone; macOS restarts it if it stops.", Theme.inkSecondary)
        }
        return ("\(r.name) looks healthy: light on CPU and memory right now.", Theme.brand)
    }
}
