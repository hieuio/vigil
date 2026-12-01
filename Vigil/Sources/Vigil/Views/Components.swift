import Charts
import SwiftUI

/// Content-layer tile: solid surface, hairline ring, title row.
/// Never glass (data must stay legible; see DESIGN.md §4.1).
struct Card<Content: View>: View {
    let title: String
    let icon: String
    var accessory: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                accessory
            }
            content
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tileSurface()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// Stat tile contract: label · value · optional status · optional trend.
struct StatTile: View {
    let title: String
    let icon: String
    let value: String
    var caption: String? = nil
    var status: Theme.Status? = nil
    var trend: [Double]? = nil
    var trendMax: Double? = nil

    var body: some View {
        Card(title: title, icon: icon, accessory: status.map { AnyView(StatusBadge(status: $0)) }) {
            Text(value)
                .font(.system(size: 28, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
                .rollingNumber(value)
            if let caption {
                Text(caption).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            if let trend { Sparkline(values: trend, maxValue: trendMax).frame(height: 36) }
        }
        .accessibilityValue("\(value)\(caption.map { ", \($0)" } ?? "")")
    }
}

/// Status never travels as colour alone: icon + label + colour.
struct StatusBadge: View {
    let status: Theme.Status
    var body: some View {
        Label(status.label, systemImage: status.symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(status == .good ? Theme.inkSecondary : status.color)
            .labelStyle(.titleAndIcon)
            .accessibilityLabel("Status: \(status.label)")
    }
}

/// Live trend chart (Swift Charts): 2 px line, ~10% wash, hairline grid,
/// hover crosshair + tooltip. Single series → no legend; the tile title names it.
struct Sparkline: View {
    let values: [Double]
    var maxValue: Double? = nil
    /// Seconds between samples, for "Xs ago" in the tooltip.
    var interval: Double = 2
    var format: (Double) -> String = { String(format: "%.0f%%", $0 * 100) }
    var showsAxis = false
    var color: Color = Theme.trend
    var fillOpacity: Double = 0.10
    @State private var hoverIndex: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var points: [(i: Int, v: Double)] { values.enumerated().map { ($0.offset, $0.element) } }

    var body: some View {
        Chart {
            ForEach(points, id: \.i) { p in
                AreaMark(x: .value("Sample", p.i), y: .value("Value", p.v))
                    .foregroundStyle(color.opacity(fillOpacity))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Sample", p.i), y: .value("Value", p.v))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            if let h = hoverIndex, values.indices.contains(h) {
                RuleMark(x: .value("Sample", h)).foregroundStyle(Theme.baseline).lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Sample", h), y: .value("Value", values[h]))
                    .symbolSize(64)
                    .foregroundStyle(color)
                    .annotation(position: .top, alignment: .center, spacing: 6) {
                        tooltip(h).fixedSize()
                    }
            } else if let last = values.indices.last {
                PointMark(x: .value("Sample", last), y: .value("Value", values[last]))
                    .symbolSize(40).foregroundStyle(color)
            }
        }
        .chartXScale(domain: 0...max(values.count - 1, 1))
        .chartYScale(domain: 0...max(maxValue ?? (values.max() ?? 1) * 1.1, 0.0001))
        .chartXAxis(.hidden)
        .chartYAxis {
            if showsAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Theme.gridline)
                    AxisValueLabel { if let d = v.as(Double.self) { Text(format(d)).font(.caption2).foregroundStyle(Theme.inkMuted) } }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            let x = loc.x - geo[proxy.plotAreaFrame].origin.x
                            if let i: Int = proxy.value(atX: x) { hoverIndex = min(max(i, 0), values.count - 1) }
                        case .ended:
                            hoverIndex = nil
                        }
                    }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: values.count)
        .accessibilityElement()
        .accessibilityLabel("Trend")
        .accessibilityValue(summary)
    }

    private func tooltip(_ i: Int) -> some View {
        let ago = Double(values.count - 1 - i) * interval
        return VStack(spacing: 1) {
            Text(format(values[i])).font(.caption.weight(.semibold).monospacedDigit())
            Text(ago < 1 ? "now" : "\(Format.duration(ago)) ago").font(.caption2).foregroundStyle(Theme.inkSecondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
    }

    private var summary: String {
        guard let last = values.last, let lo = values.min(), let hi = values.max() else { return "No data" }
        return "Now \(format(last)), range \(format(lo)) to \(format(hi))"
    }
}

/// Meter: fill carries severity; the track is a lighter step of the same hue.
struct UsageBar: View {
    let fraction: Double
    var height: CGFloat = 6

    var body: some View {
        let f = min(max(fraction, 0), 1)
        let status = Theme.Status.forLoad(f)
        let fill = status == .good ? Theme.trend : status.color
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(fill.opacity(0.18))
                Capsule().fill(fill).frame(width: max(geo.size.width * f, f > 0 ? height : 0))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Usage")
        .accessibilityValue("\(Int(f * 100)) percent, \(status.label)")
    }
}

/// Stacked breakdown bar with a legend (≥2 series → legend always present).
/// Fixed categorical slots in order; 2 pt surface gap between segments.
struct BreakdownBar: View {
    struct Part: Identifiable { let name: String; let value: Double; var id: String { name } }
    let parts: [Part]
    var format: (Double) -> String

    var body: some View {
        let total = max(parts.reduce(0) { $0 + $1.value }, 0.0001)
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.element.id) { i, p in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Theme.series[i % Theme.series.count])
                            .frame(width: max((geo.size.width - CGFloat(parts.count - 1) * 2) * p.value / total, 0))
                            .help("\(p.name): \(format(p.value))")
                    }
                }
            }
            .frame(height: 10)
            HStack(spacing: 14) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { i, p in
                    HStack(spacing: 5) {
                        Circle().fill(Theme.series[i % Theme.series.count]).frame(width: 8, height: 8)
                        Text(p.name).foregroundStyle(Theme.inkSecondary)
                        Text(format(p.value)).monospacedDigit()
                    }
                    .font(.caption)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Floating "live" pill for the toolbar: glass on macOS 26+, dims when the window is inactive.
struct LivePill: View {
    let text: String
    @Environment(\.controlActiveState) private var active

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(active == .inactive ? Theme.inkMuted : Theme.Status.good.color).frame(width: 7, height: 7)
            Text(text).font(.caption.monospacedDigit()).foregroundStyle(Theme.inkSecondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .floatingGlass(in: Capsule())
        .accessibilityLabel("Live: \(text)")
    }
}

/// Empty / first-run state that explains what will appear and why.
struct EmptyState: View {
    let icon: String
    let title: String
    let message: String
    var action: (String, () -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 36, weight: .light)).foregroundStyle(Theme.inkMuted)
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if let action { Button(action.0, action: action.1).actionStyle(.secondary).padding(.top, 4) }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Reference-app layout pieces

/// Large page title with a one-line subtitle, as at the top of every page.
/// With `page`, it adds the page's glass glyph, an ⓘ button, and the page's tips
/// under the title until the person hides them.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var page: Page? = nil
    @ViewBuilder var trailing: Trailing

    @AppStorage("hiddenPageGuides") private var hiddenGuides = ""

    /// Tips show on a page's first three visits, then step aside (ⓘ brings them back).
    @AppStorage("pageGuideViews") private var guideViews = ""
    @State private var visitsAtOpen: Int?

    private func views(of page: Page) -> Int {
        guideViews.split(separator: ",").first { $0.hasPrefix(page.rawValue + ":") }
            .flatMap { Int($0.split(separator: ":").last ?? "") } ?? 0
    }

    private func countView() {
        guard let page else { return }
        var parts = guideViews.split(separator: ",").map(String.init).filter { !$0.hasPrefix(page.rawValue + ":") }
        parts.append("\(page.rawValue):\(views(of: page) + 1)")
        guideViews = parts.joined(separator: ",")
    }

    private var guideHidden: Bool {
        guard let page else { return true }
        if hiddenGuides.split(separator: ",").contains(Substring(page.rawValue + "+")) { return false }   // reopened with ⓘ
        if hiddenGuides.split(separator: ",").contains(Substring(page.rawValue)) { return true }
        return (visitsAtOpen ?? views(of: page) + 1) > 3
    }

    private func setGuide(hidden: Bool) {
        guard let page else { return }
        var set = Set(hiddenGuides.split(separator: ",").map(String.init))
        // "page" = hidden by the person; "page+" = shown again with ⓘ (beats auto-hide).
        set.remove(page.rawValue); set.remove(page.rawValue + "+")
        set.insert(hidden ? page.rawValue : page.rawValue + "+")
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            hiddenGuides = set.sorted().joined(separator: ",")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                if let page { PageGlyph(page: page, size: 40) }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 26, weight: .bold))
                        if page != nil, guideHidden {
                            IconButton("info.circle", help: "How this page works") { setGuide(hidden: false) }
                                .transition(.opacity)
                        }
                    }
                    if let subtitle {
                        Text(subtitle).font(.callout).foregroundStyle(Theme.inkSecondary).monospacedDigit()
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 16)
                trailing
            }
            .glassAppear(0)
            if let page, !guideHidden {
                PageGuide(page: page) { setGuide(hidden: true) }
                    .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)),
                                            removal: .opacity.combined(with: .scale(scale: 0.97, anchor: .top))))
                    .glassAppear(1)
            }
        }
        // Counted once per visit; the strip stays for the whole visit it was shown on.
        .onAppear {
            guard let page else { return }
            visitsAtOpen = views(of: page) + 1   // decided once, so the strip never vanishes mid-visit
            if (visitsAtOpen ?? 0) <= 4 { countView() }
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, page: Page? = nil) {
        self.init(title: title, subtitle: subtitle, page: page) { EmptyView() }
    }
}

