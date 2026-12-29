/// The cases a pop-up style is chosen for (Settings › Alert Style): one per alert level. Extra usage and
/// OpenRouter spend alerts use the case of their level, so a new case can be added later without a migration
/// (the map is sparse). The styles themselves live in the app (PopupStyles.swift).
public enum AlertCase: String, CaseIterable, Sendable {
    case warning, critical

    public init(_ level: AlertLevel) { self = level == .critical ? .critical : .warning }
}

extension AlertCase {
    /// Raw names from the app's `PopupStyle`, checked by the account file tests.
    static let portableStyleNames: Set<String> = ["meter", "hairline", "capsule", "island"]
}
