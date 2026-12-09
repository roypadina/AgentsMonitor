import SwiftUI
import AgentsMonitorKit

/// Symbol + word for each level: the state never rests on colour alone.
extension AlertLevel {
    var symbol: String { self == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill" }
    var word: String { self == .critical ? "Critical" : "Warning" }
    var popupLevel: PopupLevel { self == .critical ? .critical : .warning }
}

extension AlertCase {
    /// The escalating default for everyone who hasn't chosen: a small Capsule, then a full Hairline card.
    var defaultStyle: PopupStyle { self == .critical ? .hairline : .capsule }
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
    var popup: PopupContent {
        PopupContent(title: title, meta: body, word: level.word, symbol: level.symbol, level: level.popupLevel)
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

    var resolved: PopupStyle { style ?? AlertCase(alert.level).defaultStyle }
    private var popup: PopupView {
        PopupView(content: alert.popup, style: resolved, forceExpanded: forceExpanded, onHover: onHover, onClick: onClick)
    }

    var body: some View { popup }
    func inPanel() -> some View { popup.inPanel() }
    func inStack() -> some View { popup.inStack() }
}
