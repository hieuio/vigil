import AppKit
import Foundation

/// One row on the Agents page: a project's chat history, or one git worktree.
struct AgentItem: Identifiable, Hashable {
    enum Kind: String, Hashable { case chats, worktree }

    enum Tool: String, Hashable {
        case claude = "Claude Code", codex = "Codex", vigil = "Vigil Ask AI", git = "Git"
    }

    /// Same vocabulary as Cleanup: only `.safe` is ever selected for the user.
    enum Level: Hashable { case safe, check, yours, inUse }

    enum Removal: Hashable {
        /// Claude Code transcripts: move the project's folder under ~/.claude/projects to the Trash.
        case trash(URL)
        /// Codex sessions: `codex delete --force <id>` per session, so Codex's index stays consistent.
        case codexDelete(ids: [String], files: [URL])
        /// `git worktree remove <path>` (never --force), then `git worktree prune`. The branch is kept.
        case gitWorktree(repo: URL, path: URL)
        /// The folder is already gone; only git's record remains.
        case gitPrune(repo: URL)
    }

    let id: String
    let kind: Kind
    let tool: Tool
    let title: String
    let detail: String
    let size: Int64
    /// Bytes in files modified during the last 24 hours (chats only).
    let recentBytes: Int64
    let lastUsed: Date?
    let level: Level
    let what: String
    let comesBack: String
    let howRemoved: String
    /// Non-nil means the row can't be selected, with the reason shown to the user.
    let lockReason: String?
    let removal: Removal?

    var isSelectable: Bool { lockReason == nil && removal != nil }
}

/// Finds agent chat history and git worktrees. Read-only: nothing is changed here.
enum AgentScanner {
    private static let fm = FileManager.default
    private static let home = fm.homeDirectoryForCurrentUser
    /// A file written this recently belongs to a session that is probably still running.
    static let inUseWindow: TimeInterval = 120
    static let git = "/usr/bin/git"

