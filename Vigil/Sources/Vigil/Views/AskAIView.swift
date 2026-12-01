import AppKit
import SwiftUI

struct SidebarAskAICard: View {
    let page: Page
    @ObservedObject private var prefs = Preferences.shared
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Vigil AI", systemImage: Icon.ai)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.inkSecondary)
            Text("Get recommendations for \(page.title).")
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if prefs.aiEnabled {
                Button { open = true } label: { Label("Ask AI…", systemImage: Icon.ai) }
                    .actionStyle(.primary)
                    .controlSize(.small)
                    .keyboardShortcut("j", modifiers: .command)
                    .help("Ask \(prefs.aiAgentKind.title) for recommendations about this page (⌘J)")
                    .popover(isPresented: $open, arrowEdge: .trailing) {
                        AskAIPanel(page: page)
                    }
            } else {
                Text("Enable AI in Settings.")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tileSurface()
        .onAppear { DispatchQueue.global(qos: .utility).async { _ = AgentLocator.shellPath } }
    }
}

/// Round glass ✨ button pinned to the bottom-right of every page, as in the
/// redesign. ⌘J stays on the sidebar card so the shortcut is registered once.
struct FloatingAskAIButton: View {
    let page: Page
    @ObservedObject private var prefs = Preferences.shared
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        // Cleanup and Agents keep their Clean button in that corner.
        if prefs.aiEnabled, page != .cleanup, page != .agents {
            Button { open = true } label: {
                Image(systemName: Icon.ai)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .floatingGlass(in: Circle(), interactive: true)
            .overlay(Circle().strokeBorder(Theme.tileHighlight, lineWidth: 1))
            .shadow(color: .black.opacity(hovering ? 0.18 : 0.10), radius: hovering ? 12 : 8, y: 3)
            .scaleEffect(hovering ? 1.06 : 1)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .help("Ask \(prefs.aiAgentKind.title) about \(page.title) (⌘J)")
            .accessibilityLabel("Ask AI about \(page.title)")
            .popover(isPresented: $open, arrowEdge: .top) { AskAIPanel(page: page) }
        }
    }
}

