import AppKit
import AgentsMonitorKit

/// Right-click / control-click menu on the menu-bar icon. SwiftUI's MenuBarExtra has no hook for it,
/// so a local event monitor catches the click on the status-bar window, swallows it and pops an NSMenu.
/// Left-click still opens the popover.
@MainActor final class StatusMenu: NSObject {
    static let shared = StatusMenu()
    private var monitor: Any?

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control),
                  let window = event.window, let view = window.contentView,
                  String(describing: type(of: window)).contains("NSStatusBarWindow") else { return event }
            NSMenu.popUpContextMenu(self?.menu() ?? NSMenu(), with: event, for: view)
            return nil
        }
        // The popover closes itself on any click outside it (a click in another of our windows; a click in another app
        // or switching apps is the resign-active below) and whenever a window of ours opens (AccessoryWindows.show).
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            if let w = event.window, w.canBecomeMain, w !== SupportPrompt.shared.popover { Self.closePopover() }
            return event
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.closePopover() }
        }
    }

    /// Closes the popover if it is open. MenuBarExtra has no close API: on macOS 27 cancel the status item's expanded
    /// interface session (AppKit SPI, every selector checked first); up to macOS 26 a click on the status button toggles it.
    static func closePopover() {
        guard SupportPrompt.shared.popover?.isVisible == true else { return }
        let key = NSSelectorFromString("statusItem")
        let item = NSApp.windows.lazy
            .filter { String(describing: type(of: $0)).contains("NSStatusBarWindow") && $0.responds(to: key) }
            .compactMap { $0.value(forKey: "statusItem") as? NSStatusItem }
            .first { $0.isVisible }
        let current = NSSelectorFromString("expandedInterfaceSession"), cancel = NSSelectorFromString("cancel")
        if let item, item.responds(to: current), let session = item.perform(current)?.takeUnretainedValue() as? NSObject, session.responds(to: cancel) {
            session.perform(cancel)
        } else if let button = item?.button, button.action != nil {
            button.performClick(nil)
        } else {
            SupportPrompt.shared.popover?.close()
        }
    }

    /// Built fresh on every click so the update item is current.
    func menu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        @discardableResult func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            m.addItem(i)
            return i
        }
        if SupportPrompt.shared.showing {  // the receipt card is mouse-only; same three answers here
            m.addItem(.sectionHeader(title: "Support Agents Monitor"))
            for (tag, title) in ["Tip a Coffee on Ko-fi ☕", "Ask Me in 2 Weeks", "Don't Ask Again"].enumerated() {
                item(title, #selector(answerSupport(_:))).tag = tag  // index into supportAnswers
            }
            m.addItem(.separator())
        }
        if SupportPrompt.shared.feedbackShowing {  // the feedback card is mouse-only too; same four answers here
            m.addItem(.sectionHeader(title: "Feedback for Agents Monitor"))
            for (tag, title) in ["Report a Bug…", "Request a Feature…", "Not Now", "Don't Ask Again"].enumerated() {
                item(title, #selector(answerFeedback(_:))).tag = tag  // index into feedbackAnswers
            }
            m.addItem(.separator())
        }
        item(Updates.menuTitle, #selector(update)).isEnabled = Updates.notice.canCheck
        m.addItem(.separator())
        item("Notification History", #selector(notificationHistory), key: "y")
        item("Settings…", #selector(settings), key: ",")
        item("About Agents Monitor", #selector(about))
        item(FeedbackKind.bug.menuTitle, #selector(reportBug)).keyEquivalentModifierMask = []  // no modifier, so ⌥ swaps in the alternate below
        let feedbackPreview = item("Show Feedback Prompt Now", #selector(previewFeedback))  // hold ⌥; never recorded
        feedbackPreview.keyEquivalentModifierMask = .option
        feedbackPreview.isAlternate = true
        item(FeedbackKind.feature.menuTitle, #selector(requestFeature))
        item("Support on Ko-fi ☕", #selector(kofi)).keyEquivalentModifierMask = []  // no modifier, so ⌥ swaps in the alternate below
        let preview = item("Show Support Prompt Now", #selector(previewSupport))  // hold ⌥; never recorded
        preview.keyEquivalentModifierMask = .option
        preview.isAlternate = true
        item("Agents Monitor Guide", #selector(guide)).keyEquivalentModifierMask = []
        let allNews = item("Show All What's New Pages", #selector(allNews))  // hold ⌥: unreleased pages too, for review
        allNews.keyEquivalentModifierMask = .option
        allNews.isAlternate = true
        if GuideLauncher.hasNews {
            let news = item("What's New in Agents Monitor", #selector(news))
            if GuideLauncher.hasPendingNews { news.badge = NSMenuItemBadge(string: "New") }  // after a login launch
        }
        m.addItem(.separator())
        item("Quit Agents Monitor", #selector(quit), key: "q")
        return m
    }

    @objc private func update() { Updates.installOrCheck() }
    @objc private func notificationHistory() { MonitorNotices.shared.show() }
    @objc private func settings() { SettingsWindow.shared.show() }
    @objc private func about() { AboutInfo.showWindow() }
    @objc private func kofi() { SupportPrompt.shared.openKofi() }
    @objc private func previewSupport() { SupportPrompt.shared.present(record: false) }
    @objc private func guide() { GuideWindow.showTour() }
    @objc private func news() { GuideWindow.showNews() }
    @objc private func allNews() { GuideWindow.showAllNews() }
    private static let supportAnswers: [SupportPromptState.Answer] = [.support, .snooze, .never]
    @objc private func answerSupport(_ sender: NSMenuItem) { SupportPrompt.shared.answerFromMenu(Self.supportAnswers[sender.tag]) }
    @objc private func reportBug() { FeedbackWindow.show(.bug) }
    @objc private func requestFeature() { FeedbackWindow.show(.feature) }
    @objc private func previewFeedback() { SupportPrompt.shared.presentFeedback(record: false) }
    private static let feedbackAnswers: [FeedbackPromptState.Answer] = [.report(.bug), .report(.feature), .notNow, .never]
    @objc private func answerFeedback(_ sender: NSMenuItem) { FeedbackCardPanel.answer(Self.feedbackAnswers[sender.tag]) }
    @objc private func quit() { NSApp.terminate(nil) }
}
