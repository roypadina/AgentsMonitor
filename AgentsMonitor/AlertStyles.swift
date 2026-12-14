import SwiftUI
import AgentsMonitorKit

/// Symbol + word for each level: the state never rests on colour alone.
extension AlertLevel {
    var symbol: String { self == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill" }
    var word: String { self == .critical ? "Critical" : "Warning" }
    var popupLevel: PopupLevel { self == .critical ? .critical : .warning }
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
                                   symbol: isSpend ? "creditcard.fill" : level.symbol, level: level.popupLevel)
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

/// One alert toast: the app's alert in a `PopupView`. No buttons and no keys: a click closes it, pointing at
/// it keeps it on screen and opens a Capsule or Island.
struct ToastContent: View {
    let alert: AgentsMonitorKit.Alert
    var style: PopupStyle? = nil          // nil = the level's default (guide pictures, demo: never the user's settings)
    var forceExpanded = false             // renders only
    var onHover: (Bool) -> Void = { _ in }
    var onClick: () -> Void = {}

    var resolved: PopupStyle { alert.style(style ?? AlertCase(alert.level).defaultStyle) }
    private var popup: PopupView {
        PopupView(content: alert.popup, style: resolved, forceExpanded: forceExpanded, onHover: onHover, onClick: onClick)
    }

    var body: some View { popup }
    func inPanel() -> some View { popup.inPanel() }
    func inStack() -> some View { popup.inStack() }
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

    var rows: [PopupGroupRow] {
        alerts.reversed().map { entry in
            PopupGroupRow(id: entry.id, content: entry.alert.popup, close: PopupClose { onDismiss(entry.id) },
                          urgent: entry.alert.level == .critical)
        }
    }
    var level: AlertLevel { alerts.contains { $0.alert.level == .critical } ? .critical : .warning }
    var title: String { alerts.count == 1 ? "1 alert" : "\(alerts.count) alerts" }  // 1: a group held under the pointer

    var body: some View {
        PopupGroupView(title: title, symbol: level.symbol, level: level.popupLevel, rows: rows, shown: shown, state: state, onHover: onHover)
    }
}
