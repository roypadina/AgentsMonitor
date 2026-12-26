import AppKit
import OSLog
import PadinaDesignSystem
import SwiftUI

/// Real windows from a menu-bar-only app (MBX-15): Dock icon and menu bar while one is open, back to
/// `.accessory` when the last one closes. Toast panels can't become main, so they don't count.
@MainActor
final class AccessoryWindows: NSObject, NSWindowDelegate {
    static let shared = AccessoryWindows()
    static let log = Logger(subsystem: "com.roy.agentsmonitor", category: "activation")

    func show(_ window: NSWindow) {
        window.delegate = self
        StatusMenu.closePopover()  // the popover never stays open behind a window we open
        NSApp.setActivationPolicy(.regular)
        // Forceful: a user action, and on macOS 14+ the front app can refuse the activate() request (window opens behind).
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        keepFront(window)
    }

    /// shortcut: ~0.5 s after the .accessory → .regular switch macOS hands activation back to the previous app (traced:
    /// Settings behind Ghostex, no click). Take it back once, within 1.5 s of the show, and only if there was no click or key
    /// press anywhere since (asked of the window server when activation goes, so no event monitor can lose the race: a click in
    /// Edge stole focus back, traced); drop when macOS stops. nil = Sparkle's update window.
    func keepFront(_ window: NSWindow?) {
        let shown = Date()
        var done = false
        let observer = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let elapsed = Date().timeIntervalSince(shown)
                let input = [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
                    .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
                guard !done, elapsed < 1.5, input > elapsed, NSApp.activationPolicy() == .regular, window?.isVisible ?? true else { return }
                done = true
                Self.log.notice("keepFront: took activation back from \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-", privacy: .public) \(Int(elapsed * 1000)) ms after showing \(window?.title ?? "the update window", privacy: .public)")
                NSApp.activate(ignoringOtherApps: true)
                window?.makeKeyAndOrderFront(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NotificationCenter.default.removeObserver(observer) }
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        let others = NSApp.windows.contains { $0 !== closing && $0.isVisible && $0.canBecomeMain }
        if !others { NSApp.setActivationPolicy(.accessory) }
    }
}

/// Own Settings window (MBX-16): `SettingsLink`/`openSettings` are unreliable in a menu-bar-only app, and
/// AppKit code (Welcome, reopen, the empty popover) cannot call them at all.
@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()
    /// Beside the sidebar: what a page has for itself (renders draw the pages alone).
    static let paneWidth: CGFloat = 583
    private var window: NSWindow?

    func owns(_ other: NSWindow?) -> Bool { other != nil && other === window }

    /// `tab`: the page to open on, by name (the More page's Settings… opens "OpenRouter").
    func show(tab: String? = nil) {
        if let tab { UserDefaults.standard.set(tab, forKey: SettingsRoot.pageKey) }  // an open window follows it
        if window == nil {
            UsageData.count("settingsOpened")
            let w = PDSettingsWindow.make(SettingsRoot(), autosave: "SettingsWindow")
            window = w
            // Release the window on close: a kept-alive one keeps the pages (and their refreshes) alive.
            // Frame autosave and `settingsTab` restore the size and the page on the next open.
            Task { @MainActor [weak self] in
                for await _ in NotificationCenter.default.notifications(named: NSWindow.willCloseNotification, object: w) { break }
                self?.window = nil
            }
        }
        if let window { AccessoryWindows.shared.show(window) }
    }
}

/// The pages; the last one is remembered for the next open (SET-3).
struct SettingsRoot: View {
    static let pageKey = "settingsTab"
    @AppStorage(pageKey) private var page = "Accounts"

    var body: some View {
        PDSettings([
            PDSettingsPage("Accounts", symbol: "person.2") { AccountsTab() },
            PDSettingsPage("OpenRouter", symbol: "arrow.triangle.branch") { OpenRouterTab() },
            PDSettingsPage("Anthropic API", symbol: "dollarsign.circle") { AnthropicTab() },
            PDSettingsPage("API Keys", symbol: "key") { APIKeysTab() },
            PDSettingsPage("Alerts", symbol: "bell") { AlertsTab() },
            PDSettingsPage("Alert Style", symbol: "rectangle.stack") { AlertStyleTab() },
            PDSettingsPage("Appearance", symbol: "paintbrush") { AppearanceTab() },
            PDSettingsPage("General", symbol: "gearshape") { GeneralTab() },
            PDSettingsPage("About", symbol: "info.circle") { AboutTab() },
        ], selection: $page)
        .environment(\.pdTheme, AppLook.theme)
    }
}