    static var codexHome: URL {
        ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".codex")
    }

    static func scan(progress: @escaping (String) -> Void) -> [AgentItem] {
        progress("Claude Code chats")
        var items = claudeChats()
        progress("Codex chats")
        items += codexChats()
        progress("Worktrees")
        items += worktrees()
        return items
    }

    // MARK: - Claude Code

    /// ~/.claude/projects/<encoded project path>/<session>.jsonl (plus sub-agent logs).
    private static func claudeChats() -> [AgentItem] {
        let root = home.appendingPathComponent(".claude/projects")
        let scratch = AIAssistant.scratch
        var out: [AgentItem] = []
        for dir in children(root) where isDirectory(dir) {
            let fs = files(under: dir)
            let size = fs.reduce(Int64(0)) { $0 + $1.size }
            guard size > 0 else { continue }
            let chats = fs.filter { $0.url.pathExtension == "jsonl" && $0.url.deletingLastPathComponent().path == dir.path }
            let newest = fs.map(\.modified).max()
            let cwd = chats.sorted { $0.modified > $1.modified }.prefix(3).compactMap { claudeCWD($0.url) }.first
            let isVigil = cwd.map { samePath($0, scratch) } ?? false
            let inUse = newest.map { Date().timeIntervalSince($0) < inUseWindow } ?? false
            let project = cwd.map(abbreviate) ?? dir.lastPathComponent

            out.append(AgentItem(
                id: "claude:" + dir.path, kind: .chats, tool: isVigil ? .vigil : .claude,
                title: isVigil ? "Ask AI scratch folder" : project,
                detail: "\(chats.count) chat\(chats.count == 1 ? "" : "s")" + (cwd == nil ? " · project folder unknown" : ""),
                size: size, recentBytes: recent(fs), lastUsed: newest,
                level: inUse ? .inUse : isVigil ? .safe : .check,
                what: isVigil
                    ? "Transcripts that Vigil's Ask AI left before it stopped saving them. Nothing reads them."
                    : "Claude Code chat transcripts and sub-agent logs for this project. Claude Code also deletes chats older than its cleanup period (30 days by default) on its own.",
                comesBack: "No. claude --resume will no longer list these chats. Until you empty the Trash, you can put them back.",
                howRemoved: "Moves \(abbreviate(dir.path)) to the Trash. Project settings in ~/.claude.json are kept.",
                lockReason: inUse ? "Claude Code wrote to this in the last two minutes. End the session, then scan again." : nil,
                removal: .trash(dir)))
        }
        return out
    }

    /// Transcript lines carry the working directory the session ran in.
    private static func claudeCWD(_ url: URL) -> String? {
        let text = head(url)
        for obj in jsonLines(text, max: 40) {
            if let cwd = obj["cwd"] as? String, !cwd.isEmpty { return cwd }
        }
        return jsonString("cwd", in: text)   // a line longer than what was read doesn't parse
    }

    /// First `"key":"value"` in raw JSON text, for lines too long to read whole.
    private static func jsonString(_ key: String, in text: String) -> String? {
        let pattern = "\"\(key)\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\""
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        // Decode escapes (\/ \" \uXXXX) by parsing the captured value as a JSON string.
        let raw = "\"" + text[r] + "\""
        return (try? JSONSerialization.jsonObject(with: Data(raw.utf8), options: .fragmentsAllowed)) as? String
    }

    // MARK: - Codex

    /// $CODEX_HOME/sessions/YYYY/MM/DD/rollout-*.jsonl and $CODEX_HOME/archived_sessions.
    private static func codexChats() -> [AgentItem] {
        var out: [AgentItem] = []
        for (sub, archived) in [("sessions", false), ("archived_sessions", true)] {
            let dir = codexHome.appendingPathComponent(sub)
            var groups: [String: [(file: FileInfo, meta: CodexMeta)]] = [:]
            for f in files(under: dir, ext: "jsonl") {
                let meta = codexMeta(f.url)
                groups[meta.cwd ?? "", default: []].append((f, meta))
            }
            for (cwd, list) in groups {
                let size = list.reduce(Int64(0)) { $0 + $1.file.size }
                guard size > 0 else { continue }
                let newest = list.map { $0.file.modified }.max()
                let inUse = newest.map { Date().timeIntervalSince($0) < inUseWindow } ?? false
                let ids = list.compactMap { $0.meta.id }
                let subagents = list.filter { $0.meta.isSubagent }.count
                let project = cwd.isEmpty ? "Unknown project" : abbreviate(cwd)
                var detail = "\(list.count) session\(list.count == 1 ? "" : "s")"
                if subagents > 0 { detail += ", \(subagents) from sub-agents" }

                var lock: String?
                if inUse { lock = "Codex wrote to this in the last two minutes. Quit Codex, then scan again." }
                else if ids.count < list.count { lock = "Some sessions have no ID Codex can delete them by. Use codex resume --all to find them." }

                out.append(AgentItem(
                    id: "codex:\(sub):\(cwd)", kind: .chats, tool: .codex,
                    title: archived ? "Archived · \(project)" : project, detail: detail,
                    size: size, recentBytes: recent(list.map { $0.file }), lastUsed: newest,
                    level: inUse ? .inUse : .check,
                    what: archived
                        ? "Chats you archived in Codex. Archiving hides them from the list but keeps every byte on disk."
                        : "Codex session logs for this project. codex resume reads them.",
                    comesBack: "No. Deleted sessions can't be resumed, and they don't go to the Trash.",
                    howRemoved: "codex delete --force <session> for each of the \(ids.count) sessions",
                    lockReason: lock,
                    removal: ids.isEmpty ? nil : .codexDelete(ids: ids, files: list.map { $0.file.url })))
            }
        }
        return out
    }

    private struct CodexMeta { var id: String?; var cwd: String?; var isSubagent = false }

    /// The first line of a rollout file is `session_meta` with the session id and cwd.
    private static func codexMeta(_ url: URL) -> CodexMeta {
        var meta = CodexMeta()
        let text = head(url, bytes: 32 * 1024)
        var parsed = false
        for obj in jsonLines(text, max: 5) where (obj["type"] as? String) == "session_meta" {
            let p = obj["payload"] as? [String: Any] ?? [:]
            meta.id = p["id"] as? String
            meta.cwd = p["cwd"] as? String
            if let source = p["source"] as? [String: Any] { meta.isSubagent = source["subagent"] != nil }
            parsed = true
            break
        }
        if !parsed {
            // session_meta can carry long instructions, so the first line may not fit in what was read.
            let first = String(text.prefix { $0 != "\n" })
            if first.contains("\"session_meta\"") {
                meta.id = jsonString("id", in: first)
                meta.cwd = jsonString("cwd", in: first)
                meta.isSubagent = first.contains("\"subagent\"")
            }
        }
        // rollout-<timestamp>-<uuid>.jsonl: the session id is also the filename's last 36 characters.
        if meta.id == nil {
            let stem = url.deletingPathExtension().lastPathComponent
            let tail = String(stem.suffix(36))
            if UUID(uuidString: tail) != nil { meta.id = tail }
        }
        return meta
    }

    // MARK: - Worktrees

    static var hasGit: Bool {
        // Without developer tools, /usr/bin/git shows an install prompt instead of running.
        StartupItemsScanner.runStatus("/usr/bin/xcode-select", ["-p"]) == 0
    }

    private static func worktrees() -> [AgentItem] {
        guard hasGit else { return [] }
        var repos = Set<String>()
        for root in CleanupScanner.projectRoots {
            findRepos(in: home.appendingPathComponent(root), depth: 4, into: &repos)
        }
        // Agents that keep worktrees under the home folder rather than inside the repository.
        for dir in [".claude/worktrees", ".codex/worktrees"] {
            for wt in children(home.appendingPathComponent(dir)) {
                if let repo = mainRepo(ofWorktree: wt) { repos.insert(repo) }
            }
        }
        return repos.sorted().flatMap { worktrees(inRepo: URL(fileURLWithPath: $0)) }
    }

    private static func findRepos(in dir: URL, depth: Int, into repos: inout Set<String>) {
        guard depth > 0 else { return }
        for child in children(dir) where isDirectory(child) {
            let name = child.lastPathComponent
            if name.hasPrefix(".") || CleanupScanner.buildFolders[name] != nil { continue }
            let dotGit = child.appendingPathComponent(".git")
            if isDirectory(dotGit) { repos.insert(child.path); continue }   // don't descend into a repository
            if fm.fileExists(atPath: dotGit.path), let repo = mainRepo(ofWorktree: child) { repos.insert(repo); continue }
            findRepos(in: child, depth: depth - 1, into: &repos)
        }
    }

    /// A linked worktree's `.git` is a file: "gitdir: /repo/.git/worktrees/<name>".
    private static func mainRepo(ofWorktree url: URL) -> String? {
        guard let text = try? String(contentsOf: url.appendingPathComponent(".git"), encoding: .utf8),
              let line = text.split(separator: "\n").first, line.hasPrefix("gitdir: ") else { return nil }
        let gitdir = URL(fileURLWithPath: String(line.dropFirst("gitdir: ".count)).trimmingCharacters(in: .whitespaces))
        let dotGit = gitdir.deletingLastPathComponent().deletingLastPathComponent()   // …/.git
        guard dotGit.lastPathComponent == ".git" else { return nil }
        return dotGit.deletingLastPathComponent().path
    }

    private struct Porcelain { var path = ""; var head = ""; var branch: String?; var locked: String?; var prunable = false }

    private static func worktrees(inRepo repo: URL) -> [AgentItem] {
        let out = StartupItemsScanner.run(git, ["-C", repo.path, "worktree", "list", "--porcelain"])
        var blocks: [Porcelain] = []
        var cur: Porcelain?
        for raw in out.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("worktree ") {
                if let c = cur { blocks.append(c) }
                cur = Porcelain(path: String(line.dropFirst("worktree ".count)))
            } else if line.hasPrefix("HEAD ") { cur?.head = String(line.dropFirst(5)) }
            else if line.hasPrefix("branch ") { cur?.branch = String(line.dropFirst(7)).replacingOccurrences(of: "refs/heads/", with: "") }
            else if line == "locked" || line.hasPrefix("locked ") { cur?.locked = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
            else if line == "prunable" || line.hasPrefix("prunable ") { cur?.prunable = true }
        }
        if let c = cur { blocks.append(c) }
        guard blocks.count > 1 else { return [] }   // the first block is the main checkout

        let base = defaultBranch(repo) ?? blocks[0].head
        let repoName = repo.lastPathComponent
        return blocks.dropFirst().map { wt -> AgentItem in
            let url = URL(fileURLWithPath: wt.path)
            let name = wt.branch ?? "detached at \(wt.head.prefix(7))"
            let agent = wt.path.contains("/.claude/") ? "Claude Code · " : wt.path.contains("/.codex/") ? "Codex · " : ""

            if wt.prunable || !fm.fileExists(atPath: wt.path) {
                return AgentItem(
                    id: "wt:" + wt.path, kind: .worktree, tool: .git, title: "\(repoName) · \(name)",
                    detail: agent + "Folder is gone, git still lists it", size: 0, recentBytes: 0, lastUsed: nil,
                    level: .safe, what: "A worktree record whose folder was already deleted.",
                    comesBack: "Nothing to bring back. The branch is kept.", howRemoved: "git worktree prune",
                    lockReason: nil, removal: .gitPrune(repo: repo))
            }

            let dirty = !StartupItemsScanner.run(git, ["-C", wt.path, "status", "--porcelain"]).isEmpty
            let merged = !wt.head.isEmpty && !base.isEmpty
                && StartupItemsScanner.runStatus(git, ["-C", repo.path, "merge-base", "--is-ancestor", wt.head, base]) == 0
            let ahead = wt.branch == nil ? "" : StartupItemsScanner.run(git, ["-C", wt.path, "rev-list", "--count", "@{upstream}..HEAD"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let pushed = ahead == "0"
            let lastCommit = TimeInterval(StartupItemsScanner.run(git, ["-C", wt.path, "log", "-1", "--format=%ct"])
                .trimmingCharacters(in: .whitespacesAndNewlines)).map { Date(timeIntervalSince1970: $0) }

            let level: AgentItem.Level
            let state: String
            var lock: String?
            if dirty {
                level = .yours; state = "uncommitted changes"
                lock = "Has uncommitted or untracked files. Vigil never removes these. Commit or stash first."
            } else if let reason = wt.locked {
                level = .check; state = "locked"
                lock = "Locked with git worktree lock" + (reason.isEmpty ? "." : ": \(reason)")
            } else if merged {
                level = .safe; state = wt.branch == nil ? "clean, nothing new" : "clean, merged into \(shortRef(base))"
            } else {
                level = .check; state = pushed ? "clean, commits pushed but not merged" : "clean, has commits that aren't pushed"
            }

            return AgentItem(
                id: "wt:" + wt.path, kind: .worktree, tool: .git, title: "\(repoName) · \(name)",
                detail: agent + abbreviate(wt.path) + " · " + state,
                size: InstalledAppsScanner.directorySize(url), recentBytes: 0, lastUsed: lastCommit,
                level: level,
                what: merged ? "A finished worktree: nothing uncommitted, and its commits are already in \(shortRef(base))."
                             : "A worktree whose commits aren't in \(shortRef(base)) yet.",
                comesBack: wt.branch.map { "The folder can be recreated with git worktree add. Branch \($0) and its commits stay in the repository." }
                    ?? "The folder can be recreated. Its commits are already in \(shortRef(base)).",
                howRemoved: "git worktree remove \(abbreviate(wt.path)), then git worktree prune",
                lockReason: lock,
                removal: .gitWorktree(repo: repo, path: url))
        }
    }

    private static func defaultBranch(_ repo: URL) -> String? {
        let remoteHead = StartupItemsScanner.run(git, ["-C", repo.path, "symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !remoteHead.isEmpty { return remoteHead }
        for b in ["main", "master"]
        where StartupItemsScanner.runStatus(git, ["-C", repo.path, "rev-parse", "--verify", "--quiet", "refs/heads/\(b)"]) == 0 {
            return "refs/heads/\(b)"
        }
        return nil
    }

    private static func shortRef(_ ref: String) -> String {
        if ref.hasPrefix("refs/remotes/") { return String(ref.dropFirst("refs/remotes/".count)) }
        if ref.hasPrefix("refs/heads/") { return String(ref.dropFirst("refs/heads/".count)) }
        return String(ref.prefix(7))
    }

    // MARK: - Files

    struct FileInfo { let url: URL; let size: Int64; let modified: Date }

    static func files(under dir: URL, ext: String? = nil) -> [FileInfo] {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: keys) else { return [] }
        var out: [FileInfo] = []
        for case let url as URL in e {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            if let ext, url.pathExtension != ext { continue }
            out.append(FileInfo(url: url, size: Int64(v.totalFileAllocatedSize ?? 0),
                                modified: v.contentModificationDate ?? .distantPast))
        }
        return out
    }

    /// True if anything under `url` changed within the in-use window.
    static func recentlyWritten(_ url: URL) -> Bool {
        let found = isDirectory(url) ? files(under: url) : files(at: [url])
        return found.contains { Date().timeIntervalSince($0.modified) < inUseWindow }
    }

    static func files(at urls: [URL]) -> [FileInfo] {
        urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .contentModificationDateKey]) else { return nil }
            return FileInfo(url: url, size: Int64(v.totalFileAllocatedSize ?? 0), modified: v.contentModificationDate ?? .distantPast)
        }
    }

    private static func recent(_ fs: [FileInfo]) -> Int64 {
        let dayAgo = Date().addingTimeInterval(-86_400)
        return fs.filter { $0.modified > dayAgo }.reduce(Int64(0)) { $0 + $1.size }
    }

    private static func children(_ dir: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    private static func head(_ url: URL, bytes: Int = 64 * 1024) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        return String(decoding: (try? h.read(upToCount: bytes)) ?? Data(), as: UTF8.self)
    }

    private static func jsonLines(_ text: String, max: Int) -> [[String: Any]] {
        text.split(separator: "\n").prefix(max).compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }

    private static func samePath(_ a: String, _ b: URL) -> Bool {
        let x = URL(fileURLWithPath: a).resolvingSymlinksInPath().path
        return x == b.resolvingSymlinksInPath().path || a == b.path
    }

    static func abbreviate(_ path: String) -> String {
        let h = home.path
        return path == h ? "~" : path.hasPrefix(h + "/") ? "~" + path.dropFirst(h.count) : path
    }
}

