import SwiftUI

/// Full-panel scan animation used by Cleanup, Agents and Disk space.
///
/// Everything it shows is real: the step list comes from the scanner's own progress
/// messages, the counters from what it has found so far. Nothing is faked to look busy.
///
/// - A glass orb with a sweeping radar beam, two counter-rotating dashed rings and
///   particles drifting in toward the centre ("pulling in" what it finds).
/// - The symbol for the current step in the middle, swapping as the scan moves on.
/// - The total found so far, rolling up.
/// - A checklist of steps: done ones tick, the current one pulses.
/// - A shimmering progress bar and the path being read right now.
///
/// Reduce Motion: no beam, rings or particles; the orb, counters and checklist stay.
/// Pauses its timeline when the window is in the background.
struct ScanStage: View {
    struct Step: Hashable {
        let title: String
        let symbol: String
    }

    let title: String
    let steps: [Step]
    /// The scanner's latest progress message. Matched to `steps` by prefix.
    let current: String
    /// Big number under the orb, e.g. "3.2 GB" or "48,210 files". Nil hides it.
    var found: String? = nil
    var foundCaption: String = "found so far"
    /// Path or detail line under the checklist.
    var detail: String? = nil
    var tint: Color = Theme.brand

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @State private var startedAt = Date()

    private var index: Int {
        steps.firstIndex { current.hasPrefix($0.title) || $0.title.hasPrefix(current) && !current.isEmpty } ?? 0
    }

    private var fraction: Double {
        guard !steps.isEmpty else { return 1 }   // open-ended scan: full bar, shimmer only
        return (Double(index) + 0.5) / Double(steps.count)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || activeState == .inactive)) { ctx in
            let t = ctx.date.timeIntervalSince(startedAt)
            VStack(spacing: 18) {
                orb(t: t)
                    .frame(width: 176, height: 176)

                VStack(spacing: 4) {
                    Text(title).font(.title3.weight(.semibold))
                    if let found {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(found)
                                .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(LinearGradient(colors: [tint, tint.opacity(0.7)],
                                                                startPoint: .top, endPoint: .bottom))
                                .rollingNumber(found)
                            Text(foundCaption).font(.callout).foregroundStyle(Theme.inkSecondary)
                        }
                    }
                }

                if !steps.isEmpty { checklist.frame(maxWidth: 520) }

                VStack(spacing: 6) {
                    ShimmerBar(fraction: fraction, tint: tint, t: reduceMotion ? 0 : t)
                        .frame(width: 320, height: 6)
                    HStack {
                        Text(detail ?? " ")
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        Text(String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)).monospacedDigit()
                    }
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.inkMuted)
                    .frame(width: 320)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { startedAt = Date() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(steps.indices.contains(index) ? steps[index].title : current)")
        .accessibilityValue(found.map { "\($0) \(foundCaption)" } ?? "")
        .accessibilityAddTraits(.updatesFrequently)
    }

    // MARK: Orb

    private func orb(t: Double) -> some View {
        ZStack {
            // Soft halo that breathes.
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(0.28), .clear], center: .center,
                                     startRadius: 40, endRadius: 100))
                .scaleEffect(reduceMotion ? 1 : 1 + 0.06 * sin(t * 2.2))

            // Glass body.
            Circle()
                .fill(.ultraThinMaterial)
                .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.35), .clear, tint.opacity(0.10)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1))
                .shadow(color: tint.opacity(0.25), radius: 18, y: 8)
                .padding(14)

            if !reduceMotion {
                // Radar beam.
                Circle()
                    .fill(AngularGradient(gradient: Gradient(stops: [
                        .init(color: tint.opacity(0), location: 0),
                        .init(color: tint.opacity(0), location: 0.70),
                        .init(color: tint.opacity(0.45), location: 0.98),
                        .init(color: .white.opacity(0.8), location: 1),
                    ]), center: .center))
                    .rotationEffect(.radians(t * 2.4))
                    .padding(20)
                    .mask(Circle().padding(20))
                    .blendMode(.plusLighter)

                // Counter-rotating dashed rings.
                Circle()
                    .stroke(tint.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 7]))
                    .rotationEffect(.radians(-t * 0.6))
                    .padding(4)
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(LinearGradient(colors: [tint, tint.opacity(0)], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.radians(t * 1.3))

                particles(t: t)
            }

            // Inner ring with the step's symbol.
            Circle()
                .fill(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.70)], startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1))
                .frame(width: 64, height: 64)
                .scaleEffect(reduceMotion ? 1 : 1 + 0.04 * sin(t * 3))
                .shadow(color: tint.opacity(0.5), radius: 10, y: 4)
            stepSymbol
        }
    }

    @ViewBuilder private var stepSymbol: some View {
        let symbol = steps.indices.contains(index) ? steps[index].symbol : Icon.scan
        let image = Image(systemName: symbol)
            .font(.system(size: 26, weight: .semibold))
            .foregroundStyle(.white)
            .id(symbol)
            .transition(.asymmetric(insertion: .scale(scale: 0.4).combined(with: .opacity),
                                    removal: .scale(scale: 1.6).combined(with: .opacity)))
        ZStack { image }.animation(.spring(response: 0.45, dampingFraction: 0.7), value: symbol)
    }

    /// Dots that start at the rim and fall into the centre, then start over.
    private func particles(t: Double) -> some View {
        GeometryReader { geo in
            let r = min(geo.size.width, geo.size.height) / 2
            ForEach(0..<10, id: \.self) { i in
                let seed = Double(i) * 0.61803
                let life = (t * 0.45 + seed).truncatingRemainder(dividingBy: 1)
                let angle = seed * 2 * .pi * 3 + t * 0.2
                let dist = r * (1 - life) * 0.92
                Circle()
                    .fill(i % 3 == 0 ? Color.white : tint)
                    .frame(width: 3 + CGFloat(i % 2), height: 3 + CGFloat(i % 2))
                    .opacity(sin(life * .pi) * 0.9)
                    .position(x: r + cos(angle) * dist, y: r + sin(angle) * dist)
            }
        }
    }

    // MARK: Checklist

    private var checklist: some View {
        let cols = [GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .leading)]
        return LazyVGrid(columns: cols, alignment: .leading, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                StepChip(step: step, state: i < index ? .done : i == index ? .active : .pending, tint: tint)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: index)
    }
}

