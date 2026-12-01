import Foundation
import SwiftUI

/// "Ask AI": sends a text snapshot of the current page to an AI agent the user
/// already has installed (Claude Code, Codex, Cursor, Pi, Ollama or their own
/// command) and streams back recommendations.
///
/// Safety: every agent runs one-shot, with its tools or sandbox set to
/// read-only, in an empty scratch folder. Vigil never runs anything the agent
/// suggests; the user acts on the advice themselves.
enum AIAgentKind: String, CaseIterable, Identifiable {
    case claude, codex, cursor, pi, ollama, custom
    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .cursor: return "Cursor"
        case .pi: return "Pi"
        case .ollama: return "Ollama (on this Mac)"
        case .custom: return "Custom command"
        }
    }

    /// Executable names to look for, in order.
    var binaries: [String] {
        switch self {
        case .claude: return ["claude"]
        case .codex: return ["codex"]
        case .cursor: return ["cursor-agent", "agent"]
        case .pi: return ["pi"]
        case .ollama: return ["ollama"]
        case .custom: return []
        }
    }

    var installHint: String {
        switch self {
        case .claude: return "Install Claude Code, then run `claude` once to sign in."
        case .codex: return "Install Codex (`brew install --cask codex`), then run `codex login`."
        case .cursor: return "Install the Cursor CLI, then run `cursor-agent login`."
        case .pi: return "Install Pi from pi.dev, then run `pi` and `/login`."
        case .ollama: return "Install Ollama and pull a model, e.g. `ollama pull llama3.2`."
        case .custom: return "Any command that reads the prompt on stdin and prints the answer."
        }
    }

    /// Ollama runs the model locally; the others send the snapshot to their provider.
    var staysOnMac: Bool { self == .ollama }

    /// Arguments for a one-shot, read-only run. `prompt` is also written to stdin
    /// for agents that read it there.
    func arguments(prompt: String, ollamaModel: String) -> (args: [String], promptOnStdin: Bool) {
        switch self {
        case .claude:
            // Print + plan mode; deny tools that change files, run commands or browse.
            // (MultiEdit is gone from current Claude Code — listing it only warns.)
            // --no-session-persistence: don't leave a transcript in ~/.claude/projects for
            // every Ask AI run (same intent as Codex --ephemeral and Pi --no-session).
            return (["-p", "--no-session-persistence", "--output-format", "text", "--permission-mode", "plan",
                     "--disallowedTools", "Bash,Edit,Write,NotebookEdit,WebFetch,WebSearch,Task"], true)
        case .codex:
            // `exec` is non-interactive and prints only the final message on stdout.
            return (["exec", "--sandbox", "read-only", "--skip-git-repo-check", "--ephemeral", "-"], true)
        case .cursor:
            // Ask mode is Cursor's read-only mode.
            return (["-p", "--mode", "ask", "--output-format", "text", prompt], false)
        case .pi:
            // Piped stdin is prepended to the message; no tools, nothing saved.
            return (["--print", "--no-tools", "--no-session", "--no-context-files",
                     "Answer using the snapshot and instructions above."], true)
        case .ollama:
            return (["run", ollamaModel.isEmpty ? "llama3.2" : ollamaModel], true)
        case .custom:
            return ([], true)
        }
    }
}

/// Finds agent executables. Apps opened from Finder get a minimal PATH, so this
/// asks the user's login shell once and also checks the usual install folders.
enum AgentLocator {
    private static let lock = NSLock()
    private static var cache: [String: String] = [:]

