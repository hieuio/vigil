import AppKit
import SwiftUI

/// Design tokens. Values come from the validated reference data-viz palette
/// (see DESIGN.md §4); light and dark are separate selected steps, not a flip.
enum Theme {
    // MARK: Layout

    static let gap: CGFloat = 16          // bento gutter
    static let tilePadding: CGFloat = 16
    static let radius: CGFloat = 16       // content tiles; windows own their own radius
    static let panelRadius: CGFloat = 18  // the floating sidebar panel
    static let shellInset: CGFloat = 10   // gap between window edge, sidebar and content
    static let heroFigure: CGFloat = 52   // exactly one per view

    // MARK: Surfaces & ink

    static let canvas = dynamic(light: 0xf4f4f2, dark: 0x0b0b0c)
    /// Frosted white over the window backdrop in light mode; near-opaque in dark
    /// so charts keep their contrast.
    static let tile = dynamic(light: 0xffffff, dark: 0x171718, lightAlpha: 0.78, darkAlpha: 0.92)
    static let tileBorder = Color.primary.opacity(0.08)
    /// Inner top highlight that gives tiles their glass edge (light mode only).
    static let tileHighlight = dynamic(light: 0xffffff, dark: 0xffffff, lightAlpha: 0.75, darkAlpha: 0.04)
    /// Top-down sheen under tile content: brighter glass at the top edge.
    static let tileSheen = dynamic(light: 0xffffff, dark: 0xffffff, lightAlpha: 0.55, darkAlpha: 0.035)

    /// Window backdrop: mint → grey → lavender, matching the prototype. Dark mode
    /// keeps the same hues at very low lightness.
    static let backdrop = LinearGradient(
        colors: [dynamic(light: 0xe9f6ef, dark: 0x0d1411),
                 dynamic(light: 0xf3f4f7, dark: 0x0e0f11),
                 dynamic(light: 0xeeeaf8, dark: 0x110f17)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let gridline = dynamic(light: 0xe1e0d9, dark: 0x2c2c2a)
    static let baseline = dynamic(light: 0xc3c2b7, dark: 0x383835)
    static let inkSecondary = dynamic(light: 0x52514e, dark: 0xc3c2b7)
    static let inkMuted = Color(hex: 0x898781)

    // MARK: Categorical (fixed order, never cycled)

    static let series: [Color] = [
        dynamic(light: 0x2a78d6, dark: 0x3987e5),   // 1 blue
        dynamic(light: 0xeb6834, dark: 0xd95926),   // 2 orange
        dynamic(light: 0x1baf7a, dark: 0x199e70),   // 3 aqua
        dynamic(light: 0xeda100, dark: 0xc98500),   // 4 yellow
    ]

    /// Single-series trend colour (sequential blue, mode-stepped).
    static var trend: Color { series[0] }

    // MARK: Brand & per-metric identity
    //
    // Like the reference app, each resource keeps one colour everywhere it
    // appears (tile chart, device row sparkline, legend). Drawn from the same
    // validated categorical ramps so they stay distinct for colour-blind users;
    // the label beside each chart carries identity too.

    /// App accent: green in light, teal in dark (Ledgerly-inspired).
    static let brand = dynamic(light: 0x13985f, dark: 0x4fd1c5)

    enum Metric {
        case cpu, memory, gpu, temperature, network, disk, power, user, system

        var color: Color {
            switch self {
            case .cpu: return Theme.brand
            case .memory: return Theme.dynamic(light: 0x6250d6, dark: 0x9085e9)      // violet
            case .gpu: return Theme.dynamic(light: 0xeda100, dark: 0xc98500)         // yellow
            case .temperature: return Theme.dynamic(light: 0xe87ba4, dark: 0xd55181) // magenta
            case .network: return Theme.dynamic(light: 0x2a78d6, dark: 0x3987e5)     // blue
            case .disk: return Theme.dynamic(light: 0x1baf7a, dark: 0x199e70)        // aqua
            case .power: return Theme.dynamic(light: 0x5598e7, dark: 0x6da7ec)       // light blue
            case .user: return Theme.dynamic(light: 0x1baf7a, dark: 0x199e70)        // aqua
            case .system: return Theme.dynamic(light: 0xeb6834, dark: 0xd95926)      // orange
            }
        }
    }

    // MARK: Status (reserved; always shipped with icon + label)

    enum Status {
        case good, warning, serious, critical

        var color: Color {
            switch self {
            case .good: return Color(hex: 0x0ca30c)
            case .warning: return Color(hex: 0xfab219)
            case .serious: return Color(hex: 0xec835a)
            case .critical: return Color(hex: 0xd03b3b)
            }
        }

        var symbol: String {
            switch self {
            case .good: return "checkmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .serious: return "exclamationmark.circle.fill"
            case .critical: return "xmark.octagon.fill"
            }
        }

        var label: String {
            switch self {
            case .good: return "Normal"
            case .warning: return "High"
            case .serious: return "Very high"
            case .critical: return "Critical"
            }
        }

        /// Load fraction → state. Thresholds shared by every meter.
        static func forLoad(_ f: Double) -> Status {
            f >= 0.95 ? .critical : f >= 0.85 ? .serious : f >= 0.7 ? .warning : .good
        }

        static func forTemperature(_ c: Double) -> Status {
            c >= 100 ? .critical : c >= 90 ? .serious : c >= 80 ? .warning : .good
        }
    }

    // MARK: Sidebar symbol colours (macOS 27 brought coloured sidebar icons back)

    static func sidebarColor(_ page: Page) -> Color {
        switch page {
        case .summary: return .blue
        case .performance: return .green
        case .processes: return .orange
        case .apps: return .purple
        case .bluetooth: return .blue
        case .cleanup: return .pink
        case .agents: return .indigo
        case .diskSpace: return .teal
        }
    }

    fileprivate static func dynamic(light: UInt32, dark: UInt32,
                                    lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light).withAlphaComponent(isDark ? darkAlpha : lightAlpha)
        })
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}

