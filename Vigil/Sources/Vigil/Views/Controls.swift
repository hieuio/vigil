import SwiftUI

// MARK: - Icons

/// Every SF Symbol Vigil uses for an action or idea. The same idea always gets the same
/// symbol, so people learn it once.
///
/// Rules:
/// - Outline symbols for actions and navigation; `.fill` only for status (see `Theme.Status`).
/// - `sparkles` means AI and nothing else. Cleanup uses the wand.
/// - Text and icon go together on every page action (`Label`). Rows use icon-only
///   `IconButton`s, which always carry a tooltip and an accessibility label.
enum Icon {
    // Actions
    static let scan = "viewfinder"
    static let refresh = "arrow.clockwise"
    static let stop = "stop.circle"
    static let clean = "wand.and.stars"
    static let trash = "trash"
    static let reveal = "folder"
    static let open = "arrow.up.forward.app"
    static let export = "square.and.arrow.up"
    static let copy = "doc.on.doc"
    static let more = "ellipsis.circle"
    static let quit = "xmark.circle"
    static let forceQuit = "xmark.octagon"
    static let sample = "waveform.path"
    static let systemSettings = "gear"
    static let add = "plus"
    static let remove = "minus.circle"
    static let run = "play.circle"
    static let neverOffer = "hand.raised"
    static let power = "power"

    // Ideas
    static let ai = "sparkles"
    static let settings = "gearshape"
    static let locked = "lock"
    static let search = "magnifyingglass"
    static let filter = "line.3.horizontal.decrease"
    static let clear = "xmark.circle.fill"
    static let disclosure = "chevron.right"
    static let nearby = "dot.radiowaves.left.and.right"
    static let history = "clock.arrow.circlepath"
    static let chats = "bubble.left.and.bubble.right"
    static let worktree = "arrow.triangle.branch"
    static let diskMap = "square.grid.3x3.square"
}

// MARK: - Buttons

/// Button hierarchy. One `primary` per screen at most; it's the thing the page is for.
///
/// - `primary`: brand-filled (glass prominent on macOS 26). Clean, Move to Trash, Ask AI.
/// - `secondary`: glass. Scan, Refresh, Export, Show in Finder.
/// - `destructive`: red-filled. Only for things that can't be undone (Force Quit,
///   permanent delete). Moving to the Trash is not destructive.
/// - `link`: brand text, no chrome. "Show all processes ›", breadcrumbs.
enum ActionKind { case primary, secondary, destructive, link }

/// Size by placement: `.large` for a page's single hero or floating bar action,
/// `.regular` for page headers and toolbars, `.small` inside detail panes, rows and popovers.
extension View {
    @ViewBuilder
    func actionStyle(_ kind: ActionKind) -> some View {
        switch kind {
        case .primary: prominentButton(tint: Theme.brand)
        case .destructive: prominentButton(tint: Theme.Status.critical.color)
        case .secondary: glassButtonStyle()
        case .link: buttonStyle(LinkActionStyle())
        }
    }

    @ViewBuilder
    fileprivate func prominentButton(tint: Color) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glassProminent).tint(tint)
        } else {
            self.buttonStyle(.borderedProminent).tint(tint)
        }
        #else
        self.buttonStyle(.borderedProminent).tint(tint)
        #endif
    }
}

/// Brand-coloured text that dims while pressed and underlines on hover.
struct LinkActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LinkLabel(configuration: configuration)
    }

    private struct LinkLabel: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .foregroundStyle(enabled ? Theme.brand : Theme.inkMuted)
                .underline(hovering && enabled)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Icon-only button for rows and compact toolbars: 24 pt round hit target, hover wash,
/// tooltip and VoiceOver label from `help`.
struct IconButton: View {
    let symbol: String
    let help: String
    var tint: Color = Theme.inkSecondary
    var role: ButtonRole? = nil
    let action: () -> Void

    init(_ symbol: String, help: String, tint: Color = Theme.inkSecondary,
         role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.tint = tint
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            IconButtonFace(symbol: symbol, tint: tint)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Icon-only menu (the "…" on rows), styled like `IconButton`.
struct IconMenu<Content: View>: View {
    var symbol: String = Icon.more
    let help: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu(content: content) {
            IconButtonFace(symbol: symbol, tint: Theme.inkSecondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct IconButtonFace: View {
    let symbol: String
    let tint: Color
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(enabled ? tint : Theme.inkMuted)
            .frame(width: 24, height: 24)
            .background(Circle().fill(Color.primary.opacity(hovering && enabled ? 0.09 : 0)))
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

// MARK: - Shared actions

/// "Scan" / "Scan Again", the same on every page that scans.
struct ScanButton: View {
    var again = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(again ? "Scan Again" : L("Scan"), systemImage: again ? Icon.refresh : Icon.scan)
        }
        .actionStyle(.secondary)
        .disabled(disabled)
    }
}

/// "Stop" for any running scan.
struct StopButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label("Stop", systemImage: Icon.stop) }
            .actionStyle(.secondary)
    }
}

/// "Show in Finder", the same wording and symbol everywhere.
struct RevealButton: View {
    let urls: [URL]
    var iconOnly = false

    var body: some View {
        if iconOnly {
            IconButton(Icon.reveal, help: "Show in Finder", action: reveal)
                .disabled(urls.isEmpty)
        } else {
            Button(action: reveal) { Label("Show in Finder", systemImage: Icon.reveal) }
                .disabled(urls.isEmpty)
        }
    }

    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting(urls) }
}