private struct StepChip: View {
    enum Phase { case done, active, pending }
    let step: ScanStage.Step
    let state: Phase
    let tint: Color

    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                switch state {
                case .done:
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(tint)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                case .active:
                    ScanPulse().scaleEffect(0.75)
                case .pending:
                    Image(systemName: "circle").foregroundStyle(Theme.inkMuted.opacity(0.6))
                }
            }
            .frame(width: 16, height: 16)
            Text(step.title)
                .font(.caption.weight(state == .active ? .semibold : .regular))
                .foregroundStyle(state == .pending ? Theme.inkMuted : Color.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Capsule().fill(state == .active ? tint.opacity(0.14) : Color.primary.opacity(0.04))
        }
        .overlay {
            Capsule().strokeBorder(state == .active ? tint.opacity(0.45) : Theme.tileBorder.opacity(0.6), lineWidth: 1)
        }
        .scaleEffect(state == .active ? 1.03 : 1)
    }
}

/// Progress bar with a light band sweeping across the filled part.
private struct ShimmerBar: View {
    let fraction: Double
    let tint: Color
    let t: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * max(min(fraction, 1), 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: w)
                    .overlay {
                        let band = (t * 0.7).truncatingRemainder(dividingBy: 1)
                        LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 60)
                            .offset(x: -30 + band * (w + 60) - w / 2)
                            .opacity(t == 0 ? 0 : 1)
                    }
                    .clipShape(Capsule())
                    .animation(.spring(response: 0.6, dampingFraction: 0.85), value: fraction)
            }
        }
    }
}

// MARK: - Step lists

extension ScanStage {
    /// Mirrors the `progress(...)` calls in `CleanupScanner.scan`.
    static let cleanupSteps: [Step] = [
        .init(title: "Caches", symbol: "square.stack.3d.up"),
        .init(title: "Package caches", symbol: "shippingbox"),
        .init(title: "Build folders", symbol: "hammer"),
        .init(title: "Leftovers", symbol: "puzzlepiece"),
        .init(title: "Logs and temp files", symbol: "doc.text"),
        .init(title: "Simulators", symbol: "iphone"),
        .init(title: "Homebrew", symbol: "mug"),
        .init(title: "Large files", symbol: "externaldrive"),
    ]

    /// Mirrors the `progress(...)` calls in `AgentScanner.scan`.
    static let agentSteps: [Step] = [
        .init(title: "Claude Code chats", symbol: "asterisk"),
        .init(title: "Codex chats", symbol: "chevron.left.forwardslash.chevron.right"),
        .init(title: "Worktrees", symbol: Icon.worktree),
    ]
}
