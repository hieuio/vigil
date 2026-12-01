import SwiftUI
import VigilShared

/// Processes as bubbles: size is CPU or memory, solid for apps you opened, faded for
/// background tasks, each with its real icon. Shows the busiest `limit` processes;
/// the table has the rest.
///
/// Layout: radii are scaled so all bubbles together cover at most ~48% of the area
/// (so they always fit), then a few rounds of collision relaxation push overlapping
/// bubbles apart and keep them inside the box. Existing bubbles keep their place
/// between updates and only drift as their size changes; new ones start near the centre.
struct ProcessBubbles: View {
    enum Metric: String, CaseIterable { case cpu = "CPU", memory = "Memory" }

    let rows: [ProcessRow]
    /// Every process by PID, so helpers can borrow their parent app's icon.
    let all: [pid_t: ProcessRow]
    let metric: Metric
    @Binding var selection: pid_t?
    var limit = 24

    @State private var positions: [pid_t: CGPoint] = [:]
    @State private var lastSize: CGSize = .zero

    private func value(_ r: ProcessRow) -> Double {
        metric == .cpu ? max(r.cpu, 0.5) : Double(max(r.memory, 1_000_000))
    }

    private var shown: [ProcessRow] {
        Array(rows.filter { !$0.noAccess }.sorted { value($0) > value($1) }.prefix(limit))
    }

    /// Radius per PID, scaled to fit `size`.
    private func radii(_ list: [ProcessRow], in size: CGSize) -> [pid_t: CGFloat] {
        guard !list.isEmpty, size.width > 0, size.height > 0 else { return [:] }
        let raw = list.map { CGFloat(sqrt(value($0))) }
        let sumSq = raw.reduce(0) { $0 + $1 * $1 }
        let budget = size.width * size.height * 0.48 / .pi
        let k = sqrt(budget / max(sumSq, 0.0001))
        let maxR = min(size.width, size.height) * 0.24
        var out: [pid_t: CGFloat] = [:]
        for (r, v) in zip(list, raw) { out[r.pid] = min(maxR, max(15, v * k)) }
        return out
    }

    var body: some View {
        GeometryReader { geo in
            let list = shown
            let rad = radii(list, in: geo.size)
            let sig = list.map { "\($0.pid):\(Int(rad[$0.pid] ?? 0))" }.joined(separator: ",") + "|\(Int(geo.size.width))x\(Int(geo.size.height))|\(metric.rawValue)"
            ZStack {
                ForEach(list) { r in
                    bubble(r, radius: rad[r.pid] ?? 15)
                        .position(positions[r.pid] ?? CGPoint(x: geo.size.width / 2, y: geo.size.height / 2))
                }
            }
            .animation(.spring(response: 0.7, dampingFraction: 0.8), value: positions)
            .onAppear { relax(list, rad, in: geo.size) }
            .onChange(of: sig) { _ in relax(list, rad, in: geo.size) }
        }
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Busiest processes by \(metric.rawValue.lowercased())")
    }

    private func relax(_ list: [ProcessRow], _ rad: [pid_t: CGFloat], in size: CGSize) {
        guard size.width > 40, size.height > 40, !list.isEmpty else { return }
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let resized = size != lastSize
        var p: [CGPoint] = []
        let r = list.map { rad[$0.pid] ?? 15 }
        // Seed: keep old spots (rescaled if the view changed size); newcomers on a small spiral.
        for (i, row) in list.enumerated() {
            if let old = positions[row.pid], !resized || lastSize.width == 0 {
                p.append(old)
            } else if let old = positions[row.pid], lastSize.width > 0 {
                p.append(CGPoint(x: old.x * size.width / lastSize.width, y: old.y * size.height / lastSize.height))
            } else {
                let a = Double(i) * 2.399963   // golden angle
                let d = 8 * sqrt(Double(i))
                p.append(CGPoint(x: c.x + CGFloat(cos(a) * d) * (size.width / size.height), y: c.y + CGFloat(sin(a) * d)))
            }
        }
        let gap: CGFloat = 4
        for _ in 0..<80 {
            var moved = false
            for i in 0..<p.count {
                // Gentle pull to the centre keeps the cluster compact.
                p[i].x += (c.x - p[i].x) * 0.012
                p[i].y += (c.y - p[i].y) * 0.012
                for j in (i + 1)..<p.count {
                    let dx = p[j].x - p[i].x, dy = p[j].y - p[i].y
                    var d = sqrt(dx * dx + dy * dy)
                    let need = r[i] + r[j] + gap
                    if d < need {
                        if d < 0.01 { d = 0.01 }
                        let push = (need - d) / 2
                        let ux = d > 0.01 ? dx / d : 1, uy = d > 0.01 ? dy / d : 0
                        // Bigger bubbles move less.
                        let wi = r[j] / (r[i] + r[j]), wj = r[i] / (r[i] + r[j])
                        p[i].x -= ux * push * 2 * wi; p[i].y -= uy * push * 2 * wi
                        p[j].x += ux * push * 2 * wj; p[j].y += uy * push * 2 * wj
                        moved = true
                    }
                }
                p[i].x = min(max(p[i].x, r[i] + 2), size.width - r[i] - 2)
                p[i].y = min(max(p[i].y, r[i] + 2), size.height - r[i] - 2)
            }
            if !moved { break }
        }
        lastSize = size
        positions = Dictionary(uniqueKeysWithValues: zip(list.map(\.pid), p))
    }

    private func bubble(_ r: ProcessRow, radius: CGFloat) -> some View {
        let icon = ProcessIcons.resolve(r, in: all)
        let base: Color = metric == .memory ? Theme.Metric.memory.color : Theme.Metric.cpu.color
        let color = r.isApp ? base : Theme.inkMuted
        let on = selection == r.pid
        let label = metric == .cpu ? String(format: "%.0f%%", r.cpu) : Format.bytes(r.memory)
        let iconSize = min(radius * (radius > 34 ? 0.72 : 1.05), 44)
        return Button { selection = r.pid } label: {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [color.opacity(r.isApp ? 0.32 : 0.16), color.opacity(r.isApp ? 0.18 : 0.08)],
                                         startPoint: .top, endPoint: .bottom))
                    .background(Circle().fill(.ultraThinMaterial))
                    .overlay(Circle().strokeBorder(color.opacity(r.isApp ? 0.65 : 0.3), lineWidth: r.isApp ? 1.5 : 1))
                    .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.28), .clear], startPoint: .topLeading, endPoint: .center)))
                if on {
                    Circle().strokeBorder(Theme.brand, style: StrokeStyle(lineWidth: 2, dash: [4, 4])).padding(-5)
                }
                VStack(spacing: 2) {
                    ProcessIconView(icon: icon, size: iconSize)
                        .opacity(r.isApp ? 1 : 0.85)
                    if radius > 34 {
                        Text(r.name)
                            .font(.system(size: min(12, radius / 4), weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: radius * 1.6)
                        Text(label)
                            .font(.system(size: min(11, radius / 4.4), weight: .bold).monospacedDigit())
                            .foregroundStyle(color == Theme.inkMuted ? Theme.inkSecondary : base)
                    }
                }
            }
            .frame(width: radius * 2, height: radius * 2)
            .shadow(color: color.opacity(on ? 0.35 : 0.15), radius: on ? 10 : 4, y: 2)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: radius)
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
