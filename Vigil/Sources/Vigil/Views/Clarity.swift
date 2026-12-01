import SwiftUI

// MARK: - Page guides

/// What each page is for and how to use it, in plain words. Shown under the page
/// title until the person dismisses it; the ⓘ next to the title brings it back.
struct PageGuideContent {
    let lead: String
    let steps: [(symbol: String, text: String)]
}

extension Page {
    var guide: PageGuideContent {
        switch self {
        case .summary:
            return .init(lead: "A quick health check of your Mac.", steps: [
                ("drop", "The orb shows how full your startup disk is."),
                ("exclamationmark.triangle", "Readings turn amber or red when something needs attention. Click a tile for details."),
                (Icon.clean, "Review cleanup shows what you can free, and which of it is safe."),
            ])
        case .performance:
            return .init(lead: "Live readings for every part of your Mac.", steps: [
                ("cursorarrow.click", "Pick a device on the left to see its charts."),
                ("clock", "Choose how much history the charts show at the top of the window."),
                ("hand.point.up.left", "Hover a chart to read the exact value at that moment."),
            ])
        case .processes:
            return .init(lead: "Everything running on your Mac right now.", steps: [
                ("cursorarrow.click", "Click a row for details. Hover it for Quit and Force Quit."),
                ("arrow.up.arrow.down", "Sort by CPU or Memory to find what's slowing your Mac down."),
                ("list.bullet.indent", "Process tree shows which process started which."),
            ])
        case .apps:
            return .init(lead: "The apps on this Mac, and what starts when you log in.", steps: [
                ("cursorarrow.click", "Double-click an app to see its processes, history and storage."),
                ("power", "Startup lists login items and background helpers. Turn off the ones you don't need."),
                ("contextualmenu.and.cursorarrow", "Right-click an app to open it, show it in Finder or uninstall it."),
            ])
        case .bluetooth:
            return .init(lead: "Devices paired with this Mac, and ones nearby.", steps: [
                ("cellularbars", "More bars means a stronger signal. Battery shows when the device reports it."),
                (Icon.more, "Use the … button to rename or forget a device."),
                (Icon.nearby, "Scan nearby finds devices that are in pairing mode."),
            ])
        case .cleanup:
            return .init(lead: "Space you can free, explained item by item.", steps: [
                ("checkmark.circle", "Safe items are ticked for you. Apps rebuild them when needed."),
                ("eye", "Check items come back, but cost time or a download. Yours items are your own files and never ticked."),
                (Icon.trash, "Everything goes to the Trash, unless you turn on Delete permanently."),
            ])
        case .agents:
            return .init(lead: "Chat history and git worktrees left behind by AI coding tools.", steps: [
                (Icon.chats, "Chats are saved conversations from Claude Code and Codex."),
                (Icon.worktree, "Worktrees are extra checkouts of a repository. Ones with uncommitted changes are never removed."),
                ("bolt", "In use items are still running, so they can't be cleaned yet."),
            ])
        case .diskSpace:
            return .init(lead: "See what fills a disk or folder.", steps: [
                ("square.grid.2x2", "A bigger box is a bigger file or folder. Colours show the kind of file."),
                ("cursorarrow.click", "Click to select, ⌘-click to select several, double-click a folder to open it."),
                (Icon.trash, "Move to Trash sends what you selected to the Trash, so you can put it back."),
            ])
        }
    }
}

/// Glass strip under the page title: one sentence, then three short how-tos.
struct PageGuide: View {
    let page: Page
    let onDismiss: () -> Void

    var body: some View {
        let g = page.guide
        let tint = Theme.sidebarColor(page)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "lightbulb").foregroundStyle(tint)
                Text(g.lead).font(.callout.weight(.semibold))
                Spacer()
                IconButton("xmark", help: "Hide these tips", action: onDismiss)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) { steps(g, tint) }
                VStack(alignment: .leading, spacing: 8) { steps(g, tint) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.12), tint.opacity(0.04)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .floatingGlass(in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(Theme.tileHighlight, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tips for \(page.title)")
    }

    @ViewBuilder
    private func steps(_ g: PageGuideContent, _ tint: Color) -> some View {
        ForEach(Array(g.steps.enumerated()), id: \.offset) { _, s in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: s.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 16)
                Text(s.text)
                    .font(.caption).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 260, alignment: .leading)
        }
    }
}

/// Coloured glass tile with the page's symbol, shown beside the page title.
struct PageGlyph: View {
    let page: Page
    var size: CGFloat = 34

    var body: some View {
        let c = Theme.sidebarColor(page)
        Image(systemName: page.icon)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(LinearGradient(colors: [c.opacity(0.95), c.opacity(0.7)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(.white.opacity(0.35), lineWidth: 1)
            )
            .shadow(color: c.opacity(0.35), radius: 6, y: 3)
            .accessibilityHidden(true)
    }
}

// MARK: - Explaining terms

/// A label with a dotted underline whose tooltip explains the term. Used for column
/// headers and readings that need a word of explanation (PID, Threads, dBm…).
struct Term: View {
    let title: String
    let explanation: String

    init(_ title: String, _ explanation: String) {
        self.title = title
        self.explanation = explanation
    }

    var body: some View {
        Text(title)
            .overlay(alignment: .bottom) {
                Line().stroke(style: StrokeStyle(lineWidth: 1, dash: [1.5, 2]))
                    .foregroundStyle(Theme.inkMuted.opacity(0.7))
                    .frame(height: 1).offset(y: 2)
            }
            .help(explanation)
            .accessibilityHint(explanation)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: 0, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.width, y: rect.midY))
            return p
        }
    }
}

/// Plain words for every column and reading Vigil shows, kept in one place.
enum Explain {
    static let pid = "Process ID: the number macOS gives each running process."
    static let user = "The account the process runs as. root and _-prefixed names are macOS itself."
    static let cpu = "Share of one CPU core. Over 100% means it's using more than one core."
    static let memory = "Memory the process is using right now."
    static let threads = "Tasks the process is running at the same time. A high number is normal for browsers."
    static let power = "Estimated power this process draws. Higher drains the battery faster."
    static let signal = "Signal strength. Close to 0 dBm is strong, below −80 dBm is weak."
    static let battery = "Battery level the device reports. Earbuds show left and right."
    static let thermal = "How hot your Mac is running. When it's hot, macOS slows the chip down to cool it."
}

/// Plain words for macOS thermal pressure.
enum ThermalWords {
    static var current: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "normal"
        case .fair: return "warm"
        case .serious: return "hot, slowing down"
        case .critical: return "very hot, slowing down a lot"
        @unknown default: return "—"
        }
    }
}
