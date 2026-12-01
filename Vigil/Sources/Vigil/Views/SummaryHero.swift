import SwiftUI

/// Summary's top row: a liquid orb showing how full the startup disk is, what
/// Cleanup can free, and a free-space card with a 30-day trend.
///
/// SUM-1: side by side only when there's room (about 820 pt); otherwise the
/// free-space card stacks under the hero, so the headline never wraps one word per line.
struct SummaryHeroRow: View {
    @EnvironmentObject private var monitor: SystemMonitor
    @ObservedObject private var board = CleanupBoard.shared
    @ObservedObject private var catalog = AppCatalog.shared
    @ObservedObject private var engine = CleanupEngine.shared
    @ObservedObject private var freeLog = FreeSpaceLog.shared
    @ObservedObject private var nav = Navigator.shared

    private static let freeCardWidth: CGFloat = 320
    private static let heroMinWidth: CGFloat = 480

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Theme.gap) {
                hero.frame(minWidth: Self.heroMinWidth, maxWidth: .infinity)
                freeSpaceCard.frame(width: Self.freeCardWidth)
            }
            VStack(spacing: Theme.gap) {
                hero
                freeSpaceCard
            }
        }
        .onAppear(perform: scanIfReady)
        .onChange(of: catalog.apps.count) { _ in scanIfReady() }
    }

    private var volume: VolumeInfo? { monitor.volumes.first { $0.url.path == "/" } ?? monitor.volumes.first }

    private func scanIfReady() {
        let ids = Set(catalog.apps.map(\.bundleID).filter { !$0.isEmpty })
        board.scanIfNeeded(keepList: engine.keepList, installedBundleIDs: ids)
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 22) {
            LiquidOrb(fraction: volume?.fraction ?? 0)
                .frame(width: 150, height: 150)
            VStack(alignment: .leading, spacing: 10) {
                roomPill
                Text(headline)
                    .font(.system(size: 24, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(explainer)
                    .font(.callout).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button { nav.page = .cleanup } label: {
                        Label(board.scanned ? "Review cleanup" : "Scan for cleanup", systemImage: Icon.clean)
                            .fontWeight(.semibold)
                    }
                    .actionStyle(.primary)
                    Button { nav.page = .diskSpace } label: { Label("See disk map", systemImage: Icon.diskMap) }
                        .actionStyle(.secondary)
                }
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileSurface()
    }

    private var roomPill: some View {
        let f = volume?.fraction ?? 0
        let (text, color): (String, Color) = f < 0.8 ? ("Plenty of room", Theme.brand)
            : f < 0.9 ? ("Getting full", Theme.Status.warning.color) : ("Almost full", Theme.Status.critical.color)
        return Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(color.opacity(0.13), in: Capsule())
    }

    private var headline: String {
        if board.scanning { return "Looking for space you can free…" }
        guard board.scanned else { return volume.map { "\(Format.bytes($0.available)) free on \($0.name)." } ?? "Checking your disk…" }
        if board.totalBytes == 0 { return "Nothing to clean right now." }
        let total = Format.bytes(board.totalBytes)
        if board.safeBytes == board.totalBytes { return "\(total) can go, and all of it is Safe." }
        return "\(total) can go, and \(Format.bytes(board.safeBytes)) of it is Safe."
    }

    private var explainer: String {
        guard board.scanned, board.totalBytes > 0 else {
            return "Vigil checks caches, build folders and leftovers. Nothing is removed until you review it."
        }
        let names = board.topCategories.prefix(2).map { $0.rawValue.lowercased() }
        let lead = names.isEmpty ? "" : "Most of it is \(names.joined(separator: " and ")). "
        return lead + "Every item says what it is and whether it comes back."
    }

    // MARK: Free space

    private var freeSpaceCard: some View {
        let series = freeLog.series
        return VStack(alignment: .leading, spacing: 10) {
            Text("FREE SPACE · LAST 30 DAYS")
                .font(.caption2.weight(.semibold)).foregroundStyle(Theme.inkMuted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(volume.map { Format.bytes($0.available) } ?? "—")
                    .font(.system(size: 34, weight: .bold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .rollingNumber(volume?.available ?? 0)
                Text("free").foregroundStyle(Theme.inkSecondary)
            }
            if series.count >= 2 {
                Sparkline(values: series.map { Double($0) / 1e9 }, interval: 86_400,
                          format: { String(format: "%.1f GB", $0) }, color: Theme.brand, fillOpacity: 0.15)
                    .frame(height: 44)
            } else {
                UsageBar(fraction: volume?.fraction ?? 0, height: 8)
            }
            Text(footnote(series.count))
                .font(.caption).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileSurface()
        .contentShape(Rectangle())
        .onTapGesture { nav.page = .diskSpace }
        .glassHover()
    }

    private func footnote(_ days: Int) -> String {
        var parts: [String] = []
        if let b = board.biggest { parts.append("Biggest item: \(b.url.lastPathComponent) · \(Format.bytes(b.size))") }
        if days < 2 { parts.append("The 30-day trend appears after the second day.") }
        else if let first = freeLog.series.first, let v = volume {
            let delta = v.available - first
            parts.append("\(delta >= 0 ? "Up" : "Down") \(Format.bytes(abs(delta))) over \(days) days.")
        }
        return parts.joined(separator: " · ")
    }
}

/// A glass sphere filled to `fraction` with gently moving water. Respects Reduce Motion.
struct LiquidOrb: View {
    let fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Shown level; springs toward `fraction` so the water sloshes when it changes
    /// (and fills from empty the first time the orb appears).
    @State private var level: Double = 0
    /// Extra wave height right after a change, decaying back to calm.
    @State private var slosh: CGFloat = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let shown = min(max(level, 0.04), 0.98)
            ZStack {
                Circle().fill(Theme.brand.opacity(0.10))
                // Back wave, lighter, out of phase.
                Wave(level: shown, phase: t * 1.1 + .pi, amplitude: 4 + slosh * 0.6)
                    .fill(Theme.brand.opacity(0.45))
                Wave(level: shown, phase: t * 1.6, amplitude: 5 + slosh)
                    .fill(LinearGradient(colors: [Color(hex: 0x3fcf8e), Color(hex: 0x0f7a4b)],
                                         startPoint: .top, endPoint: .bottom))
                bubbles(t: t, level: shown)
                // Glass highlight.
                Circle()
                    .fill(LinearGradient(colors: [.white.opacity(0.55), .clear], startPoint: .topLeading, endPoint: .center))
                    .scaleEffect(0.86).offset(x: -8, y: -10).blendMode(.screen)
                VStack(spacing: 0) {
                    Text(Format.percent(fraction)).font(.system(size: 32, weight: .bold).monospacedDigit())
                        .rollingNumber(Format.percent(fraction))
                    Text("used").font(.caption.weight(.medium)).opacity(0.85)
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            }
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1.5))
            .shadow(color: Theme.brand.opacity(0.3), radius: 12, y: 6)
        }
        .onAppear { settle(to: fraction, slosh: 9) }
        .onChange(of: fraction) { settle(to: $0, slosh: abs($0 - level) > 0.005 ? 12 : 0) }
        .accessibilityElement()
        .accessibilityLabel("Startup disk")
        .accessibilityValue("\(Format.percent(fraction)) used")
    }

    private func settle(to target: Double, slosh amount: CGFloat) {
        guard !reduceMotion else { level = target; return }
        withAnimation(.spring(response: 1.4, dampingFraction: 0.55)) { level = target }
        slosh = amount
        withAnimation(.easeOut(duration: 2.2)) { slosh = 0 }
    }

    private func bubbles(t: Double, level: Double) -> some View {
        GeometryReader { geo in
            let s = geo.size.width
            ForEach(0..<4, id: \.self) { i in
                let speed = 0.12 + Double(i) * 0.05
                let progress = (t * speed + Double(i) * 0.27).truncatingRemainder(dividingBy: 1)
                let top = s * (1 - level)
                let y = s - progress * (s - top)
                Circle().fill(.white.opacity(0.55))
                    .frame(width: CGFloat(3 + i % 2 * 2))
                    .position(x: s * (0.38 + 0.08 * Double(i)), y: y)
            }
        }
    }
}

/// Water surface at `level` (0 empty … 1 full) as a sine wave. Animatable, so
/// level and wave height interpolate when they change.
private struct Wave: Shape {
    var level: Double
    var phase: Double
    var amplitude: CGFloat

    var animatableData: AnimatablePair<Double, CGFloat> {
        get { AnimatablePair(level, amplitude) }
        set { level = newValue.first; amplitude = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let y0 = rect.height * (1 - level)
        p.move(to: CGPoint(x: 0, y: rect.height))
        p.addLine(to: CGPoint(x: 0, y: y0))
        let steps = 40
        for i in 0...steps {
            let x = rect.width * CGFloat(i) / CGFloat(steps)
            let y = y0 + amplitude * CGFloat(sin(Double(i) / Double(steps) * 2 * .pi + phase))
            p.addLine(to: CGPoint(x: x, y: y))
        }
        p.addLine(to: CGPoint(x: rect.width, y: rect.height))
        p.closeSubpath()
        return p
    }
}
