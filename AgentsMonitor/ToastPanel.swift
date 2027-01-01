import AgentsMonitorKit
import AppKit
import PadinaDesignSystem
import SwiftUI

/// Floating, non-activating toasts top-right that auto-dismiss, in one panel. One alert: its own pop-up in its style
/// (Settings › Alert Style), resolved at show time; a Capsule opens when pointed at or by its pin; a click closes it. Two or
/// more at once: one group block (`ToastGroup`) whose rows open on a click; it grows downward from a fixed top edge and
/// nothing else on screen moves. Pointing at the panel keeps every alert up (and holds a single ↔ block swap); they go
/// 2 s after the pointer leaves, or at their own time if later.
@MainActor
enum ToastPanel {
    private final class Item {
        let id = UUID()
        let alert: AgentsMonitorKit.Alert
        let style: PopupStyle
        let copy: AlertCopyAction?
        let notice: AlertNotice?
        let at: Date
        var generation = 0  // bumped by every schedule; a timer only fires if still current
        var deadline = Date()

        init(alert: AgentsMonitorKit.Alert, style: PopupStyle, copy: AlertCopyAction? = nil,
             notice: AlertNotice? = nil, at: Date = Date()) {
            self.alert = alert
            self.style = style
            self.copy = copy
            self.notice = notice
            self.at = at
        }
    }

    /// What the panel shows.
    enum Shown: Equatable {
        case single(UUID)
        case block
    }

