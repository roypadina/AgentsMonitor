import ServiceManagement
import PadinaDesignSystem
import SwiftUI

/// First-launch welcome (MBX-18): why the app exists, where the icon is, how to get back in without
/// the icon (MBX-8) and the login item (MBX-17). Shown once from AppDelegate; "Welcome Guide…" in
/// Settings > About reopens it.
@MainActor
enum WelcomeWindow {
    private static var window: NSWindow?
    static var isShowing: Bool { window?.isVisible == true }  // the guide waits for it

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: WelcomeView(
                // Settings first, so closing Welcome doesn't flip the Dock icon off and on.
                onOpenSettings: { SettingsWindow.shared.show(); window?.close() },
                onDone: { window?.close() })))
            w.title = "Welcome"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
            // Release the window on close, as the Settings window does.
            Task { @MainActor in
                for await _ in NotificationCenter.default.notifications(named: NSWindow.willCloseNotification, object: w) { break }
                window = nil
            }
        }
        if let window {
            UsageData.holdUntilClosed(window)
            AccessoryWindows.shared.show(window)
        }
    }
}

struct WelcomeView: View {
    let onOpenSettings: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to Agents Monitor").font(PDType.sentence)
                    Text("Claude Code and Codex stop mid-task when a session or weekly limit runs out. Agents Monitor shows how much of each limit your accounts have used and warns you before that happens.")
                        .foregroundStyle(AppLook.theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
            }
            row("menubar.rectangle", "Agents Monitor lives in the menu bar.",
                "The dots and numbers show each account's usage. Click them for limit bars, reset times and graphs, and for Settings.")
            row("bell.badge", "It warns you before a limit runs out.",
                "At 80% and again at 95% (change both in Settings > Alerts): a notification, an on-screen toast with sound, or an ntfy push to your phone.")
            row("person.2", "Your accounts are found for you.",
                "Claude Code and Codex logins on this Mac are added automatically and read only to ask each provider for your usage. Add more, and Gemini, in Settings > Accounts.")
            row("questionmark.circle", "Icon missing?",
                "Open Agents Monitor again from Applications to get Settings, or check System Settings > Menu Bar.")
            PDGroup { LaunchAtLoginToggle() }
            UsageDataWelcomeToggle()
            SupportBox()
            HStack {
                Button("Open Settings", action: onOpenSettings).pdButton(tip: "Accounts, alerts and the look")
                Spacer()
                Button("Done", action: onDone).keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Close (↩)")
            }
        }
        .padding(24)
        .frame(width: 460)
        .background(AppLook.theme.window)
        .windowLook()
    }

    private func row(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            PDCircle(.news, icon: PDIcon(symbol))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PDType.title)
                Text(detail).foregroundStyle(AppLook.theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SupportBox: View {
    var body: some View {
        PDGroup {
            PDLine("Free and open source", caption: "If Agents Monitor saves you time, a coffee on Ko-fi keeps the next one coming.", strong: true) {
                Button("Support on Ko-fi ☕") { SupportPrompt.shared.openKofi() }.pdButton(tip: "Open ko-fi.com in the browser")
            }
        }
    }
}

/// The switch with one short line, for the Welcome window. The same in every app.
struct UsageDataWelcomeToggle: View {
    @AppStorage(UsageData.enabledKey) private var on = true

    var body: some View {
        if !UsageData.endpoint().isEmpty {
            PDGroup {
                PDToggle(
                    "Share anonymous usage data",
                    caption: "Once a day, with a random ID: app and macOS versions, settings, use counts and which of my other apps are installed. Change it later in Settings › General › Usage Data.",
                    isOn: Binding(get: { on }, set: { UsageData.enabled = $0 })
                )
            }
        }
    }
}

/// Settings > General and the welcome window (MBX-17): the only opt-in, status re-read on activation.
/// Goes through `LoginItem` so `registeredBundlePath` stays in step with the launch-time self-heal.
struct LaunchAtLoginToggle: View {
    @State private var status = LoginItem.status

    var body: some View {
        Group {
            PDToggle("Open at Login", caption: status == .notFound ? "Move Agents Monitor to Applications to open it at login." : "", isOn: Binding(
                get: { status == .enabled },
                set: { on in
                    LoginItem.setEnabled(on)
                    status = LoginItem.status
                }))
            if status == .requiresApproval {
                PDBlock { Button("Allow in Login Items…") { SMAppService.openSystemSettingsLoginItems() }.pdButton(small: true, tip: "Opens System Settings, where macOS asks for your OK") }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = LoginItem.status  // the user may change it in System Settings
        }
    }
}
