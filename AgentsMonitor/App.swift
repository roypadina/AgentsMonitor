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
    private var commandLock: CommandLock?
    private var commandServer: CommandServer?
    private var commandRetry: Timer?

    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        let store = AppStore.shared
        commandLock = try? CommandLock(place: store.place)  // before bootstrap: a command sees "busy", not "closed"
        MonitorNotices.shared.start()
        if store.place.isMadeUp {
            store.bootstrap()
            startCommands(store)
            store.startPolling()
            return
        }
        let quietLaunch = GuideLauncher.launchedAtLogin  // guide: read while launching
        // Ran before: Welcome was shown, or accounts were saved (read before bootstrap and Welcome write them).
        let existingInstall = UserDefaults.standard.bool(forKey: "didShowWelcome")
            || UserDefaults.standard.object(forKey: "AgentsMonitor.accounts") != nil
            || UserDefaults(suiteName: "com.roy.claudemonitor")?.object(forKey: "ClaudeMonitor.accounts") != nil  // pre-rename builds
        store.onAlerts = { alerts, account in
            let allowed = alerts.filter(store.settings.allows)
            guard !allowed.isEmpty else { return }  // a silenced alert must not touch the support card
            SupportPrompt.shared.alerted(sent: Notifier.deliver(allowed, account: account))
        }
        store.bootstrap()
        startCommands(store)
        ClaudeSignInFlow().sweepLeftovers()
        LoginItem.ensureRegistered()
        _ = Updates.controller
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

    /// The app never depends on this: without the lock (an update's old copy is still closing, a command is looking) it runs on and tries again.
    @MainActor private func startCommands(_ store: AppStore) {
        if commandLock == nil { commandLock = try? CommandLock(place: store.place) }
        guard let commandLock else {
            commandRetry = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.startCommands(store) }
            }
            return
        }
        let engine = commandHandlers(store)
        store.startCommandState(lock: commandLock, content: engine.snapshot)
        do {
            commandServer = try CommandServer(lock: commandLock) { call in
                let answer = await engine.run(call)
                // The change is made and saved. This file only serves commands while the app is closed, and is written again after the next check.
                do { try await store.flushCommandState() }
                catch { NSLog("AgentsMonitor: couldn't save the command state") }
                return answer
            }
        } catch {
            NSLog("AgentsMonitor: couldn't start the command channel")
        }
    }

    /// What `agents-monitor` may read and change in this app. A made-up home has no switches of this Mac and no secrets.
    @MainActor private func commandHandlers(_ store: AppStore)
        -> (run: @Sendable (CommandCall) async -> CommandAnswer, snapshot: () -> Data?) {
        let place = store.place, home = place.userHome.path
        let host = StoreCommandHost(
            store: store, version: AboutInfo.version, home: home,
            settingsPath: place.isMadeUp ? nil : home + "/Library/Preferences/\(place.preferenceDomain).plist",
            appSwitch: { key in
                guard !place.isMadeUp else { return nil }
                switch key {
                case .openAtLogin: return LoginItem.status == .enabled
                case .usageData: return UsageData.endpoint().isEmpty ? nil : UsageData.enabled
                case .updateChecks, .updateInstall: return nil  // not in Settings on the Mac
                }
            },
            setAppSwitch: { key, on in
                switch key {
                case .openAtLogin: if !LoginItem.setEnabled(on) { throw CocoaError(.featureUnsupported) }
                case .usageData: UsageData.enabled = on
                case .updateChecks, .updateInstall: throw CocoaError(.featureUnsupported)
                }
            },
            secretPresence: { place.isMadeUp ? false : $0.livePresence() })
        return ({ call in await CommandEngine.answer(call, history: place.history, home: home, host: host) },
                { try? host.state().encode() })
    }

    /// A login being renewed or saved is finished first: cut short, it would be lost. A sign-in in the browser is stopped and cleaned up.
    /// Commands never hold up a quit or a logout: each change is one step on this thread, so none is half done here, and a client still
    /// waiting is told "busy".
    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        commandRetry?.invalidate()
        commandServer?.stopAccepting()
        AppStore.shared.stopPollingForQuit()
        let logins = AppStore.shared.credentialStore
        let ready = ClaudeSignInFlow.finishForQuit { await logins.finish() }
        Task.detached {  // off the main actor: see `onMainRunLoop`
            await ready.value
            onMainRunLoop {
                do { try AppStore.shared.finishCommandState() }
                catch { NSLog("AgentsMonitor: couldn't save the last command state") }
                NSApplication.shared.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    @MainActor func applicationWillTerminate(_ notification: Notification) {
        commandLock = nil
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
