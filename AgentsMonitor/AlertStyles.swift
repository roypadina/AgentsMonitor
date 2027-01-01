import AgentsMonitorKit
import PadinaDesignSystem
import SwiftUI

/// Symbol + word for each level: the state never rests on colour alone.
extension AlertLevel {
    var symbol: String { self == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill" }
    var word: String { self == .critical ? "Critical" : "Warning" }
    /// The design system's colour for it: coral, amber.
    var role: PDRole { self == .critical ? .fix : .turn }
}

extension AlertCase {
    /// The default for everyone who hasn't chosen: a Meter, which shows the numbers behind the alert.
    var defaultStyle: PopupStyle { .meter }
}

/// Settings › Alert Style. The Kit stores raw strings; an unknown style (e.g. "classic") falls back to the default.
extension AgentsMonitorKit.Settings {
    func alertStyle(for c: AlertCase) -> PopupStyle {
        alertStyles[c.rawValue].flatMap(PopupStyle.init(rawValue:)) ?? c.defaultStyle
    }

    mutating func setAlertStyle(_ style: PopupStyle, for c: AlertCase) {
        alertStyles[c.rawValue] = style.rawValue
    }
}

extension AgentsMonitorKit.Alert {
    /// The one style resolver: the chosen style, except that a Meter with no numbers to draw falls back to the
    /// level's base style (warning → Capsule, critical → Hairline).
    func style(_ chosen: PopupStyle) -> PopupStyle {
        guard chosen == .meter, gauge == nil else { return chosen }
        return level == .critical ? .hairline : .capsule
    }

    private var isSpend: Bool { key == "spendBurst" }

    var popup: PopupContent {
        var content = PopupContent(title: title, meta: body, word: isSpend ? "Paid usage" : level.word,
                                   symbol: isSpend ? "creditcard.fill" : level.symbol, role: level.role)
        if let gauge {
            let money = gauge.value != nil && gauge.limit != nil
            content.gauge = PopupGauge(fraction: Double(gauge.percent) / 100,
                                       value: gauge.value ?? "\(gauge.percent)",
                                       unit: money ? " of \(gauge.limit!)" : "%",
                                       tick: gauge.threshold.map { Double($0) / 100 },
                                       tickLabel: gauge.threshold.map { "\($0)%" },
                                       end: money ? "cap" : "limit",
                                       note: gauge.note ?? gauge.resetsAt.map(Self.resetNote),
                                       noteSymbol: gauge.note != nil ? "arrow.up.circle" : "clock")
        }
        return content
    }

    /// "Resets 14:30 · in 1h 12m", or "Resets Mon 09:00 · in 2d 11h" past a day.
    static func resetNote(_ date: Date) -> String {
        let now = Date()
        let seconds = Int(date.timeIntervalSince(now))
        return seconds < 86_400
            ? "Resets \(date.formatted(date: .omitted, time: .shortened)) · in \(shortCountdown(to: date, now: now))"
            : "Resets \(date.formatted(.dateTime.weekday(.abbreviated).hour().minute())) · in \(seconds / 86_400)d \(seconds % 86_400 / 3600)h"
    }
}

/// One alert toast in its shape: a Meter drawn here, or one of the design system's notifications. A click closes it, pointing at
/// it keeps it on screen and opens a Capsule; a Capsule's pin keeps it open.
struct ToastContent: View {
    let alert: AgentsMonitorKit.Alert
    var style: PopupStyle? = nil          // nil = the level's default (guide pictures, demo: never the user's settings)
    var forceExpanded = false             // renders only
    var pinned = false
    var onHover: (Bool) -> Void = { _ in }
    var onClick: () -> Void = {}
    var onPin: () -> Void = {}
    var onSnooze: ((TimeInterval) -> Void)?
    var copy: AlertCopyAction?

    var resolved: PopupStyle { alert.style(style ?? AlertCase(alert.level).defaultStyle) }

    var body: some View {
        let content = alert.popup
        if let notice = resolved.notice {
            let noticeContent = content.noticeWithActions(onSnooze, copy: copy)
            PDNoticeView(noticeContent, style: notice, pinned: pinned, forceExpanded: forceExpanded, onTap: onClick, onDismiss: onClick,
                         onPin: onPin, onHover: onHover)
        } else if let gauge = content.gauge {  // `Alert.style` never answers Meter without one
            MeterCard(content: content, gauge: gauge, onHover: onHover, onClick: onClick, onSnooze: onSnooze, copy: copy)
        }
    }

    /// Its window's size: a Meter's is as high as its title needs.
    var panelSize: CGSize {
        guard resolved == .meter else { return resolved.panelSize }
        return CGSize(width: PopupStyle.meterSize.width, height: NSHostingView(rootView: body.fontDesign(.rounded)).fittingSize.height)
    }
    /// In its window's frame: top-aligned.
    func inPanel() -> some View { frame(width: panelSize.width, height: panelSize.height, alignment: .top) }
    /// For pictures: the card alone, without the transparent edge around it.
    func inStack() -> some View { padding(.horizontal, -resolved.inset).fixedSize(horizontal: false, vertical: true) }
}

/// Two or more alerts at once, as one group block (`PopupGroupView`): "N alerts", a row per alert, newest first, the
/// Meter bar inline when an alert has numbers. A critical row starts open; the others open on a click (Settings ›
/// Alert Style › Alerts in a group); a click closes any of them. Each has a ✕ and the header a "Dismiss All".
struct ToastGroup: View {
    /// Oldest first, as they came.
    let alerts: [(id: String, alert: AgentsMonitorKit.Alert)]
    let state: PopupGroupState
    var shown = PopupGroupLayout.maxRows
    var onDismiss: (String) -> Void = { _ in }
    var onHover: (Bool) -> Void = { _ in }
    var onSnooze: ((String, TimeInterval) -> Void)?
    var copies: [String: AlertCopyAction] = [:]

    var rows: [PopupGroupRow] {
        alerts.reversed().map { entry in
            PopupGroupRow(id: entry.id, content: entry.alert.popup, close: { onDismiss(entry.id) }, urgent: entry.alert.level == .critical,
                          snooze: onSnooze.map { action in { action(entry.id, $0) } }, copy: copies[entry.id])
        }
    }
    var level: AlertLevel { alerts.contains { $0.alert.level == .critical } ? .critical : .warning }
    var title: String { alerts.count == 1 ? "1 alert" : "\(alerts.count) alerts" }  // 1: a group held under the pointer

    var body: some View {
        PopupGroupView(title: title, symbol: level.symbol, role: level.role, rows: rows, shown: shown, state: state, onHover: onHover)
    }
}
