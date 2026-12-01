import AppKit
import Combine
import SwiftUI

// MARK: - Conversation

/// One chat that lives for the whole window session, across page switches. Each
/// message remembers which page it was asked from, so the snapshot matches.
final class AIChat: ObservableObject {
    static let shared = AIChat()

    struct Message: Identifiable, Equatable {
        enum Role { case user, assistant, notice }
        let id = UUID()
        let role: Role
        var text: String
        let page: Page
        var failed = false
        var prompt = ""          // what was sent, for "What was sent"
        let date = Date()
    }

    @Published var isOpen = false
    @Published private(set) var messages: [Message] = []
    @Published private(set) var running = false

    private let assistant = AIAssistant()
    private var bag: Set<AnyCancellable> = []
    private var streamingID: Message.ID?

    private init() {
        // Stream the assistant's output into the last bubble as it arrives.
        assistant.$answer.receive(on: RunLoop.main).sink { [weak self] text in
            guard let self, let id = self.streamingID, let i = self.messages.firstIndex(where: { $0.id == id }) else { return }
            self.messages[i].text = text
        }.store(in: &bag)
        assistant.$state.receive(on: RunLoop.main).sink { [weak self] state in
            guard let self else { return }
            switch state {
            case .running: self.running = true
            case .done, .idle:
                self.running = false
                self.finishStreaming()
            case .failed(let msg):
                self.running = false
                if let id = self.streamingID, let i = self.messages.firstIndex(where: { $0.id == id }) {
                    self.messages[i].failed = true
                    if self.messages[i].text.isEmpty { self.messages[i].text = msg }
                }
                self.streamingID = nil
            }
        }.store(in: &bag)
    }

    func toggle() { withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { isOpen.toggle() } }
    func open() { if !isOpen { toggle() } }

    /// Send a question about `page`. An empty question asks for recommendations.
    func send(_ question: String, page: Page) {
        guard !running else { return }
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        // Note when the conversation moves to another page, so the context switch is visible.
        if let lastPage = messages.last(where: { $0.role != .notice })?.page, lastPage != page {
            messages.append(Message(role: .notice, text: "Now looking at \(page.title)", page: page))
        }
        messages.append(Message(role: .user, text: q.isEmpty ? "Give me recommendations for \(page.title)" : q, page: page))
        let reply = Message(role: .assistant, text: "", page: page)
        messages.append(reply)
        streamingID = reply.id
        assistant.ask(page: page, question: q, history: history())
        if let i = messages.firstIndex(where: { $0.id == reply.id }) { messages[i].prompt = assistant.lastPrompt }
    }

    func stop() { assistant.stop() }

    func retry(_ m: Message) {
        guard let i = messages.firstIndex(where: { $0.id == m.id }), i > 0, messages[i - 1].role == .user else { return }
        let q = messages[i - 1].text
        messages.removeSubrange((i - 1)...i)
        send(q.hasPrefix("Give me recommendations for") ? "" : q, page: m.page)
    }

    func clear() {
        stop()
        withAnimation(.easeOut(duration: 0.2)) { messages = [] }
    }

    private func finishStreaming() {
        guard let id = streamingID, let i = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[i].text = messages[i].text.trimmingCharacters(in: .whitespacesAndNewlines)
        if messages[i].text.isEmpty { messages.remove(at: i) }
        streamingID = nil
    }

    /// Completed question and answer pairs, oldest first, excluding the one being asked now.
    private func history() -> [(user: String, assistant: String)] {
        var out: [(String, String)] = []
        var pending: String?
        for m in messages.dropLast(2) {
            switch m.role {
            case .user: pending = m.text
            case .assistant where !m.failed: if let u = pending { out.append((u, m.text)); pending = nil }
            default: break
            }
        }
        return out.map { (user: $0.0, assistant: $0.1) }
    }
}

// MARK: - Panel