/// Compact KPI strip tile: label, value, optional delta, mini sparkline.
struct KPIStatCard: View {
    let title: String
    let value: String
    var delta: String? = nil
    /// Whether the delta is favorable (good), not merely the numeric sign.
    var deltaPositive: Bool? = nil
    let metric: Theme.Metric
    let values: [Double]
    var maxValue: Double? = 1
    var interval: Double = 2
    var format: (Double) -> String = { String(format: "%.0f%%", $0 * 100) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.inkMuted)
            Text(value)
                .font(.system(size: 22, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
                .rollingNumber(value)
            if let delta {
                Text(delta)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(deltaColor)
            }
            Sparkline(values: values, maxValue: maxValue, interval: interval, format: format, color: metric.color)
                .frame(height: 36)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileSurface()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(value + (delta.map { ", \($0)" } ?? ""))
    }

    private var deltaColor: Color {
        switch deltaPositive {
        case true: return Theme.Status.good.color
        case false: return Theme.Status.warning.color
        case nil: return Theme.inkMuted
        }
    }

    /// Latest vs mean of the window when there are enough samples; otherwise nil.
    /// Second value is whether the change is favorable (`higherIsBetter`).
    /// For load/temp metrics pass `higherIsBetter: false` so above-average is not “positive”.
    static func delta(from values: [Double], higherIsBetter: Bool = false,
                      format: (Double) -> String) -> (String, Bool)? {
        guard values.count >= 8, let latest = values.last else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        let diff = latest - mean
        let favorable = higherIsBetter ? diff >= 0 : diff <= 0
        return (format(diff), favorable)
    }
}

/// Summary card: title + context on top, one large value, a chart in the
/// metric's colour, and up to three labelled figures underneath.
struct MetricCard: View {
    let title: String
    var context: String? = nil
    var contextStatus: Theme.Status? = nil
    let value: String
    let metric: Theme.Metric
    let values: [Double]
    var maxValue: Double? = nil
    var interval: Double = 2
    var format: (Double) -> String = { String(format: "%.0f%%", $0 * 100) }
    var filled = false
    var footer: [(String, String)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if let s = contextStatus {
                    Text(context ?? s.label).font(.caption.weight(.semibold))
                        .foregroundStyle(s == .good ? Theme.brand : s.color)
                } else if let context {
                    Text(context).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
            }
            Text(value).font(.system(size: 30, weight: .semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.6)
                .rollingNumber(value)
            Sparkline(values: values, maxValue: maxValue, interval: interval, format: format,
                      color: metric.color, fillOpacity: filled ? 0.35 : 0.10)
                .frame(height: 64)
            if !footer.isEmpty {
                HStack(spacing: 18) {
                    ForEach(footer, id: \.0) { label, v in
                        HStack(spacing: 4) {
                            Text(label).foregroundStyle(Theme.inkSecondary)
                            Text(v).fontWeight(.semibold).monospacedDigit()
                        }
                        .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .font(.caption)
            }
        }
        .padding(Theme.tilePadding)
        .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
        .tileSurface()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// Text tabs with an underline on the selected one (Installed | Startup, Network | CPU | …).
struct UnderlineTabs<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 20) {
            ForEach(items, id: \.0) { item, title in
                let on = item == selection
                Button { selection = item } label: {
                    VStack(spacing: 5) {
                        Text(title).font(.callout.weight(on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.primary : Theme.inkSecondary)
                        ZStack {
                            Rectangle().fill(.clear).frame(height: 2)
                            if on { Rectangle().fill(Color.primary).frame(height: 2).matchedGeometryEffect(id: "u", in: ns) }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.easeOut(duration: 0.15), value: selection)
    }
}

/// Pill filters (All | Apps | Background); the selected chip is filled.
/// Optional trailing counts and status dots (Kiri-style).
struct ChipPicker<T: Hashable>: View {
    let items: [(T, String)]
    var counts: [T: Int] = [:]
    var dots: [T: Color] = [:]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.0) { item, title in
                let on = item == selection
                Button { selection = item } label: {
                    HStack(spacing: 6) {
                        if let dot = dots[item] {
                            Circle().fill(dot).frame(width: 7, height: 7)
                        }
                        Text(title).font(.callout.weight(on ? .semibold : .regular)).lineLimit(1).fixedSize()
                        if let n = counts[item] {
                            Text("\(n)").font(.caption.monospacedDigit())
                                .foregroundStyle(on ? Color.black.opacity(0.55) : Theme.inkMuted)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .foregroundStyle(on ? Color.black : Theme.inkSecondary)
                    .background(Capsule().fill(on ? Color.white : .clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        // Never let a parent squeeze the labels away (it used to leave only the dots).
        .fixedSize()
    }
}

/// Always-on strip under the main window: live CPU, memory, pressure, process count.
struct WindowStatusBar: View {
    @EnvironmentObject private var monitor: SystemMonitor
    @ObservedObject private var helper = HelperClient.shared

    var body: some View {
        HStack(spacing: 10) {
            status("CPU", Format.percent(monitor.totalCPU), Theme.Status.forLoad(monitor.totalCPU).color)
            Divider().frame(height: 10)
            status("Memory",
                   "\(Format.bytes(monitor.memory.used)) / \(Format.bytes(monitor.memory.total))",
                   Theme.Status.forLoad(monitor.memory.fraction).color)
            Text(monitor.memory.pressure.rawValue)
                .font(.caption2.weight(.medium))
                .foregroundStyle(pressureColor)
            Divider().frame(height: 10)
            Text("\(monitor.processes.count) processes")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)
            if !helper.isEnabled {
                Text("Helper off").font(.caption2).foregroundStyle(Theme.inkMuted)
            }
            Spacer(minLength: 8)
            Text(Self.shortVersion)
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted)
        }
        .padding(.horizontal, 14)
        .frame(height: 26)
        // Sits on the window backdrop; no opaque strip or divider in the glass shell.
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status")
        .accessibilityValue("CPU \(Format.percent(monitor.totalCPU)), memory \(Format.percent(monitor.memory.fraction)), \(monitor.processes.count) processes")
    }

    private func status(_ label: String, _ value: String, _ dot: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(dot).frame(width: 5, height: 5)
            Text(label).foregroundStyle(Theme.inkSecondary)
            Text(value).fontWeight(.medium).monospacedDigit()
        }
        .font(.caption2)
    }

    private var pressureColor: Color {
        switch monitor.memory.pressure {
        case .normal: return Theme.Status.good.color
        case .warning: return Theme.Status.warning.color
        case .critical: return Theme.Status.critical.color
        }
    }

    private static let shortVersion: String = {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "Vigil \(v)"
    }()
}

/// Toolbar search button that opens quick search, styled as a field with a ⌘K hint.
struct QuickSearchField: View {
    var body: some View {
        Button { Navigator.shared.showQuickSearch = true } label: {
            HStack(spacing: 6) {
                Image(systemName: Icon.search)
                Text("Search processes, disks, sensors").lineLimit(1)
                Spacer(minLength: 12)
                Text("⌘K").font(.caption.weight(.medium))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.tileBorder))
            }
            .foregroundStyle(Theme.inkSecondary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .frame(width: 290)
            .floatingGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
        .help("Quick search (⌘K)")
    }
}

/// Inline filter field ("Filter by name, user or PID").
struct FilterField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: Icon.filter).foregroundStyle(Theme.inkMuted)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: Icon.clear) }
                    .buttonStyle(.plain).foregroundStyle(Theme.inkMuted)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .frame(width: 240)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
    }
}

/// macOS 26 system `.alert` paints `role: .destructive` as red label on red fill.
/// Use this confirm instead so the action stays readable (light label on critical tint).
struct DestructiveConfirm: View {
    let title: String
    let message: String
    var confirmTitle: String = "Move to Trash"
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)

            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 8) {
                    Button(confirmTitle, action: onConfirm)
                        .actionStyle(.destructive)
                        .frame(maxWidth: .infinity)
                    Button(L("Cancel"), action: onCancel)
                        .actionStyle(.secondary)
                        .keyboardShortcut(.cancelAction)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(20)
            .frame(width: 340)
            .tileSurface()
            .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        }
        // Escape cancels every alert (SPEC).
        .onExitCommand(perform: onCancel)
    }
}

extension View {
    /// Bool-presented destructive confirm with readable contrast.
    func destructiveConfirm(
        _ title: String,
        isPresented: Binding<Bool>,
        confirmTitle: String = "Move to Trash",
        message: String,
        action: @escaping () -> Void
    ) -> some View {
        overlay {
            if isPresented.wrappedValue {
                DestructiveConfirm(
                    title: title,
                    message: message,
                    confirmTitle: confirmTitle,
                    onConfirm: { action(); isPresented.wrappedValue = false },
                    onCancel: { isPresented.wrappedValue = false }
                )
            }
        }
    }

    /// Item-presented destructive confirm; action receives the item before dismiss.
    func destructiveConfirm<Item>(
        _ title: @escaping (Item) -> String,
        item: Binding<Item?>,
        confirmTitle: String = "Move to Trash",
        message: String,
        action: @escaping (Item) -> Void
    ) -> some View {
        overlay {
            if let value = item.wrappedValue {
                DestructiveConfirm(
                    title: title(value),
                    message: message,
                    confirmTitle: confirmTitle,
                    onConfirm: { action(value); item.wrappedValue = nil },
                    onCancel: { item.wrappedValue = nil }
                )
            }
        }
    }
}