/// Agent picker, suggested questions, a free-text question, and the streamed answer.
struct AskAIPanel: View {
    let page: Page
    @ObservedObject private var prefs = Preferences.shared
    @StateObject private var ai = AIAssistant()
    @State private var question = ""
    @State private var showPrompt = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            suggestions
            HStack(spacing: 8) {
                TextField("Ask about \(page.title.lowercased())…", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                if ai.state == .running {
                    StopButton { ai.stop() }
                } else {
                    Button(action: send) {
                        Label(question.isEmpty ? "Recommend" : "Ask", systemImage: Icon.ai)
                    }
                    .actionStyle(.primary)
                    .keyboardShortcut(.defaultAction)
                }
            }

            Divider()
            answerArea
            footer
        }
        .padding(16)
        .frame(width: 480, height: 540)
        .onDisappear { ai.stop() }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: Icon.ai).foregroundStyle(Theme.brand)
            Text("Ask AI").font(.headline)
            Text("· \(page.title)").foregroundStyle(Theme.inkSecondary)
            Spacer()
            Menu {
                ForEach(AIAgentKind.allCases) { k in
                    Button {
                        prefs.aiAgentKind = k
                    } label: {
                        if k == prefs.aiAgentKind { Label(k.title, systemImage: "checkmark") } else { Text(k.title) }
                    }
                    .disabled(k != .custom && AgentLocator.path(for: k) == nil)
                }
                Divider()
                Button("AI Settings…") { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
            } label: {
                Text(prefs.aiAgentKind.title)
            }
            .fixedSize()
        }
    }

    private var suggestions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Self.suggestions(for: page), id: \.self) { s in
                    Button(s) { question = s; send() }
                        .actionStyle(.secondary).controlSize(.small)
                        .disabled(ai.state == .running)
                }
            }
        }
    }

    @ViewBuilder private var answerArea: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                switch ai.state {
                case .idle:
                    Text("Vigil sends a text summary of this page to \(prefs.aiAgentKind.title) and asks for the most useful next steps. Nothing on your Mac is changed.")
                        .foregroundStyle(Theme.inkSecondary)
                case .failed(let message):
                    Label(message, systemImage: Theme.Status.warning.symbol)
                        .foregroundStyle(Theme.Status.warning.color)
                        .textSelection(.enabled)
                case .running, .done:
                    if ai.answer.isEmpty {
                        HStack(spacing: 8) {
                            ScanPulse()
                            Text("\(prefs.aiAgentKind.title) is reading the snapshot…").foregroundStyle(Theme.inkSecondary)
                        }
                    }
                    MarkdownText(ai.answer)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Label(prefs.aiAgentKind.staysOnMac ? "Stays on this Mac" : "Sent to \(prefs.aiAgentKind.title)'s provider",
                  systemImage: prefs.aiAgentKind.staysOnMac ? Icon.locked : "icloud")
                .font(.caption).foregroundStyle(Theme.inkSecondary)
            Spacer()
            if !ai.lastPrompt.isEmpty {
                Button("What was sent") { showPrompt = true }.actionStyle(.link).font(.caption)
            }
            if !ai.answer.isEmpty {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ai.answer, forType: .string)
                } label: { Label("Copy", systemImage: Icon.copy) }
                .actionStyle(.secondary)
                .controlSize(.small)
            }
        }
        .sheet(isPresented: $showPrompt) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Sent to \(prefs.aiAgentKind.title)").font(.headline)
                ScrollView {
                    Text(ai.lastPrompt).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack { Spacer(); Button("Done") { showPrompt = false }.keyboardShortcut(.defaultAction) }
            }
            .padding(16).frame(width: 560, height: 480)
        }
    }

    private func send() {
        guard ai.state != .running else { return }
        ai.ask(page: page, question: question)
    }

    static func suggestions(for page: Page) -> [String] {
        switch page {
        case .summary: return ["Why does my Mac feel slow?", "Anything I should fix?", "Is memory pressure a problem?"]
        case .performance: return ["What's using my CPU?", "Is this temperature normal?", "How do I save battery?"]
        case .processes: return ["Which processes can I safely quit?", "Anything suspicious running?", "What's using the most energy?"]
        case .apps: return ["Which apps can I uninstall?", "Which startup items should I turn off?", "What's taking the most space?"]
        case .bluetooth: return ["Why is my connection weak?", "Which batteries need charging?", "Fix audio dropouts"]
        case .cleanup: return ["What's safe to clean?", "What should I review by hand?", "How much can I free?"]
        case .agents: return ["Which agent chats can I delete?", "Why is this chat log so big?", "Which worktrees are finished?"]
        case .diskSpace: return ["What's filling my disk?", "What can I move or delete?", "Is anything unusually large?"]
        }
    }
}

/// Block-level Markdown (headings, bullets, code) using AttributedString per line.
struct MarkdownText: View {
    let source: String
    init(_ source: String) { self.source = source }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(source.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                lineView(line)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func lineView(_ raw: String) -> some View {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty {
            Spacer().frame(height: 4)
        } else if line.hasPrefix("#") {
            Text(inline(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))).font(.headline).padding(.top, 4)
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(Theme.brand)
                Text(inline(String(line.dropFirst(2))))
            }
            .padding(.leading, raw.hasPrefix("  ") ? 14 : 0)
        } else if let r = line.range(of: #"^\d+[.)] "#, options: .regularExpression) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(line[r].trimmingCharacters(in: .whitespaces)).monospacedDigit().foregroundStyle(Theme.brand)
                Text(inline(String(line[r.upperBound...])))
            }
        } else if line.hasPrefix("```") {
            EmptyView()
        } else {
            Text(inline(line))
        }
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}
