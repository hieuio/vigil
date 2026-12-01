import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject private var loc = Localizer.shared

    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label(L("General"), systemImage: Icon.settings) }
            AppearanceSettings().tabItem { Label(L("Appearance"), systemImage: "paintpalette") }
            SidebarSettings().tabItem { Label(L("Sidebar"), systemImage: "sidebar.left") }
            PrivacySettings().tabItem { Label(L("Privacy"), systemImage: "hand.raised") }
            AISettings().tabItem { Label("AI", systemImage: Icon.ai) }
            PermissionsSettings().tabItem { Label(L("Permissions"), systemImage: "lock.shield") }
            LicenseSettings().tabItem { Label(L("License"), systemImage: "key") }
            UpdateSettings().tabItem { Label(L("Updates"), systemImage: "arrow.down.circle") }
        }
        .frame(width: 560, height: 420)
        // Grouped forms float on the same living glass as the main window.
        .scrollContentBackground(.hidden)
        .background(AmbientBackdrop(intensity: .subtle))
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject var monitor: SystemMonitor
    @ObservedObject private var prefs = Preferences.shared
    @ObservedObject private var loc = Localizer.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Picker(L("Monitoring profile"), selection: $monitor.profile) {
                ForEach(MonitoringProfile.allCases) { Text($0.title).tag($0) }
            }
            Text(profileHelp).font(.caption).foregroundStyle(.secondary)

            Picker(L("Language"), selection: $loc.language) {
                ForEach(Localizer.Language.allCases) { Text($0.title).tag($0) }
            }

            Toggle(L("Launch at login"), isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { launchAtLogin = SMAppService.mainApp.status == .enabled }
                }
            Toggle("Keep running in the background when the window closes", isOn: $prefs.runInBackground)
            Toggle("Show CPU and memory in the menu bar", isOn: $prefs.showMenuBarItem)
            Toggle("Global shortcut ⌥⌘M brings Vigil forward", isOn: $prefs.hotKeyEnabled)
                .onChange(of: prefs.hotKeyEnabled) { $0 ? GlobalHotKey.shared.register() : GlobalHotKey.shared.unregister() }

            Section(L("Units")) {
                Picker("Sizes", selection: $prefs.byteBase) { ForEach(Preferences.ByteBase.allCases) { Text($0.title).tag($0) } }
                Picker("Network speed", selection: $prefs.rateUnit) { ForEach(Preferences.RateUnit.allCases) { Text($0.title).tag($0) } }
                Picker("Temperature", selection: $prefs.tempUnit) { ForEach(Preferences.TempUnit.allCases) { Text($0.title).tag($0) } }
            }
        }
        .formStyle(.grouped)
    }

    private var profileHelp: String {
        switch monitor.profile {
        case .powerSaving: return "Samples every 5 s. Lowest overhead, best on battery."
        case .normal: return "Samples every 2 s."
        case .diagnostic: return "Samples every second and keeps temperature sensors live everywhere."
        }
    }
}

private struct AppearanceSettings: View {
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage("showDockIcon") private var showDockIcon = true
    @ObservedObject private var prefs = Preferences.shared

    var body: some View {
        Form {
            Picker(L("Appearance"), selection: $appearance) {
                Text("Follow my Mac").tag(Appearance.system)
                Text("Light").tag(Appearance.light)
                Text("Dark").tag(Appearance.dark)
            }
            .pickerStyle(.radioGroup)
            HStack {
                ColorPicker("Accent colour", selection: Binding(
                    get: { prefs.accent ?? .accentColor }, set: { prefs.accent = $0 }), supportsOpacity: false)
                Button("Use system accent") { prefs.accent = nil }.disabled(prefs.accent == nil)
            }
            Toggle("Show Dock icon", isOn: $showDockIcon)
                .onChange(of: showDockIcon) { NSApp.setActivationPolicy($0 ? .regular : .accessory) }
        }
        .formStyle(.grouped)
    }
}

private struct SidebarSettings: View {
    @ObservedObject private var prefs = Preferences.shared

    var body: some View {
        VStack(alignment: .leading) {
            Text("Drag to reorder, or select a page in the sidebar and press ⌥⌘↑ / ⌥⌘↓. Hidden pages stay reachable from the View menu and quick search.")
                .font(.caption).foregroundStyle(.secondary)
            List {
                ForEach(prefs.pageOrder) { page in
                    HStack {
                        Image(systemName: page.icon).frame(width: 20)
                        Text(page.title)
                        Spacer()
                        Toggle("Show", isOn: Binding(get: { !prefs.hiddenPages.contains(page) },
                                                     set: { prefs.setHidden(page, !$0) }))
                            .labelsHidden()
                            .disabled(page == .summary)   // keep at least one page
                    }
                }
                .onMove { from, to in
                    var order = prefs.pageOrder
                    order.move(fromOffsets: from, toOffset: to)
                    prefs.pageOrder = order
                }
            }
            Button("Reset to default") { prefs.resetSidebar() }
        }
        .padding()
    }
}

