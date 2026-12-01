import SwiftUI

/// What each Cleanup category is, whether it comes back, and how risky it is.
/// Shown in the detail pane and used to decide what's preselected: only `.safe`.
extension CleanupItem {
    enum Level: CaseIterable {
        case safe, check, yours

        var label: String {
            switch self {
            case .safe: return "Safe"
            case .check: return "Check first"
            case .yours: return "Your files"
            }
        }

        /// Legend line in the "Selected to clean" summary.
        var meaning: String {
            switch self {
            case .safe: return "Rebuilds itself or is no longer used"
            case .check: return "Comes back, but costs time or a download"
            case .yours: return "Your own files. Never selected for you"
            }
        }

        var color: Color {
            switch self {
            case .safe: return Theme.brand
            case .check: return Color(hex: 0xd9771f)
            case .yours: return Color(hex: 0x5b6ee1)
            }
        }
    }
}

extension CleanupItem.Category {
    var level: CleanupItem.Level {
        switch self {
        case .appCaches, .browserCaches, .leftovers, .logsAndTemp, .simulators, .homebrew: return .safe
        case .packageCaches, .buildFolders, .installers: return .check
        case .virtualMachines, .largeMedia, .oldDownloads, .trash: return .yours
        }
    }

    var whatItIs: String {
        switch self {
        case .appCaches: return "Files an app keeps so it loads faster."
        case .browserCaches: return "Pages and images your browser saved to load sites faster. History, cookies and sessions are not touched."
        case .packageCaches: return "Packages a developer tool downloaded and keeps so the next install is faster."
        case .buildFolders: return "Build output or installed dependencies for one project, next to its project file."
        case .leftovers: return "Settings and data left behind by an app that's no longer installed."
        case .logsAndTemp: return "Logs older than a month and temporary files older than three days."
        case .simulators: return "iOS simulators whose runtime is gone, so they can't start."
        case .homebrew: return "Older versions Homebrew kept after an upgrade. The current version stays."
        case .virtualMachines: return "A virtual machine's disk, with everything installed inside it."
        case .largeMedia: return "A file larger than 1 GB in Movies, Downloads or Desktop."
        case .oldDownloads: return "Something you downloaded more than 90 days ago."
        case .installers: return "A disk image or installer package in Downloads."
        case .trash: return "Everything currently in the Trash."
        }
    }

    var comesBack: String {
        switch self {
        case .appCaches: return "Yes, it rebuilds itself as you use the app."
        case .browserCaches: return "Yes, as you browse. The first visit to a site may be a little slower."
        case .packageCaches: return "Yes, but the next install downloads it again."
        case .buildFolders: return "Yes, when you build or install that project again. That can take a while."
        case .leftovers: return "No, and nothing needs it: the app is gone."
        case .logsAndTemp: return "New ones are written as apps run. These old ones aren't needed."
        case .simulators: return "No. Xcode can create a new simulator when you need one."
        case .homebrew: return "No. brew install can fetch an old version again if you ever need it."
        case .virtualMachines: return "No. Everything inside the machine is lost."
        case .largeMedia, .oldDownloads: return "No. It's your file."
        case .installers: return "Only if you download it again."
        case .trash: return "No. Emptying the Trash is permanent."
        }
    }

    /// True when "it comes back" is reassuring (shown with a check mark).
    var comesBackIsGood: Bool {
        switch self {
        case .appCaches, .browserCaches, .logsAndTemp, .packageCaches, .buildFolders: return true
        default: return false
        }
    }

    var symbol: String {
        switch self {
        case .appCaches: return "square.stack.3d.up"
        case .browserCaches: return "globe"
        case .packageCaches: return "shippingbox"
        case .buildFolders: return "hammer"
        case .leftovers: return "puzzlepiece"
        case .logsAndTemp: return "doc.text"
        case .simulators: return "iphone"
        case .homebrew: return "mug"
        case .virtualMachines: return "desktopcomputer"
        case .largeMedia: return "film"
        case .oldDownloads: return "arrow.down.circle"
        case .installers: return "opticaldiscdrive"
        case .trash: return Icon.trash
        }
    }

    /// Segment colour in the summary bar. Fixed per category, never cycled.
    var color: Color {
        switch self {
        case .appCaches: return Theme.series[3]
        case .browserCaches: return Theme.series[0]
        case .packageCaches: return Theme.series[1]
        case .buildFolders: return Theme.series[2]
        case .leftovers: return Theme.Metric.memory.color
        case .logsAndTemp: return Theme.Metric.temperature.color
        case .simulators: return Theme.Metric.power.color
        case .homebrew: return .teal
        case .virtualMachines, .largeMedia, .oldDownloads, .installers, .trash: return Color.gray
        }
    }
}

/// Safe / Check first / Your files pill.
struct CleanupLevelBadge: View {
    let level: CleanupItem.Level
    var body: some View {
        Text(level.label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(level.color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(level.color.opacity(0.13), in: Capsule())
            .fixedSize()
            .help(level.meaning)
    }
}
