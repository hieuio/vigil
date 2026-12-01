import AppKit
import SwiftUI
import VigilShared

/// Real icons for processes, cached by path.
///
/// Order of preference:
/// 1. The running app's own icon.
/// 2. The app the executable lives inside (helpers, XPC services, login items in `Foo.app/…`).
/// 3. The nearest ancestor process that is an app — so `node` started by VS Code, or
///    `qemu` started by Docker, shows that app's icon with a small badge.
/// 4. A symbol for well-known macOS daemons and developer tools (python, git, docker…).
/// 5. The generic Unix executable icon.
enum ProcessIcons {
    struct Resolved {
        let image: NSImage?
        /// SF Symbol used when there's no image (case 4).
        let symbol: String?
        let tint: Color
        /// True when the icon is borrowed from a parent app, so the UI can badge it.
        let inherited: Bool
    }

    private static var cache: [String: Resolved] = [:]
    private static let lock = NSLock()

    static func resolve(_ row: ProcessRow, in all: [pid_t: ProcessRow]) -> Resolved {
        let key = "\(row.pid)|\(row.path)"
        lock.lock(); if let hit = cache[key] { lock.unlock(); return hit }; lock.unlock()
        let r = compute(row, in: all)
        // Do not cache before the process list is known, or helpers would lose their parent icon.
        guard !all.isEmpty else { return r }
        lock.lock(); cache[key] = r; if cache.count > 4000 { cache.removeAll(keepingCapacity: true) }; lock.unlock()
        return r
    }

    private static func compute(_ row: ProcessRow, in all: [pid_t: ProcessRow]) -> Resolved {
        if let app = NSRunningApplication(processIdentifier: row.pid), let icon = app.icon {
            return Resolved(image: icon, symbol: nil, tint: .clear, inherited: false)
        }
        if let bundle = outermostApp(row.path) {
            return Resolved(image: NSWorkspace.shared.icon(forFile: bundle), symbol: nil, tint: .clear, inherited: false)
        }
        if let known = known(row.name) {
            return Resolved(image: nil, symbol: known.0, tint: known.1, inherited: false)
        }
        // Walk up the parent chain (bounded) looking for an app; stop at launchd.
        var p = all[row.ppid], hops = 0
        while let parent = p, parent.pid > 1, hops < 8 {
            if let bundle = outermostApp(parent.path) {
                return Resolved(image: NSWorkspace.shared.icon(forFile: bundle), symbol: nil, tint: .clear, inherited: true)
            }
            p = all[parent.ppid]; hops += 1
        }
        return Resolved(image: NSWorkspace.shared.icon(for: .unixExecutable), symbol: nil, tint: .clear, inherited: false)
    }

    /// `/Applications/Docker.app/Contents/…/Foo.app/Contents/MacOS/foo` → `/Applications/Docker.app`.
    static func outermostApp(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return path.hasSuffix(".app") ? path : nil }
        return String(path[..<r.lowerBound]) + ".app"
    }

    private static func known(_ name: String) -> (String, Color)? {
        let n = name.lowercased()
        let table: [(prefixes: [String], symbol: String, color: Color)] = [
            (["kernel_task"], "cpu", .gray),
            (["windowserver"], "macwindow.on.rectangle", .blue),
            (["launchd"], "power", .gray),
            (["mds", "mdworker", "spotlight"], "magnifyingglass", .gray),
            (["backupd", "timemachine"], "clock.arrow.circlepath", .green),
            (["coreaudiod", "audio"], "speaker.wave.2", .pink),
            (["bluetoothd"], "dot.radiowaves.left.and.right", .blue),
            (["python"], "chevron.left.forwardslash.chevron.right", Color(hex: 0x3776ab)),
            (["node", "bun", "deno"], "chevron.left.forwardslash.chevron.right", Color(hex: 0x3c873a)),
            (["ruby", "perl", "php", "java"], "chevron.left.forwardslash.chevron.right", .red),
            (["git"], "arrow.triangle.branch", Color(hex: 0xf05133)),
            (["docker", "com.docker", "containerd"], "shippingbox", Color(hex: 0x1d63ed)),
            (["qemu", "virtual machine", "vz", "com.apple.virtualization"], "cube", .indigo),
            (["claude"], "asterisk", Color(hex: 0xd97757)),
            (["codex"], "chevron.left.forwardslash.chevron.right", Color(hex: 0x10a37f)),
            (["zsh", "bash", "fish", "sh", "login", "tmux", "ssh"], "terminal", .gray),
            (["swift", "clang", "ld", "xcodebuild", "sourcekit"], "hammer", .orange),
            (["softwareupdate", "nsurlsessiond", "cloudd", "bird"], "icloud", .cyan),
        ]
        for t in table where t.prefixes.contains(where: { n.hasPrefix($0) }) { return (t.symbol, t.color) }
        return nil
    }
}

/// Draws a resolved process icon at `size`, with a small arrow badge when the icon is
/// borrowed from the parent app.
struct ProcessIconView: View {
    let icon: ProcessIcons.Resolved
    var size: CGFloat = 20

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let img = icon.image {
                Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
            } else if let s = icon.symbol {
                Image(systemName: s)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(LinearGradient(colors: [icon.tint, icon.tint.opacity(0.75)], startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            }
            if icon.inherited && size >= 18 {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: max(7, size * 0.26), weight: .bold))
                    .foregroundStyle(.white)
                    .padding(max(1.5, size * 0.06))
                    .background(Circle().fill(Theme.inkSecondary))
                    .offset(x: size * 0.08, y: size * 0.08)
                    .help("Started by this app")
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension ProcessIcons {
    /// Latest process list by PID, refreshed by the Processes page and Summary, so
    /// callers that only have one row can still find its parent app.
    static var index: [pid_t: ProcessRow] = [:]

    static func resolve(_ row: ProcessRow) -> Resolved { resolve(row, in: index) }
}
