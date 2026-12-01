import SwiftUI

// MARK: - Ambient backdrop

/// The window's living background: the mint → grey → lavender gradient with three
/// soft colour fields that drift very slowly, like light through frosted glass.
///
/// Cheap by design: radial gradients (no blur filters), redrawn at most 12 times a
/// second, and frozen when Reduce Motion is on or the window isn't key.
struct AmbientBackdrop: View {
    enum Intensity { case full, subtle }
    var intensity: Intensity = .full

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let paused = reduceMotion || activeState == .inactive
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: paused)) { context in
            let t = paused ? 0 : context.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let r = max(w, h)
                ZStack {
                    Theme.backdrop
                    blob(Self.mint, at: CGPoint(x: w * (0.15 + 0.06 * sin(t / 23)), y: h * (0.10 + 0.08 * cos(t / 29))), radius: r * 0.55)
                    blob(Self.lavender, at: CGPoint(x: w * (0.88 + 0.05 * cos(t / 31)), y: h * (0.92 + 0.06 * sin(t / 19))), radius: r * 0.60)
                    blob(Self.peach, at: CGPoint(x: w * (0.70 + 0.10 * sin(t / 37)), y: h * (0.20 + 0.10 * sin(t / 41))), radius: r * 0.40)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func blob(_ color: Color, at center: CGPoint, radius: CGFloat) -> some View {
        let strength: Double = (intensity == .full ? 1 : 0.55) * (scheme == .dark ? 0.35 : 1)
        return RadialGradient(colors: [color.opacity(0.55 * strength), color.opacity(0)],
                              center: .center, startRadius: 0, endRadius: radius)
            .frame(width: radius * 2, height: radius * 2)
            .position(center)
            .blendMode(scheme == .dark ? .plusLighter : .normal)
    }

    private static let mint = Color(hex: 0x7fdcb0)
    private static let lavender = Color(hex: 0xb9a8f2)
    private static let peach = Color(hex: 0xffc9a3)
}

// MARK: - Motion

extension View {
    /// Fades and lifts a section in when the page appears; `index` staggers siblings.
    func glassAppear(_ index: Int = 0) -> some View { modifier(GlassAppear(index: index)) }

    /// A gentle lift on hover for tiles you can click.
    func glassHover() -> some View { modifier(GlassHover()) }
}

private struct GlassAppear: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .onAppear {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85).delay(reduceMotion ? 0 : Double(index) * 0.06)) {
                    shown = true
                }
            }
    }
}

private struct GlassHover: ViewModifier {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(hovering && !reduceMotion ? 1.012 : 1)
            .shadow(color: Theme.brand.opacity(hovering ? 0.14 : 0), radius: 16, y: 6)
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: hovering)
            .onHover { hovering = $0 }
    }
}

// MARK: - Window chrome

extension View {
    /// Lets the backdrop run under the window toolbar instead of a grey strip.
    @ViewBuilder
    func glassToolbar() -> some View {
        self.toolbarBackground(.hidden, for: .windowToolbar)
    }
}

// MARK: - Signature animations

extension View {
    /// Digits roll to their new value (macOS 14+); plain update earlier.
    @ViewBuilder
    func rollingNumber<V: Equatable>(_ value: V) -> some View {
        if #available(macOS 14.0, *) {
            self.contentTransition(.numericText())
                .animation(.spring(response: 0.45, dampingFraction: 0.82), value: value)
        } else {
            self
        }
    }

    /// SF Symbol bounces when `value` changes (macOS 14+).
    @ViewBuilder
    func bounceOnChange<V: Equatable>(_ value: V) -> some View {
        if #available(macOS 14.0, *) { self.symbolEffect(.bounce, value: value) } else { self }
    }
}

/// Radar pulse shown while a scan runs: rings expand out of a brand-green dot.
struct ScanPulse: View {
    @State private var go = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(Theme.brand.opacity(0.7), lineWidth: 1.5)
                    .scaleEffect(go ? 1 : 0.15)
                    .opacity(go ? 0 : 0.9)
                    .animation(reduceMotion ? nil
                               : .easeOut(duration: 1.8).repeatForever(autoreverses: false).delay(Double(i) * 0.6),
                               value: go)
            }
            Circle().fill(Theme.brand).frame(width: 6, height: 6)
                .shadow(color: Theme.brand.opacity(0.6), radius: 4)
        }
        .frame(width: 22, height: 22)
        .onAppear { go = true }
        .accessibilityLabel("Scanning")
    }
}

/// Shown over a page after a clean that had no failures: a check mark draws
/// itself, the freed amount counts up, and glass bubbles rise. Dismisses itself.
struct CleanCelebration: View {
    let bytes: Int64
    let detail: String
    var onDone: () -> Void

    @State private var start = Date()
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let countUp: Double = 1.0
    private static let hold: Double = 2.6

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = reduceMotion ? Self.countUp : context.date.timeIntervalSince(start)
            let p = Self.ease(min(t / Self.countUp, 1))
            ZStack {
                if !reduceMotion { bubbles(t: t) }
                VStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Theme.brand.opacity(0.14)).frame(width: 84, height: 84)
                            .scaleEffect(0.8 + 0.2 * p)
                        Circle().trim(from: 0, to: p).stroke(Theme.brand, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90)).frame(width: 72, height: 72)
                        CheckShape().trim(from: 0, to: Self.ease(min(max((t - 0.35) / 0.45, 0), 1)))
                            .stroke(Theme.brand, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                            .frame(width: 34, height: 26)
                    }
                    Text("Freed \(Format.bytes(Int64(Double(bytes) * p)))")
                        .font(.system(size: 28, weight: .bold).monospacedDigit())
                    Text(detail).font(.callout).foregroundStyle(Theme.inkSecondary)
                }
                .padding(.horizontal, 36).padding(.vertical, 28)
                .floatingGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.tileHighlight, lineWidth: 1))
                .shadow(color: Theme.brand.opacity(0.25), radius: 30, y: 10)
                .scaleEffect(visible ? 1 : 0.85)
                .opacity(visible ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: dismiss)
        .onAppear {
            start = Date()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { visible = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.hold, execute: dismiss)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isModal)
    }

    private func dismiss() {
        guard visible else { return }
        withAnimation(.easeIn(duration: 0.25)) { visible = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: onDone)
    }

    /// Fourteen bubbles rising from below the card, each on its own track.
    private func bubbles(t: Double) -> some View {
        GeometryReader { geo in
            ForEach(0..<14, id: \.self) { i in
                let seed = Double((i * 37) % 100) / 100
                let rise = max(t - seed * 0.6, 0) / 1.9
                let size = CGFloat(6 + (i * 7) % 12)
                Circle()
                    .fill(LinearGradient(colors: [.white.opacity(0.9), Theme.brand.opacity(0.35)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 0.5))
                    .frame(width: size, height: size)
                    .position(x: geo.size.width * (0.3 + 0.4 * seed) + CGFloat(sin(rise * 6 + Double(i))) * 14,
                              y: geo.size.height * (0.75 - 0.6 * rise))
                    .opacity(rise > 0 ? max(0, 1 - rise) : 0)
            }
        }
        .allowsHitTesting(false)
    }

    private static func ease(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
}

private struct CheckShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.38, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}
