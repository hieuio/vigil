import AppKit
import SwiftUI

/// Apps as a shelf: three suggestions on top (apps you haven't opened in months, the
/// biggest app, what starts at login), quick filters, then a grid of app cards.
/// Double-click or press Details to open the app's drawer; Uninstall asks first.
struct AppShelf: View {
    let apps: [InstalledApp]
    let startupOn: Int
    let onDetails: (InstalledApp) -> Void
    let onUninstall: (InstalledApp) -> Void
    let onShowStartup: () -> Void

    enum Filter: String, CaseIterable { case all = "All", big = "Over 2 GB", unused = "Not opened lately", store = "App Store" }
    @State private var filter: Filter = .all
    @State private var selected: InstalledApp.ID?

    /// Not opened for 90 days or more. Apps with no date are left out: macOS sometimes
    /// doesn't record one, and calling those "unused" would be a guess.
    static func isUnused(_ a: InstalledApp) -> Bool {
        guard let d = a.lastOpened else { return false }
        return Date().timeIntervalSince(d) > 90 * 86_400
    }

    private var unused: [InstalledApp] { apps.filter { Self.isUnused($0) && $0.source != "System" } }

    private var shown: [InstalledApp] {
        apps.filter {
            switch filter {
            case .all: return true
            case .big: return $0.size > 2_000_000_000
            case .unused: return Self.isUnused($0)
            case .store: return $0.source == "App Store"
            }
        }
        .sorted { $0.size > $1.size }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            insights
            ChipPicker(items: Filter.allCases.map { ($0, $0.rawValue) },
                       counts: [.unused: apps.filter(Self.isUnused).count], selection: $filter)
                .fixedSize()
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 12)], spacing: 12) {
                    ForEach(shown) { card($0) }
                }
                .padding(2)
                if shown.isEmpty {
                    EmptyState(icon: "app.dashed", title: "No apps match", message: "Try another filter.").frame(height: 200)
                }
            }
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: filter)
        }
    }

    // MARK: Suggestions

    private var insights: some View {
        let biggest = apps.max { $0.size < $1.size }
        return HStack(spacing: 12) {
            if !unused.isEmpty {
                insight(icon: "clock.badge.questionmark", color: Theme.Status.warning.color,
                        title: "\(unused.count) app\(unused.count == 1 ? "" : "s") not opened in 3+ months",
                        detail: "\(unused.prefix(3).map(\.name).joined(separator: ", ")) · \(Format.bytes(unused.reduce(0) { $0 + $1.size }))") {
                    filter = .unused
                }
            }
            if let biggest {
                insight(icon: "arrow.up.circle", color: .purple, title: "Biggest: \(biggest.name)",
                        detail: Format.bytes(biggest.size)) { selected = biggest.id; onDetails(biggest) }
            }
            insight(icon: "power", color: .blue, title: "\(startupOn) start at login",
                    detail: "Turn off what you don't need", action: onShowStartup)
        }
    }

    private func insight(icon: String, color: Color, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(color, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(.semibold).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassHover()
    }

    // MARK: Cards

    private func card(_ a: InstalledApp) -> some View {
        let maxSize = Double(apps.map(\.size).max() ?? 1)
        let isUnused = Self.isUnused(a)
        let on = selected == a.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: a.url.path)).resizable().frame(width: 46, height: 46)
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                Spacer()
                if a.source != "System" {
                    IconMenu(help: "More actions for \(a.name)") {
                        Button("Show Details") { onDetails(a) }
                        Button("Open") { NSWorkspace.shared.open(a.url) }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([a.url]) }
                        Divider()
                        Button(L("Uninstall…")) { onUninstall(a) }
                    }
                }
            }
            Text(a.name).font(.callout.weight(.semibold)).lineLimit(1)
            UsageBar(fraction: Double(a.size) / maxSize, height: 5)
            HStack {
                Text(Format.bytes(a.size)).font(.caption.monospacedDigit())
                Spacer()
                Text(a.version).font(.caption).foregroundStyle(Theme.inkMuted).lineLimit(1)
            }
            Text(lastOpenedText(a))
                .font(.caption2.weight(.bold))
                .foregroundStyle(isUnused ? Color(hex: 0xa66d00) : Theme.brand)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background((isUnused ? Theme.Status.warning.color : Theme.brand).opacity(0.14), in: Capsule())
        }
        .padding(12)
        .tileSurface()
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.brand, lineWidth: on ? 2 : 0))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onDetails(a) }
        .onTapGesture { selected = a.id }
        .glassHover()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(a.name)
        .accessibilityValue("\(Format.bytes(a.size)), \(lastOpenedText(a))")
        .accessibilityAction(named: "Show Details") { onDetails(a) }
    }

    private func lastOpenedText(_ a: InstalledApp) -> String {
        guard let d = a.lastOpened else { return "No open date" }
        let rel = RelativeDateTimeFormatter().localizedString(for: d, relativeTo: Date())
        return Self.isUnused(a) ? "Unused · \(rel)" : "Opened \(rel)"
    }
}