    private static var items: [Item] = []          // oldest first
    private static var preview: Item?              // Settings' Preview: takes the panel alone; a real alert ends it
    private static var batch: [(item: Item, sound: Bool)] = []
    private(set) static var panel: PopupMovePanel?
    static var present: (NSPanel) -> Void = { $0.orderFrontRegardless() }
    static var visibleFrame: () -> NSRect? = { NSScreen.main?.visibleFrame }
    private static var historyRows: [AlertNotice] = []
    private static var move = PopupMove()
    private static var card = PopupMove.Card(width: PDNoticeStyle.width)
    private static var menuHovered = false
    private static var held: Bool { hovered || menuHovered || move.isDragging }
    private static var snoozed: [UUID: Task<Void, Never>] = [:]
    private static let screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                         object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { apply() }
    }
    private static var host: PDFirstMouseHostingView<AnyView>?
    /// Tooltips: the panel is never key, so the system shows none in it.
    private static let floats = PDFloatPanels()
    private static var showing: Shown?
    private static var hovered = false
    private static var pinned: UUID?               // a Capsule kept open by its pin
    private static let group: PopupGroupState = {
        let state = PopupGroupState()
        state.onChange = { Task { @MainActor in apply() } }  // a row opened or closed: re-measure
        return state
    }()
    private static let margin: CGFloat = 12

    @discardableResult
    static func show(_ alert: AgentsMonitorKit.Alert, style: PopupStyle? = nil, sound: Bool? = nil,
                     notice: AlertNotice? = nil) -> UUID {
        let store = AppStore.shared, settings = store.settings
        let binary = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/agents-monitor").path
        let at = Date()
        let item = Item(alert: alert, style: alert.style(style ?? settings.alertStyle(for: AlertCase(alert.level))),
                        copy: store.copyAlertPrompt(alert, at: at, binary: binary) == nil ? nil
                            : AlertCopyAction(prompt: store.copyAlertPrompt(alert, at: at, binary: binary),
                                              didCopy: { notice?.copied() }),
                        notice: notice, at: at)
        batch.append((item, sound ?? settings.soundEnabled))
        // Alerts from one refresh arrive in one turn of the run loop: they appear together, as one block.
        if batch.count == 1 { Task { @MainActor in flush() } }
        return item.id
    }

    /// Settings › Alert Style: a made-up alert in the chosen style. Never goes through Notifier, so no desktop
    /// notification and no ntfy push; replaces the previous preview and shows alone until it goes.
    static func showPreview(_ alertCase: AlertCase, style: PopupStyle, sound: Bool) {
        let critical = alertCase == .critical
        let sample = AgentsMonitorKit.Alert(accountId: UUID(), accountName: "Claude", key: "preview",
                                            title: critical ? "Claude — Week" : "Claude — Session",
                                            body: critical ? "95% used" : "80% used",
                                            level: critical ? .critical : .warning,
                                            gauge: AlertGauge(percent: critical ? 95 : 80, threshold: critical ? 95 : 80,
                                                              resetsAt: Date(timeIntervalSinceNow: critical ? 213_000 : 4_350)))
        let item = Item(alert: sample, style: sample.style(style))
        preview = item
        schedule(item, after: critical ? 8 : 4)
        if sound { play([item]) }
        AccessibilityNotification.Announcement("Alert. \(sample.popup.accessibilityLabel)").post()
        apply()
    }

    /// Settings changed (Alerts in a group): the panel follows.
    static func refresh() { apply() }

    private static func flush() {
        let new = batch
        batch = []
        guard !new.isEmpty else { return }
        preview = nil
        items += new.map(\.item)
        for (item, _) in new { schedule(item, after: item.alert.level == .critical ? 8 : 4) }
        let sounded = new.filter(\.sound).map(\.item)
        if !sounded.isEmpty { play(sounded) }
        let newest = new.last!.item.alert.popup.accessibilityLabel
        AccessibilityNotification.Announcement(items.count == 1 ? "Alert. \(newest)" : "\(items.count) alerts. \(newest)").post()
        apply()
    }

    private static func play(_ items: [Item]) {
        NSSound(named: items.contains { $0.alert.level == .critical } ? "Basso" : "Glass")?.play()
    }

    private static func schedule(_ item: Item, after seconds: Double) {
        item.generation += 1
        item.deadline = Date(timeIntervalSinceNow: seconds)
        let mine = item.generation
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard item.generation == mine, !held, pinned == nil else { return }  // pointed at or pinned: letting go reschedules it
            guard showing == .block else {
                item.notice?.finish(.timedOut)
                return dismiss(item)
            }
            // The block leaves as one, at its latest deadline: rows never drop out (and shift) on their own.
            guard !items.contains(where: { $0.deadline.timeIntervalSinceNow > 0.05 }) else { return }
            items.forEach {
                $0.generation += 1
                $0.notice?.finish(.timedOut)
            }
            items = []
            apply()
        }
    }

    private static var shownItems: [Item] { preview.map { [$0] } ?? items }

    /// What the panel shows: nothing, one alert alone or the block. Under the pointer (`held`) it never swaps between a
    /// single pop-up and the block, nor to another single one; it does once the pointer leaves.
    static func target(_ ids: [UUID], current: Shown?, held: Bool) -> Shown? {
        let wanted: Shown? = ids.count > 1 ? .block : ids.first.map(Shown.single)
        guard held, let current, wanted != nil else { return wanted }
        if case .single(let id) = current, !ids.contains(id) { return wanted }
        return current
    }

    /// Pointing at the panel keeps every alert up; 2 s after the pointer leaves they go (or at their own time if later).
    private static func hover(_ inside: Bool) {
        guard showing != nil else { return }  // a closed panel fading out: its view still reports
        hovered = inside
        if inside {
            if let panel { present(panel) }
        } else if !held {
            rearm()
            apply()  // a swap held under the pointer
        }
    }

    private static func togglePin(_ item: Item) {
        pinned = pinned == item.id ? nil : item.id
        if pinned == nil { rearm() }
        apply()
    }

    /// Every alert, also those behind a preview: their timers did not fire while pointed at. A lone pop-up goes 2 s
    /// after the pointer leaves, as before; in a group (or held back) each keeps at least its own time.
    private static func rearm() {
        for item in items + [preview].compactMap({ $0 }) {
            schedule(item, after: showing == .single(item.id) ? 2 : max(2, item.deadline.timeIntervalSinceNow))
        }
    }

    private static func dismiss(_ item: Item) {
        item.generation += 1
        items.removeAll { $0 === item }
        if preview === item { preview = nil }
        apply()
    }

    private static func userClosed(_ item: Item) {
        item.notice?.finish(.closed, who: .you)
        dismiss(item)
    }

    static func dismissRow(_ id: String) {
        if let item = items.first(where: { $0.id.uuidString == id }) { userClosed(item) }
    }

    // shortcut: reminders are in memory; an alert's normal dismissal never schedules one.
    static var currentAlertIDs: [UUID] { items.map(\.id) }

    static func snooze(_ id: UUID, for duration: TimeInterval) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let snoozedAt = Date()
        item.notice?.snooze(at: snoozedAt, for: duration)
        snoozed[item.id] = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            snoozed[item.id] = nil
            guard let alert = AppStore.shared.currentAlert(for: item.alert, since: snoozedAt) else {
                item.notice?.finish(.resolved, code: "over")
                return
            }
            show(alert, sound: false, notice: item.notice)
        }
        dismiss(item)
    }

    private static func apply() {
        _ = screens
        let shown = shownItems
        guard let visible = visibleFrame(), let target = target(shown.map(\.id), current: showing, held: held) else { return close() }
        if let open = group.expanded, !shown.contains(where: { $0.id.uuidString == open }) { group.expanded = nil }
        group.collapsed.formIntersection(shown.map(\.id.uuidString))
        if let id = pinned, target != .single(id) { pinned = nil; rearm() }
        group.always = AppStore.shared.settings.groupAlwaysExpanded
        let isNew = panel == nil
        let panel = self.panel ?? makePanel()
        let host = self.host!
        let fallback: NSRect
        let visibleItems: [Item]
        switch target {
        case .single(let id):
            let item = shown.first { $0.id == id }!
            visibleItems = [item]
            let toast = ToastContent(alert: item.alert, style: item.style, pinned: pinned == id, onHover: { hover($0) },
                                     onClick: { userClosed(item) }, onPin: { togglePin(item) },
                                     onSnooze: preview == nil ? { snooze(item.id, for: $0) } : nil, copy: item.copy)
            host.rootView = root(toast.inPanel())
            panel.hasShadow = item.style.inset == 0  // the package's cards draw their own shadow inside the transparent inset
            card = PopupMove.Card(width: PDNoticeStyle.width, leftInset: item.style.inset)
            fallback = singleFrame(item.style, size: toast.panelSize, visible: visible)
        case .block:
            let alerts = shown.map { (id: $0.id.uuidString, alert: $0.alert) }
            let copies = Dictionary(uniqueKeysWithValues: shown.compactMap { item in item.copy.map { (item.id.uuidString, $0) } })
            func view(_ n: Int) -> ToastGroup {
                ToastGroup(alerts: alerts, state: group, shown: n, onDismiss: dismissRow,
                           onHover: { hover($0) }, onSnooze: { id, duration in
                    if let item = items.first(where: { $0.id.uuidString == id }) { snooze(item.id, for: duration) }
                }, copies: copies)
            }
            let heights = (1...max(1, min(alerts.count, PopupGroupLayout.maxRows))).map {
                NSHostingView(rootView: view($0).fontDesign(.rounded)).fittingSize.height
            }
            card = PopupMove.Card(width: PopupGroupLayout.width)
            let room = move.roomBelow(visible.height - 2 * margin, card: card, bottomMargin: margin)
            let n = PopupGroupLayout.shown(alerts.count, room: room) { heights[$0 - 1] }
            visibleItems = shown  // also the rows behind "+N more": the group announces them, and Dismiss All closes them
            // Top-aligned: while the panel animates to a new height the card stays put under the menu bar.
            host.rootView = root(view(n).frame(maxHeight: .infinity, alignment: .top))
            panel.hasShadow = true
            fallback = PopupGroupLayout.frame(height: heights[n - 1], in: visible, margin: margin)
        }
        let frame = move.placed(fallback, card: card)
        let swapped = showing != nil && showing != target
        if swapped, hovered {  // the pointed-at pop-up went (a click): the new content may not be under the pointer
            hovered = false
            rearm()
        }
        showing = target

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if isNew {
            panel.alphaValue = 0
            panel.setFrame(reduceMotion ? frame : frame.offsetBy(dx: frame.width + margin, dy: 0), display: false)
            present(panel)
        }
        recordVisible(visibleItems)
        guard isNew || panel.frame != frame else { return }
        if swapped, !isNew {  // new content at its own size: animating the frame would recentre it on the way
            move.setFrame(frame, on: panel)
            return panel.invalidateShadow()
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = isNew ? (reduceMotion ? 0.12 : 0.25) : (reduceMotion ? 0 : 0.2)
            move.setFrame(frame, on: panel, animated: true)
            panel.animator().alphaValue = 1
        }, completionHandler: { panel.invalidateShadow() })
    }

    private static func recordVisible(_ visible: [Item]) {
        let rows = visible.compactMap(\.notice)
        if !historyRows.isEmpty {
            let ids = Set(rows.map(\.id))
            for row in historyRows where !ids.contains(row.id) { row.hide() }
        }
        historyRows = rows
        for item in visible { item.notice?.show(alert: item.alert, at: item.at, copy: item.copy) }
    }

    private static func root(_ view: some View) -> AnyView { AnyView(view.fontDesign(.rounded).environment(\.pdFloats, floats.floats)) }

    /// One pop-up alone: top-right, the card's own edge `margin` from the screen's.
    static func singleFrame(_ style: PopupStyle, size: CGSize, visible: NSRect) -> NSRect {
        NSRect(x: visible.maxX - margin + style.inset - size.width, y: visible.maxY - margin - size.height,
                    width: size.width, height: size.height)
    }

    private static func makePanel() -> PopupMovePanel {
        let panel = PopupMovePanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        let host = PDFirstMouseHostingView(rootView: AnyView(EmptyView()))
        host.sizingOptions = []  // the panel's frame is set here, never by the content
        panel.contentView = host
        panel.popupMove = move
        move.attach(to: panel, card: { _ in card }, onDragChange: { dragging in
            if !dragging, !held { rearm() }
            if !dragging { Task { @MainActor in apply() } }
        })
        floats.attach(panel) { inside in
            menuHovered = inside
            if !held { rearm(); apply() }
        }
        self.panel = panel
        self.host = host
        return panel
    }

    private static func close() {
        recordVisible([])
        showing = nil
        hovered = false
        pinned = nil
        group.expanded = nil
        group.collapsed = []
        guard let panel else { return }
        self.panel = nil
        menuHovered = false
        floats.detach(panel)
        move.detach()
        move = PopupMove()
        panel.ignoresMouseEvents = true
        host = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.contentView = nil  // breaks the item ↔ view callback cycle
            panel.close()
        })
    }
}
