/// How a toast looks (Settings › Alert Style). Same three styles and names as MeetAlert.
public enum AlertStyle: String, Codable, CaseIterable, Sendable {
    case hairline, capsule, island
}

/// The cases a style is chosen for: one per alert level. Extra usage and OpenRouter spend alerts use
/// the case of their level, so a new case can be added later without a migration (the map is sparse).
public enum AlertCase: String, CaseIterable, Sendable {
    case warning, critical

    public init(_ level: AlertLevel) { self = level == .critical ? .critical : .warning }

    /// The escalating default for everyone who hasn't chosen: a small Capsule, then a full Hairline card.
    public var defaultStyle: AlertStyle { self == .critical ? .hairline : .capsule }
}

extension Settings {
    public func alertStyle(for c: AlertCase) -> AlertStyle {
        alertStyles[c.rawValue].flatMap(AlertStyle.init(rawValue:)) ?? c.defaultStyle
    }

    public mutating func setAlertStyle(_ style: AlertStyle, for c: AlertCase) {
        alertStyles[c.rawValue] = style.rawValue
    }
}
