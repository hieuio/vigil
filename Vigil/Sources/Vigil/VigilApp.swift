import AppKit
import SwiftUI

@main
struct VigilApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var monitor = SystemMonitor()
    @AppStorage("appearance") private var appearance = Appearance.system
    /// Bound directly — `$prefs.showMenuBarItem` fed MenuBarExtra writes back into
    /// Preferences.objectWillChange and froze the UI in an update loop.
    @AppStorage("showMenuBarItem") private var showMenuBarItem = true
    @ObservedObject private var prefs = Preferences.shared
    @ObservedObject private var loc = Localizer.shared

    var body: some Scene {
        Window("Vigil", id: "main") {
            ContentView()
                .environmentObject(monitor)
                .environment(\.systemMonitorRef, monitor)
                .preferredColorScheme(appearance.colorScheme)
                .tint(prefs.accent ?? Theme.brand)
                .frame(minWidth: 980, minHeight: 620)
                .onAppear { monitor.start() }
        }
        .commands {
            CommandGroup(after: .sidebar) {
                // Every page, including hidden ones, in sidebar order: ⌘1, ⌘2, …
                ForEach(Array(prefs.pageOrder.enumerated()), id: \.element) { index, page in
                    Button(page.title) { Navigator.shared.page = page }
                        .keyboardShortcut(index < 9 ? KeyEquivalent(Character("\(index + 1)")) : "0",
                                          modifiers: index < 9 ? .command : [.command, .shift])
                }
                Divider()
                Button("Quick Search") { Navigator.shared.showQuickSearch = true }
            }
            CommandGroup(after: .appInfo) {
                Button(L("Check for updates") + "…") { UpdateChecker.shared.check() }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(monitor)
                .preferredColorScheme(appearance.colorScheme)
                .tint(prefs.accent ?? Theme.brand)
        }

        MenuBarExtra(isInserted: $showMenuBarItem) {
            MenuBarPanel()
                .environmentObject(monitor)
                .preferredColorScheme(appearance.colorScheme)
                .tint(prefs.accent ?? Theme.brand)
        } label: {
            MenuBarLabel()
                .environmentObject(monitor)
                .onAppear { monitor.start() }
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var dailyTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare SwiftPM executable rather than an .app bundle.
        let showDock = UserDefaults.standard.object(forKey: "showDockIcon") as? Bool ?? true
        NSApp.setActivationPolicy(showDock ? .regular : .accessory)
        NSApp.activate(ignoringOtherApps: true)

        if Preferences.shared.hotKeyEnabled { GlobalHotKey.shared.register() }
        HelperClient.shared.refreshStatus()
        // App catalog walks every .app (including sizes) — load lazily from Apps / Cleanup / search.

        LicenseManager.shared.check()
        UpdateChecker.shared.checkIfDue()
        // Hourly tick; each check only does work if a day has passed.
        dailyTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            UpdateChecker.shared.checkIfDue()
            LicenseManager.shared.check()
            HistoryStore.shared.prune()
        }
    }

    /// Closing the window keeps sampling (for history) unless the user turned that off.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !Preferences.shared.runInBackground
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil) }
        return true
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