/// Scan state for the Agents page and the sidebar badge, and the only place that removes anything.
final class AgentStore: ObservableObject {
    static let shared = AgentStore()

    @Published private(set) var items: [AgentItem] = []
    @Published private(set) var scanning = false
    @Published private(set) var scanned = false
    @Published private(set) var step = ""

    func scan() {
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .userInitiated).async {
            let found = AgentScanner.scan { s in DispatchQueue.main.async { self.step = s } }
            DispatchQueue.main.async {
                self.items = found.sorted { $0.size > $1.size }
                self.scanning = false
                self.scanned = true
                self.step = ""
            }
        }
    }

    struct Outcome { var freed: Int64 = 0; var removed = 0; var failed: [(String, String)] = [] }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func clean(_ picked: [AgentItem], completion: @escaping (Outcome) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var outcome = Outcome()
            for item in picked where item.isSelectable {
                do {
                    try self.remove(item)
                    outcome.freed += item.size
                    outcome.removed += 1
                } catch {
                    outcome.failed.append((item.title, error.localizedDescription))
                }
            }
            DispatchQueue.main.async {
                completion(outcome)
                self.scan()
            }
        }
    }

    private func remove(_ item: AgentItem) throws {
        switch item.removal {
        case .none:
            throw Failure(message: "Vigil doesn't know how to remove this safely.")

        case .trash(let url)?:
            // State may have changed since the scan.
            guard !AgentScanner.recentlyWritten(url) else { throw Failure(message: "It's in use again. End the session and retry.") }
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)

        case .codexDelete(let ids, let files)?:
            guard let codex = AgentLocator.path(for: .codex) else {
                throw Failure(message: "The Codex CLI isn't installed, so Vigil can't delete its sessions the supported way.")
            }
            guard !files.contains(where: AgentScanner.recentlyWritten) else {
                throw Failure(message: "Codex is writing to one of these sessions. Quit Codex and retry.")
            }
            var failedIDs: [String] = []
            var lastOutput = ""
            for id in ids {
                let r = Self.run(codex, ["delete", "--force", id])
                if r.status != 0 { failedIDs.append(id); lastOutput = r.output }
            }
            if !failedIDs.isEmpty {
                let why = lastOutput.split(separator: "\n").last.map(String.init) ?? "codex delete failed"
                throw Failure(message: "\(failedIDs.count) of \(ids.count) sessions weren't deleted: \(why)")
            }

        case .gitWorktree(let repo, let path)?:
            // No --force: git itself refuses a worktree with changes, a second safety net.
            let r = Self.run(AgentScanner.git, ["-C", repo.path, "worktree", "remove", path.path])
            guard r.status == 0 else {
                throw Failure(message: r.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "git worktree remove failed" : r.output)
            }
            _ = Self.run(AgentScanner.git, ["-C", repo.path, "worktree", "prune"])

        case .gitPrune(let repo)?:
            let r = Self.run(AgentScanner.git, ["-C", repo.path, "worktree", "prune"])
            guard r.status == 0 else { throw Failure(message: r.output) }
        }
    }

    /// Runs a tool non-interactively with the user's shell PATH (the Codex CLI needs node on it).
    private static func run(_ exe: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = AgentLocator.shellPath
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipe
        p.standardError = pipe
        guard (try? p.run()) != nil else { return (-1, "Couldn't start \(exe)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

extension AISnapshot {
    static func agents(_ items: [AgentItem], selected: Set<String>, scanned: Bool) -> String {
        guard scanned else { return machine() + "\nThe Agents page hasn't scanned yet." }
        var lines = [machine()]
        for kind in [AgentItem.Kind.chats, .worktree] {
            let group = items.filter { $0.kind == kind }
            let total = group.reduce(Int64(0)) { $0 + $1.size }
            lines.append("\(kind == .chats ? "AI agent chat history" : "Git worktrees"): \(group.count) items, \(Format.bytes(total))")
            lines += group.prefix(12).map { i in
                "  - [\(i.tool.rawValue)] \(i.title) · \(i.detail): \(Format.bytes(i.size))"
                    + (i.recentBytes > 0 ? ", \(Format.bytes(i.recentBytes)) written in the last 24 h" : "")
                    + (i.lockReason != nil ? " (locked: \(i.lockReason!))" : "")
                    + (selected.contains(i.id) ? " [selected]" : "")
            }
        }
        lines.append("Chats can't be recovered once deleted; worktree removal keeps branches.")
        return lines.joined(separator: "\n")
    }
}