    static let shellPath: String = {
        let out = run("/bin/zsh", ["-lic", "printf %s \"$PATH\""]) ?? ""
        let home = NSHomeDirectory()
        let extras = ["\(home)/.local/bin", "\(home)/.claude/local", "\(home)/.npm-global/bin", "\(home)/.bun/bin",
                      "\(home)/.cursor/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        let parts = out.split(separator: ":").map(String.init) + extras
        var seen = Set<String>()
        return parts.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
    }()

    static func path(for kind: AIAgentKind) -> String? {
        for name in kind.binaries {
            lock.lock(); let hit = cache[name]; lock.unlock()
            if let hit { return hit.isEmpty ? nil : hit }
            let found = shellPath.split(separator: ":")
                .map { "\($0)/\(name)" }
                .first { FileManager.default.isExecutableFile(atPath: $0) }
            lock.lock(); cache[name] = found ?? ""; lock.unlock()
            if let found { return found }
        }
        return nil
    }

    static func resetCache() { lock.lock(); cache = [:]; lock.unlock() }

    private static func run(_ exe: String, _ args: [String]) -> String? {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}

/// Pages hand Vigil a closure that describes what they're showing right now.
final class AIContextBoard {
    static let shared = AIContextBoard()
    private var providers: [Page: () -> String] = [:]

    func register(_ page: Page, _ make: @escaping () -> String) { providers[page] = make }
    func snapshot(for page: Page) -> String? { providers[page]?() }
}

extension View {
    /// Describes this page for Ask AI. The closure runs only when the user asks.
    func aiContext(_ page: Page, _ make: @escaping () -> String) -> some View {
        onAppear { AIContextBoard.shared.register(page, make) }
    }
}

/// One Ask AI conversation turn: builds the prompt, runs the agent, streams output.
final class AIAssistant: ObservableObject {
    enum State: Equatable { case idle, running, done, failed(String) }

    @Published private(set) var state: State = .idle
    @Published private(set) var answer = ""
    @Published private(set) var lastPrompt = ""

    private var process: Process?
    private var timeout: DispatchWorkItem?

    static let scratch: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Vigil/ai-workspace", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Earlier turns in this chat, oldest first, so follow-ups like "what about the second one?" work.
    /// The CLIs are one-shot, so the conversation is replayed in each prompt (capped to stay short).
    func prompt(page: Page, snapshot: String, question: String, history: [(user: String, assistant: String)] = []) -> String {
        let past = history.suffix(6).map { "User: \($0.user)\nYou: \(String($0.assistant.prefix(1500)))" }.joined(separator: "\n\n")
        let ask = question.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        You are a macOS performance and maintenance advisor built into Vigil, a system monitor.
        Below is a snapshot of Vigil's \(page.title) screen, taken \(Date().formatted(date: .abbreviated, time: .standard)).

        \(past.isEmpty ? "" : "--- EARLIER IN THIS CHAT ---\n\(past)\n--- END EARLIER ---\n")
        \(ask.isEmpty ? "Give the 3 to 5 most useful recommendations for this Mac based on this screen." : "The user asks: \(ask)")

        Rules:
        - Base every point on the numbers in the snapshot and quote them. Don't guess at data that isn't there.
        - For each recommendation: what you see, why it matters, and the exact step (a button in Vigil or a macOS setting).
        - Put the most impactful item first. If things look healthy, say so plainly instead of inventing problems.
        - Never suggest deleting system files or turning off security features. Flag anything risky.
        - You are advising only: don't run commands, open files or change anything.
        - Under 250 words, Markdown with short bullets. For a quick follow-up, answer in a few sentences.

        --- SNAPSHOT ---
        \(snapshot)
        --- END SNAPSHOT ---
        """
    }

    func ask(page: Page, question: String, history: [(user: String, assistant: String)] = []) {
        let prefs = Preferences.shared
        var snapshot = AIContextBoard.shared.snapshot(for: page) ?? "No data on this page yet."
        if prefs.aiRedact { snapshot = Self.redact(snapshot) }
        let text = prompt(page: page, snapshot: snapshot, question: question, history: history)
        lastPrompt = text
        answer = ""
        state = .running

        let kind = prefs.aiAgentKind
        let (args, onStdin) = kind.arguments(prompt: text, ollamaModel: prefs.aiOllamaModel)
        let p = Process()
        if kind == .custom {
            let cmd = prefs.aiCustomCommand.trimmingCharacters(in: .whitespaces)
            guard !cmd.isEmpty else { return fail("Set a custom command in Settings › AI.") }
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lc", cmd]
        } else {
            guard let exe = AgentLocator.path(for: kind) else {
                return fail("\(kind.title) isn't installed or isn't on your PATH. \(kind.installHint)")
            }
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
        }

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = AgentLocator.shellPath
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        p.environment = env
        p.currentDirectoryURL = Self.scratch

        let out = Pipe(), err = Pipe(), input = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = input
        var errText = ""

        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.answer += Self.stripANSI(s) }
        }
        err.fileHandleForReading.readabilityHandler = { h in
            if let s = String(data: h.availableData, encoding: .utf8) { errText = String((errText + s).suffix(2000)) }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            let rest = out.fileHandleForReading.readDataToEndOfFile()
            DispatchQueue.main.async {
                guard let self else { return }
                self.timeout?.cancel()
                if let s = String(data: rest, encoding: .utf8) { self.answer += Self.stripANSI(s) }
                self.process = nil
                if self.state != .running { return }   // stopped by the user
                if proc.terminationStatus == 0, !self.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.state = .done
                } else {
                    let detail = Self.stripANSI(errText).trimmingCharacters(in: .whitespacesAndNewlines)
                    self.state = .failed(detail.isEmpty
                        ? "\(kind.title) stopped without an answer (exit \(proc.terminationStatus)). Check that you're signed in."
                        : String(detail.suffix(600)))
                }
            }
        }

        do { try p.run() } catch { return fail("Couldn't start \(kind.title): \(error.localizedDescription)") }
        process = p
        if onStdin { input.fileHandleForWriting.write(Data(text.utf8)) }
        try? input.fileHandleForWriting.close()

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state == .running else { return }
            self.stop()
            self.state = .failed("\(kind.title) took longer than 3 minutes, so Vigil stopped it.")
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 180, execute: work)
    }

    func stop() {
        timeout?.cancel()
        if process?.isRunning == true { process?.terminate() }
        process = nil
        if state == .running { state = answer.isEmpty ? .idle : .done }
    }

    private func fail(_ message: String) { state = .failed(message) }

    /// Hides the user's name and home folder before anything leaves Vigil.
    static func redact(_ s: String) -> String {
        s.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            .replacingOccurrences(of: NSUserName(), with: "<user>")
            .replacingOccurrences(of: Host.current().localizedName ?? "\u{0}", with: "<this Mac>")
    }

    private static let ansi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]")
    static func stripANSI(_ s: String) -> String {
        ansi.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
    }
}