private struct PrivacySettings: View {
    @EnvironmentObject var monitor: SystemMonitor
    @ObservedObject private var helper = HelperClient.shared
    @State private var confirmClear = false

    var body: some View {
        Form {
            Section {
                Text(LicenseManager.seatLicensingEnabled
                     ? "Monitoring data never leaves your Mac. Vigil only connects to the internet to check your license and, at most once a day, for updates. Ask AI sends a page summary only when you ask, and only to the agent you choose in the AI tab."
                     : "Monitoring data never leaves your Mac. This open-source build does not use a license server; Vigil may check for updates at most once a day. Ask AI sends a page summary only when you ask, and only to the agent you choose in the AI tab.")
                    .font(.caption)
            }
            Section(L("History")) {
                Toggle("Save 30 days of app usage history", isOn: Binding(get: { monitor.saveHistory },
                                                                         set: { monitor.saveHistory = $0 }))
                Button("Delete saved history…") { confirmClear = true }
            }
            Section(L("Privileged helper")) {
                Text("Optional. Lets Vigil read other users' processes and energy counters, signal or reprioritise any process, switch launch daemons, and flush DNS.")
                    .font(.caption).foregroundStyle(.secondary)
                switch helper.status {
                case .enabled:
                    LabeledContent("Status", value: "On")
                    Button("Turn Off Helper") { helper.uninstall() }
                case .needsApproval:
                    LabeledContent("Status", value: "Waiting for approval in System Settings")
                    Button("Open Login Items Settings") { SMAppService.openSystemSettingsLoginItems() }
                    Button("Check Again") { helper.refreshStatus() }
                case .notInstalled:
                    Button("Turn On Helper…") { helper.install() }
                case .unavailable(let reason):
                    Text(reason).foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { helper.refreshStatus() }
        .destructiveConfirm(
            "Delete all saved history?",
            isPresented: $confirmClear,
            confirmTitle: "Delete",
            message: "Saved performance history on this Mac will be removed.",
            action: { HistoryStore.shared.clearAll() }
        )
    }
}

private struct AISettings: View {
    @ObservedObject private var prefs = Preferences.shared
    @State private var found: [AIAgentKind: String] = [:]
    @State private var checking = true

    var body: some View {
        Form {
            Section {
                Toggle("Show Ask AI on every page (⌘J)", isOn: $prefs.aiEnabled)
                Text("Ask AI sends a text summary of the page you're on to an AI agent already installed on your Mac and shows its recommendations. It runs only when you ask, in read-only mode, in an empty folder, and Vigil never runs what it suggests.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Agent") {
                Picker("Use", selection: Binding(get: { prefs.aiAgentKind }, set: { prefs.aiAgentKind = $0 })) {
                    ForEach(AIAgentKind.allCases) { Text($0.title).tag($0) }
                }
                ForEach(AIAgentKind.allCases.filter { $0 != .custom }) { k in
                    LabeledContent(k.title) {
                        if checking {
                            ProgressView().controlSize(.small)
                        } else if let path = found[k] {
                            Label(path, systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Theme.Status.good.color).lineLimit(1).truncationMode(.head)
                        } else {
                            Text(k.installHint).foregroundStyle(.secondary).font(.caption)
                        }
                    }
                }
                Button("Look Again") { refresh(reset: true) }
            }
            if prefs.aiAgentKind == .ollama {
                Section("Ollama") {
                    TextField("Model", text: $prefs.aiOllamaModel, prompt: Text("llama3.2"))
                    Text("Runs entirely on this Mac. Use any model you've pulled; `ollama list` shows them.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if prefs.aiAgentKind == .custom {
                Section("Custom command") {
                    TextField("Command", text: $prefs.aiCustomCommand, prompt: Text("llm -m gpt-4o-mini"))
                        .font(.body.monospaced())
                    Text("Run with your login shell. Vigil writes the prompt to its standard input and shows what it prints.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L("Privacy")) {
                Toggle("Hide my user name, home folder and Mac name", isOn: $prefs.aiRedact)
                Text(prefs.aiAgentKind.staysOnMac
                     ? "Ollama keeps everything on this Mac."
                     : "\(prefs.aiAgentKind.title) sends the summary to its AI provider under your own account and that provider's data policy. Use Ollama to keep it on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { refresh(reset: false) }
    }

    private func refresh(reset: Bool) {
        checking = true
        DispatchQueue.global(qos: .userInitiated).async {
            if reset { AgentLocator.resetCache() }
            var out: [AIAgentKind: String] = [:]
            for k in AIAgentKind.allCases where k != .custom { out[k] = AgentLocator.path(for: k) }
            DispatchQueue.main.async { found = out; checking = false }
        }
    }
}

private struct PermissionsSettings: View {
    @State private var fullDisk = PermissionsSettings.hasFullDiskAccess()

    var body: some View {
        Form {
            row("Full Disk Access", granted: fullDisk,
                why: "Complete Disk space and Cleanup results, and other apps' storage.",
                pane: "Privacy_AllFiles")
            row("Bluetooth", granted: nil, why: "List, connect and scan for devices.", pane: "Privacy_Bluetooth")
            Button("Check Again") { fullDisk = Self.hasFullDiskAccess() }
        }
        .formStyle(.grouped)
    }

    private func row(_ title: String, granted: Bool?, why: String, pane: String) -> some View {
        HStack {
            Image(systemName: granted == true ? "checkmark.circle.fill" : granted == false ? "xmark.circle" : "questionmark.circle")
                .foregroundStyle(granted == true ? .green : granted == false ? .orange : .secondary)
            VStack(alignment: .leading) {
                Text(title)
                Text(why).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
            }
        }
    }

    /// Reading the TCC database only works with Full Disk Access.
    static func hasFullDiskAccess() -> Bool {
        let path = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        return FileManager.default.isReadableFile(atPath: path) && (try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)) != nil
    }
}

private struct LicenseSettings: View {
    @ObservedObject private var license = LicenseManager.shared
    @State private var key = ""
    @State private var confirmDeactivate = false

    var body: some View {
        Form {
            if !LicenseManager.seatLicensingEnabled {
                Text("Open-source build (MIT). All pages are unlocked.")
                    .foregroundStyle(.secondary)
                Text("Seat licensing is disabled in this repository. To ship a commercial build, compile with `-DVIGIL_COMMERCIAL` and configure `LicenseManager`.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
            switch license.state {
            case .licensed(let k, let last):
                LabeledContent("Key", value: String(k.prefix(5)) + "•••••" + String(k.suffix(4)))
                LabeledContent("Last checked", value: last.formatted(date: .abbreviated, time: .shortened))
                Button("Deactivate This Mac…") { confirmDeactivate = true }
            case .offlineGrace(let days):
                Text("Couldn't reach the license service. Vigil keeps working for \(days) more days.").foregroundStyle(.orange)
                Button("Check Now") { license.check() }
            case .trial(let days):
                Text("Trial: \(days) days left.")
                activateRow
            case .expired:
                Text("Trial ended. Enter a key to keep using every page.").foregroundStyle(.red)
                activateRow
            }
            if let e = license.lastError { Text(e).foregroundStyle(.red).font(.caption) }
            Text("Each license covers a set number of Macs. Deactivating frees the seat right away so you can activate another Mac.")
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .destructiveConfirm(
            "Deactivate this Mac?",
            isPresented: $confirmDeactivate,
            confirmTitle: "Deactivate",
            message: "The seat is freed immediately. Vigil returns to the locked state on this Mac.",
            action: { license.deactivate() }
        )
    }

    private var activateRow: some View {
        HStack {
            TextField("License key", text: $key).textFieldStyle(.roundedBorder)
            Button("Activate") { license.activate(key: key) }.disabled(key.isEmpty || license.busy)
        }
    }
}

private struct UpdateSettings: View {
    @ObservedObject private var updater = UpdateChecker.shared

    var body: some View {
        Form {
            Toggle("Check for updates automatically (at most once a day)", isOn: $updater.automaticChecks)
            HStack {
                Button(L("Check for updates")) { updater.check() }
                switch updater.status {
                case .checking: ProgressView().controlSize(.small)
                case .upToDate: Text("Vigil is up to date.").foregroundStyle(.secondary)
                case .failed(let msg): Text(msg).foregroundStyle(.red)
                default: EmptyView()
                }
            }
            if case .available(let release) = updater.status {
                Section("Version \(release.version) is available") {
                    ScrollView { Text(release.notes).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 120)
                    Button("Install Update") { updater.install(release) }
                    Text("The download is installed only after its signature is verified.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if updater.status == .downloading { ProgressView("Downloading and verifying…") }
            if updater.status == .readyToRelaunch { Button("Relaunch to Finish") { updater.relaunch() } }
        }
        .formStyle(.grouped)
    }
}
