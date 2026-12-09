import AppKit
import SwiftUI
import AgentsMonitorKit

/// Floating, non-activating toast that slides in from the top-right and auto-dismisses.
/// Multiple toasts stack vertically; dismissing one closes the gap for the ones below it.
/// Its style (Hairline, Capsule, Island) is resolved once, at show time, from Settings › Alert Style.
@MainActor
enum ToastPanel {
    private final class Entry {
        let panel: NSPanel
        let style: PopupStyle
        let key: String?
        var generation = 0  // bumped by every hover and dismiss timer; a timer only fires if still current

        init(panel: NSPanel, style: PopupStyle, key: String?) {
            self.panel = panel
            self.style = style
            self.key = key
        }
    }

    private static var active: [Entry] = []
    private static let gap: CGFloat = 8
    private static let margin: CGFloat = 12

    static func show(_ alert: AgentsMonitorKit.Alert, style: PopupStyle? = nil, sound: Bool? = nil, key: String? = nil) {
        guard let screen = NSScreen.main else { return }
        let settings = AppStore.shared.settings
        let style = alert.style(style ?? settings.alertStyle(for: AlertCase(alert.level)))
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: style.panelSize()),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hasShadow = style.inset == 0  // compact styles draw their own shadow inside the transparent inset
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        let entry = Entry(panel: panel, style: style, key: key)
        panel.contentView = NSHostingView(rootView: ToastContent(
            alert: alert, style: style,
            onHover: { hover(entry, inside: $0) },
            onClick: { dismiss(entry) }
        ).inPanel())

        active.append(entry)
        let endFrame = frames(screen: screen)[active.count - 1]
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(reduceMotion ? endFrame : endFrame.offsetBy(dx: style.expanded.width + margin, dy: 0), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduceMotion ? 0.12 : 0.25
            panel.animator().setFrame(endFrame, display: true)
            panel.animator().alphaValue = 1
        }

        if sound ?? settings.soundEnabled {
            NSSound(named: alert.level == .critical ? "Basso" : "Glass")?.play()
        }
        AccessibilityNotification.Announcement("Alert. \(alert.popup.accessibilityLabel)").post()
        schedule(entry, after: alert.level == .critical ? 8 : 4)
    }

    /// Settings › Alert Style: a made-up alert in the chosen style. Never goes through Notifier, so no
    /// desktop notification and no ntfy push; replaces the previous preview.
    static func showPreview(_ alertCase: AlertCase, style: PopupStyle, sound: Bool) {
        for entry in active where entry.key == "preview" { dismiss(entry) }
        let critical = alertCase == .critical
        let sample = AgentsMonitorKit.Alert(accountId: UUID(), accountName: "Claude", key: "preview",
                                            title: critical ? "Claude — Week" : "Claude — Session",
                                            body: critical ? "95% used" : "80% used",
                                            level: critical ? .critical : .warning,
                                            gauge: AlertGauge(percent: critical ? 95 : 80, threshold: critical ? 95 : 80,
                                                              resetsAt: Date(timeIntervalSinceNow: critical ? 213_000 : 4_350)))
        show(sample, style: style, sound: sound, key: "preview")
    }

    private static func schedule(_ entry: Entry, after seconds: Double) {
        entry.generation += 1
        let mine = entry.generation
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if entry.generation == mine { dismiss(entry) }
        }
    }

    /// Pointing at a toast keeps it up (and in front: an opened Capsule overlaps the toast below);
    /// it goes 2 s after the pointer leaves.
    private static func hover(_ entry: Entry, inside: Bool) {
        if inside {
            entry.generation += 1
            entry.panel.orderFrontRegardless()
        } else {
            schedule(entry, after: 2)
        }
    }

    private static func dismiss(_ entry: Entry) {
        guard let idx = active.firstIndex(where: { $0 === entry }) else { return }
        active.remove(at: idx)
        entry.generation += 1
        let panel = entry.panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.contentView = nil  // breaks the entry ↔ view callback cycle
            panel.close()
        })
        reflow()
    }

    private static func reflow() {
        guard let screen = NSScreen.main else { return }
        for (entry, target) in zip(active, frames(screen: screen)) {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                entry.panel.animator().setFrame(target, display: true)
            }
        }
    }

    /// Top-right, top-down; each toast reserves its collapsed height. An Island hugs the menu bar (and notch)
    /// only when it is first.
    private static func frames(screen: NSScreen) -> [NSRect] {
        guard let first = active.first else { return [] }
        let top = first.style == .island
            ? min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
            : screen.visibleFrame.maxY - margin
        let heights = active.map { ($0.style.collapsed ?? $0.style.expanded).height }
        return zip(active, offsets(heights, gap: gap)).map { entry, offset in
            let size = entry.style.panelSize()
            return NSRect(x: screen.visibleFrame.maxX - margin - entry.style.expanded.width - entry.style.inset,
                          y: top - offset - size.height, width: size.width, height: size.height)
        }
    }

    /// Distance from the stack top for each toast: a running sum of the heights above it plus gaps.
    static func offsets(_ heights: [CGFloat], gap: CGFloat) -> [CGFloat] {
        var next: CGFloat = 0
        return heights.map { height in
            defer { next += height + gap }
            return next
        }
    }
}