// MARK: - Liquid Glass, with fallbacks

extension View {
    /// Floating-control glass (navigation layer only, never on data tiles).
    /// macOS 26+: Liquid Glass, follows the system transparency slider.
    /// Earlier: the standard material.
    @ViewBuilder
    func floatingGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
        }
        #else
        self.background(.regularMaterial, in: shape)
        #endif
    }

    /// Glass button style on macOS 26+, bordered elsewhere. For secondary actions.
    @ViewBuilder
    func glassButtonStyle() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { self.buttonStyle(.glass) } else { self.buttonStyle(.bordered) }
        #else
        self.buttonStyle(.bordered)
        #endif
    }

    /// Content tile: frosted surface, a soft sheen across the top, glass edge
    /// highlight, hairline ring and a soft lift.
    func tileSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
        return self
            .background {
                ZStack {
                    shape.fill(Theme.tile)
                    shape.fill(LinearGradient(colors: [Theme.tileSheen, .clear], startPoint: .top, endPoint: .center))
                }
                .allowsHitTesting(false)
            }
            .overlay(shape.strokeBorder(Theme.tileHighlight, lineWidth: 1).padding(0.5))
            .overlay(shape.strokeBorder(Theme.tileBorder, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }

    /// The floating sidebar panel: Liquid Glass on macOS 26+, material earlier.
    func panelSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
        return self
            .floatingGlass(in: shape)
            .overlay(shape.strokeBorder(Theme.tileHighlight, lineWidth: 1))
            .shadow(color: .black.opacity(0.06), radius: 10, y: 2)
    }
}

extension View {
    /// Hides the window-toolbar title where macOS allows it (15+); pages draw their own.
    @ViewBuilder
    func hideToolbarTitle() -> some View {
        if #available(macOS 15.0, *) { self.toolbar(removing: .title) } else { self }
    }

    /// Vigil keeps a fixed sidebar; hide the system collapse-toggle (14+).
    @ViewBuilder
    func hideSidebarToggle() -> some View {
        if #available(macOS 14.0, *) { self.toolbar(removing: .sidebarToggle) } else { self }
    }

    /// `selectionDisabled` exists from macOS 14; earlier the brand row is simply selectable-but-inert.
    @ViewBuilder
    func notSelectable() -> some View {
        if #available(macOS 14.0, *) { self.selectionDisabled(true) } else { self }
    }
}
