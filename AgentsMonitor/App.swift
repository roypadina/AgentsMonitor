import SwiftUI
import UserNotifications
import AgentsMonitorKit

@main
struct AgentsMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            PopoverView()
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
        .commands {  // App menu while a window is open (policy .regular)
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Updates.check() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { SettingsWindow.shared.show() }.keyboardShortcut(",")
            }
        }
    }
}

/// The menu bar label. SwiftUI renders it as a template image — `.foregroundStyle` on the
/// text/icon is silently dropped, so this stays plain text + a neutral SF Symbol. Severity
/// color lives in the popover and toast instead.
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let quietLaunch = GuideLauncher.launchedAtLogin  // guide: read while launching
        // Ran before: Welcome was shown, or accounts were saved (read before bootstrap and Welcome write them).
        let existingInstall = UserDefaults.standard.bool(forKey: "didShowWelcome")
            || UserDefaults.standard.object(forKey: "AgentsMonitor.accounts") != nil
            || UserDefaults(suiteName: "com.roy.claudemonitor")?.object(forKey: "ClaudeMonitor.accounts") != nil  // pre-rename builds
        let store = AppStore.shared
        store.onAlerts = { alerts, account in
            let allowed = alerts.filter(store.settings.allows)
            guard !allowed.isEmpty else { return }  // a silenced alert must not touch the support card
            SupportPrompt.shared.alerted(sent: Notifier.deliver(allowed, account: account))
        }
        store.bootstrap()
        LoginItem.ensureRegistered()
        _ = Updates.controller  // starts the daily update check
        StatusMenu.shared.install()
        SupportPrompt.shared.start()
        startFeedback()

        // First launch only (MBX-18). Existing users see it once after the update.
        if !UserDefaults.standard.bool(forKey: "didShowWelcome") {
            UserDefaults.standard.set(true, forKey: "didShowWelcome")
            WelcomeWindow.show()
        }
        GuideLauncher.start(existingInstall: existingInstall, quietLaunch: quietLaunch)  // waits for Welcome

        // Notification authorization must be requested no earlier than this callback.
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error {
                NSLog("AgentsMonitor: notification authorization error: \(error)")
            }
        }

        store.startPolling()
    }

    /// Bug reports / feature requests and the daily usage report. Both need the relay URL a release build carries in Info.plist;
    /// a source build has none, so reports open GitHub in the browser and nothing is sent.
    @MainActor private func startFeedback() {
        FeedbackWindow.app = FeedbackApp(
            name: "Agents Monitor", slug: "agentsmonitor", repo: "roypadina/AgentsMonitor",
            diagnostics: {
                let accounts = AppStore.shared.accounts
                return ["Accounts: \(accounts.filter { $0.provider == .claude }.count) Claude, \(accounts.filter { $0.provider == .codex }.count) OpenAI, \(accounts.filter { $0.provider == .gemini }.count) Gemini",
                        "Alerts: \(AppStore.shared.settings.alertsEnabled ? "on" : "off")"]
            },
            present: { AccessoryWindows.shared.show($0) },
            supporterNote: "Tipped on Ko-fi? Add your Ko-fi name and your request goes to the front of my queue.",
            onBugSent: { SupportPrompt.shared.recordBugSent() })
        UsageData.slug = "agentsmonitor"
        UsageData.endpoint = { FeedbackWindow.app.endpoint }
        UsageData.start()
        let send = { UsageData.sendIfDue(installDate: SupportPrompt.installDate, settings: UsageData.usageSettings()) }
        send()
        Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in MainActor.assumeIsolated { send() } }
    }

    /// A login being renewed is saved first: cut short, it would be lost. At most 10 seconds.
    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppStore.shared.stopPolling()
        let logins = AppStore.shared.credentialStore
        // Off the main actor, and back through the run loop: called from a menu or a button, AppKit waits here inside a main-queue block,
        // and nothing else on that queue runs until the answer.
        let answer = { @Sendable in
            RunLoop.main.perform(inModes: [.common, .modalPanel]) { NSApplication.shared.reply(toApplicationShouldTerminate: true) }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        Task.detached { await logins.finish(); answer() }
        Task.detached { try? await Task.sleep(nanoseconds: 10_000_000_000); answer() }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening Agents Monitor again (Finder, Raycast) shows Settings: the way in when the icon is hidden (MBX-8).
    @MainActor func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { SettingsWindow.shared.show() }
        GuideLauncher.userOpenedApp()  // opens what a login launch held back
        return true
    }

    /// Without this, banners are suppressed while the app is frontmost (e.g. Settings open).
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                 willPresent notification: UNNotification,
                                 withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