/// Ask AI as a chat panel on the right side of the window. ⌘J opens and closes it;
/// it keeps the conversation while you move between pages and always answers about
/// the page you're on.
struct AIChatPanel: View {
    let page: Page
    @ObservedObject private var chat = AIChat.shared
    @ObservedObject private var prefs = Preferences.shared
    @State private var draft = ""
    @State private var showPrompt: AIChat.Message?
    @FocusState private var composerFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            if chat.messages.isEmpty { welcome } else { thread }
            composer
        }
        .frame(maxHeight: .infinity)
        .panelSurface()
        .onAppear { composerFocused = true }
        .onChange(of: chat.isOpen) { if $0 { composerFocused = true } }
        .sheet(item: $showPrompt) { m in
            VStack(alignment: .leading, spacing: 10) {
                Text("Sent to \(prefs.aiAgentKind.title)").font(.headline)
                ScrollView {
                    Text(m.prompt).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack { Spacer(); Button("Done") { showPrompt = nil }.keyboardShortcut(.defaultAction) }
            }
            .padding(16).frame(width: 560, height: 480)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Theme.brand, Theme.brand.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                Image(systemName: Icon.ai).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(chat.running ? Theme.Status.warning.color : Theme.brand)
                    .frame(width: 9, height: 9).overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Vigil AI").font(.headline)
                Text(chat.running ? "Thinking…" : "via \(prefs.aiAgentKind.title) · \(prefs.aiAgentKind.staysOnMac ? "stays on this Mac" : "sent to its service")")
                    .font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            Spacer()
            if !chat.messages.isEmpty {
                IconButton("square.and.pencil", help: "New chat") { chat.clear(); draft = "" }
            }
            IconButton("xmark", help: "Close (⌘J)") { chat.toggle() }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    // MARK: Empty state

    private var welcome: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: Icon.ai)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Theme.brand)
                .frame(width: 64, height: 64)
                .background(Theme.brand.opacity(0.12), in: Circle())
            VStack(spacing: 4) {
                Text("Ask about \(page.title)").font(.title3.weight(.semibold))
                Text("I read what's on this page, never your files, and suggest what to do.")
                    .font(.callout).foregroundStyle(Theme.inkSecondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                suggestion("Give me recommendations", icon: "lightbulb", question: "")
                ForEach(AskAIPanel.suggestions(for: page), id: \.self) { s in suggestion(s, icon: "bubble.left", question: s) }
            }
            Spacer()
        }
        .padding(18)
        .frame(maxHeight: .infinity)
    }

    private func suggestion(_ title: String, icon: String, question: String) -> some View {
        Button { chat.send(question, page: page) } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(Theme.brand).frame(width: 16)
                Text(title).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(Theme.inkMuted)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassHover()
    }

    // MARK: Thread

    private var thread: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(chat.messages) { m in
                        bubble(m).id(m.id)
                            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                    }
                    if !chat.running, let last = chat.messages.last, last.role == .assistant, !last.failed {
                        followUps.id("followups")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(14)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: chat.messages.count)
            }
            .onChange(of: chat.messages) { _ in withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) } }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    @ViewBuilder
    private func bubble(_ m: AIChat.Message) -> some View {
        switch m.role {
        case .notice:
            HStack {
                Rectangle().fill(Theme.tileBorder).frame(height: 1)
                Label(m.text, systemImage: m.page.icon).font(.caption).foregroundStyle(Theme.inkMuted).fixedSize()
                Rectangle().fill(Theme.tileBorder).frame(height: 1)
            }
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(m.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .foregroundStyle(.white)
                    .background(LinearGradient(colors: [Theme.brand, Theme.brand.opacity(0.82)], startPoint: .top, endPoint: .bottom),
                                in: BubbleShape(mine: true))
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if m.text.isEmpty {
                        TypingDots()
                    } else if m.failed {
                        Label(m.text, systemImage: Theme.Status.warning.symbol)
                            .foregroundStyle(Theme.Status.warning.color).font(.callout)
                    } else {
                        MarkdownText(m.text).textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: BubbleShape(mine: false))

                if !m.text.isEmpty, chat.messages.last?.id != m.id || !chat.running {
                    HStack(spacing: 2) {
                        if m.failed {
                            Button("Try again") { chat.retry(m) }.actionStyle(.link).font(.caption)
                        } else {
                            IconButton(Icon.copy, help: "Copy answer") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(m.text, forType: .string)
                            }
                        }
                        if !m.prompt.isEmpty {
                            IconButton("eye", help: "What was sent") { showPrompt = m }
                        }
                        Spacer()
                        Text(m.date, style: .time).font(.caption2).foregroundStyle(Theme.inkMuted)
                    }
                    .padding(.leading, 4)
                }
            }
            .padding(.trailing, 24)
        }
    }

    private var followUps: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(["Explain that simply", "What should I do first?", "Is any of this risky?"], id: \.self) { s in
                    Button(s) { chat.send(s, page: page) }
                        .actionStyle(.secondary).controlSize(.small)
                }
            }
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label("About \(page.title)", systemImage: page.icon)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.sidebarColor(page).opacity(0.13), in: Capsule())
                    .foregroundStyle(Theme.sidebarColor(page))
                    .help("Answers use what's on the \(page.title) page right now")
                Spacer()
                if prefs.aiRedact {
                    Label("Name hidden", systemImage: Icon.locked).font(.caption2).foregroundStyle(Theme.inkMuted)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text(chat.messages.isEmpty ? "Ask anything about this page…" : "Ask a follow-up…")
                            .foregroundStyle(Theme.inkMuted).padding(.top, 1).allowsHitTesting(false)
                    }
                    TextField("", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...5)
                        .focused($composerFocused)
                        .onSubmit(send)
                }
                if chat.running {
                    Button(action: chat.stop) {
                        Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 28, height: 28).background(Theme.inkSecondary, in: Circle())
                    }
                    .buttonStyle(.plain).help("Stop").accessibilityLabel("Stop answering")
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(draft.trimmingCharacters(in: .whitespaces).isEmpty ? Theme.inkMuted : Theme.brand, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Send (Return)")
                    .accessibilityLabel("Send")
                }
            }
            .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
            .background(.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(composerFocused ? Theme.brand.opacity(0.6) : Theme.tileBorder, lineWidth: composerFocused ? 1.5 : 1))
            .animation(.easeOut(duration: 0.15), value: composerFocused)
        }
        .padding(12)
    }

    private func send() {
        let q = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !chat.running else { return }
        draft = ""
        chat.send(q, page: page)
    }
}

/// Rounded bubble with one tighter corner pointing at the speaker. Drawn by hand so it
/// works on macOS 13 (per-corner radii arrived in macOS 14).
private struct BubbleShape: Shape {
    let mine: Bool
    func path(in r: CGRect) -> Path {
        let big = min(16, r.height / 2), small: CGFloat = 5
        let bl = mine ? big : small, br = mine ? small : big
        var p = Path()
        p.move(to: CGPoint(x: r.minX + big, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - big, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + big), radius: big)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - br))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - br, y: r.maxY), radius: br)
        p.addLine(to: CGPoint(x: r.minX + bl, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - bl), radius: bl)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + big))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + big, y: r.minY), radius: big)
        p.closeSubpath()
        return p
    }
}

/// Three dots that bounce while the answer hasn't started.
private struct TypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(Theme.inkMuted)
                        .frame(width: 7, height: 7)
                        .offset(y: reduceMotion ? 0 : -3 * max(0, sin(t * 6 - Double(i) * 0.7)))
                }
            }
            .frame(height: 16)
        }
        .accessibilityLabel("Thinking")
    }
}
