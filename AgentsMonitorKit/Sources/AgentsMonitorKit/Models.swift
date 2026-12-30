import Foundation

// MARK: - Severity

public enum Severity: String, Codable, Comparable, Sendable {
    case normal, warning, critical

    private var rank: Int {
        switch self {
        case .normal: return 0
        case .warning: return 1
        case .critical: return 2
        }
    }

    public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rank < rhs.rank }
}

// MARK: - Provider

/// Which agent CLI an account belongs to. Decides where the credentials live and which usage
/// endpoint answers for it; everything downstream works off the same `UsageSnapshot`.
public enum Provider: String, Codable, CaseIterable, Hashable, Sendable {
    case claude, codex, openrouter, gemini

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "OpenAI"
        case .openrouter: return "OpenRouter"
        case .gemini: return "Gemini"
        }
    }

    /// Who runs the usage endpoint — the name the error lines use ("Can't reach Anthropic").
    public var company: String {
        switch self {
        case .claude: return "Anthropic"
        case .codex: return "OpenAI"
        case .openrouter: return "OpenRouter"
        case .gemini: return "Google"
        }
    }

    /// Directory prefix its CLI keeps per-profile config in: `~/.claude*`, `~/.codex*`.
    var configDirPrefix: String? {
        switch self {
        case .claude: return ".claude"
        case .codex: return ".codex"
        case .openrouter, .gemini: return nil
        }
    }

    /// SF Symbol standing in for the provider's mark: Anthropic's asterisk-like starburst,
    /// and braces for Codex. Both read at 10pt and both exist in SF Symbols 5 (macOS 14).
    public var iconSystemName: String {
        switch self {
        case .claude: return "asterisk"
        case .codex: return "curlybraces"
        case .openrouter: return "arrow.triangle.branch"
        case .gemini: return "sparkle"
        }
    }

    /// sRGB components of the provider's accent, close to each vendor's own brand color and far
    /// enough apart to tell at a glance. Deliberately kept off the limit bars and the usage dot:
    /// those carry *severity* (green/orange/red), and a provider tint there would read as a
    /// health signal. Components rather than a `Color` so the Kit stays free of SwiftUI.
    public var tintRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .claude: return (0.851, 0.467, 0.341)   // #D97757
        case .codex: return (0.063, 0.639, 0.498)    // #10A37F
        case .openrouter: return (0.388, 0.400, 0.945) // #6366F1
        case .gemini: return (0.0, 0.620, 0.902)       // #009EE6
        }
    }

    /// What to tell the user when the stored token stops working. Neither provider's token is
    /// refreshed by this app — the rotation would log its CLI out — so the fix is always to let
    /// the CLI mint a fresh one.
    public var reauthHint: String {
        switch self {
        case .claude: return "open a Claude Code session for this profile (only /login if that doesn't fix it)"
        case .codex: return "run codex in this profile (only codex login if that doesn't fix it)"
        case .openrouter: return "paste a new key in Settings › OpenRouter"
        case .gemini: return "sign in with agy login in Terminal"
        }
    }

    /// One-line form for the compact row; the full `reauthHint` stays in the tooltip and the card.
    public var reauthHintShort: String {
        switch self {
        case .claude: return "open Claude Code in this profile"
        case .codex: return "run codex in this profile"
        case .openrouter, .gemini: return reauthHint
        }
    }
}

// MARK: - Placement

/// Where an account, key or balance shows. A ladder: each level includes the ones below it.
public enum Placement: String, Codable, CaseIterable, Sendable {
    case menuBar, popover, more, hidden

    public var label: String {
        switch self {
        case .menuBar: return "Menu Bar and Popover"
        case .popover: return "Popover"
        case .more: return "More Page"
        case .hidden: return "Hidden"
        }
    }

    /// Settings checkboxes to the ladder: Show off = hidden; Collapsed off = more (drops the menu bar too);
    /// Menu Bar needs Collapsed, so the Menu Bar box sets both (its setter below does).
    public init(show: Bool, collapsed: Bool, menuBar: Bool) {
        self = !show ? .hidden : !collapsed ? .more : menuBar ? .menuBar : .popover
    }

    // Setters are the checkboxes: each changes one box and keeps the others (Settings › API Keys).
    public var showsInMenuBar: Bool {
        get { self == .menuBar }
        set { self = Placement(show: showsOnMore, collapsed: showsInPopover || newValue, menuBar: newValue) }
    }
    /// Shown while its popover section is collapsed.
    public var showsInPopover: Bool {
        get { self == .menuBar || self == .popover }
        set { self = Placement(show: showsOnMore, collapsed: newValue, menuBar: showsInMenuBar) }
    }
    /// Visible at all (the expanded list; the More page for accounts).
    public var showsOnMore: Bool {
        get { self != .hidden }
        set { self = Placement(show: newValue, collapsed: showsInPopover, menuBar: showsInMenuBar) }
    }
}

// MARK: - Account

public enum AccountKind: Codable, Hashable, Sendable {
    case local(configDirPath: String)   // credentials owned by Claude Code on this Mac
    case remote                         // pasted by the user, we own them
}

public struct Account: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String              // from .claude.json oauthAccount, editable
    public var kind: AccountKind
    public var desktopAlerts: Bool       // default true
    public var ntfyEnabled: Bool         // default false
    public var ntfyTopicOverride: String?
    public var placement: Placement = .menuBar
    public var showInMenuBar: Bool {
        get { placement == .menuBar }
        set { placement = newValue ? .menuBar : .popover }
    }
    public var provider: Provider = .claude
    /// The email an own login was signed in as (set by Sign In), so Sign in again can check it. Not a secret.
    public var loginEmail: String?
    // NEVER holds a token. UserDefaults is a plaintext plist.

    public init(id: UUID = UUID(), name: String, kind: AccountKind, provider: Provider = .claude,
                desktopAlerts: Bool = true, ntfyEnabled: Bool = false,
                ntfyTopicOverride: String? = nil, showInMenuBar: Bool = true,
                placement: Placement? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.provider = provider
        self.desktopAlerts = desktopAlerts
        self.ntfyEnabled = ntfyEnabled
        self.ntfyTopicOverride = ntfyTopicOverride
        self.placement = placement ?? (showInMenuBar ? .menuBar : .popover)
    }

    // `showInMenuBar` is still written so an older app version reading these settings keeps menu-bar items right.
    private enum CodingKeys: String, CodingKey {
        case id, name, kind, desktopAlerts, ntfyEnabled, ntfyTopicOverride, showInMenuBar, placement, provider, loginEmail
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(kind, forKey: .kind)
        try c.encode(desktopAlerts, forKey: .desktopAlerts)
        try c.encode(ntfyEnabled, forKey: .ntfyEnabled)
        try c.encodeIfPresent(ntfyTopicOverride, forKey: .ntfyTopicOverride)
        try c.encode(placement, forKey: .placement)
        try c.encode(showInMenuBar, forKey: .showInMenuBar)
        try c.encode(provider, forKey: .provider)
        try c.encodeIfPresent(loginEmail, forKey: .loginEmail)
    }

    /// Lenient like `Settings`: an accounts blob written by an older version lacks newly added
    /// keys, and a strict throw here would drop the user's whole account list — including remote
    /// accounts, which cannot be rediscovered and would need their credentials pasted again.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(AccountKind.self, forKey: .kind)
        desktopAlerts = try c.decodeIfPresent(Bool.self, forKey: .desktopAlerts) ?? true
        ntfyEnabled = try c.decodeIfPresent(Bool.self, forKey: .ntfyEnabled) ?? false
        ntfyTopicOverride = try c.decodeIfPresent(String.self, forKey: .ntfyTopicOverride)
        let legacyShow = try c.decodeIfPresent(Bool.self, forKey: .showInMenuBar) ?? true
        placement = try c.decodeIfPresent(Placement.self, forKey: .placement) ?? (legacyShow ? .menuBar : .popover)
        // Blobs written before Codex support existed have no provider — they are all Claude.
        provider = try c.decodeIfPresent(Provider.self, forKey: .provider) ?? .claude
        loginEmail = try c.decodeIfPresent(String.self, forKey: .loginEmail)
    }
}

/// How much of the provider is spelled out next to an account name.
public enum ProviderBadgeStyle: String, Codable, CaseIterable, Sendable {
    case iconAndName, icon, name, hidden

    public var label: String {
        switch self {
        case .iconAndName: return "Icon and name"
        case .icon: return "Icon only"
        case .name: return "Name only"
        case .hidden: return "Hidden"
        }
    }

    public var showsIcon: Bool { self == .iconAndName || self == .icon }
    public var showsName: Bool { self == .iconAndName || self == .name }
}

/// Which number the menu bar shows per account.
public enum MenuBarMetric: String, Codable, CaseIterable, Sendable {
    case worst, session, weekly, modelScoped

    public var label: String {
        switch self {
        case .worst: return "Session or weekly (max)"
        case .session: return "Session (5h)"
        case .weekly: return "Weekly"
        case .modelScoped: return "Weekly (per model)"
        }
    }
}

// MARK: - LimitInfo

public struct LimitInfo: Codable, Hashable, Sendable, Identifiable {
    public let kind: String              // "session" | "weekly_all" | "monthly" | "weekly_scoped" | "spend"
    public let group: String?
    public let percent: Int
    public let severity: Severity
    public let resetsAt: Date?           // nullable; also nulled when now >= resetsAt
    public let modelDisplayName: String? // scope.model.display_name, e.g. "Fable"
    public let isActive: Bool
    public var id: String { kind + "|" + (modelDisplayName ?? "") }
    public var label: String             // "Session" / "Week" / "Week · Fable"
    public var windowLength: TimeInterval // 5h for session, 7d for weekly group

    /// `windowSeconds` overrides the length inferred from `kind` — the Codex payload states its
    /// window length outright, and pacing must follow the server, not our assumption about it.
    public init(kind: String, group: String?, percent: Int, severity: Severity,
                resetsAt: Date?, modelDisplayName: String?, isActive: Bool,
                windowSeconds: TimeInterval? = nil) {
        self.kind = kind
        self.group = group
        self.percent = min(max(percent, 0), 100)
        self.severity = severity
        self.resetsAt = resetsAt
        self.modelDisplayName = modelDisplayName
        self.isActive = isActive
        let (label, inferredWindow) = LimitInfo.labelAndWindow(kind: kind, modelDisplayName: modelDisplayName)
        self.label = label
        self.windowLength = windowSeconds ?? inferredWindow
    }

    private static func labelAndWindow(kind: String, modelDisplayName: String?) -> (String, TimeInterval) {
        switch kind {
        case "session", "five_hour":
            return ("Session", 5 * 3600)
        case "weekly_all", "seven_day":
            return ("Week", 7 * 86400)
        case "weekly_scoped":
            if let name = modelDisplayName { return ("Week · \(name)", 7 * 86400) }
            return ("Week", 7 * 86400)
        case "session_scoped":
            return ("Session · \(modelDisplayName ?? "other")", 5 * 3600)
        case "monthly_scoped":
            return ("Month · \(modelDisplayName ?? "other")", 30 * 86400)
        case "monthly":
            return ("Month", 30 * 86400)
        case "spend":
            return ("Spend", 0)
        default:
            // ponytail: unknown bucket, no known window length — pacingFraction(...) just returns nil for it.
            let name = kind.replacingOccurrences(of: "_", with: " ").capitalized
            return (modelDisplayName.map { "\(name) · \($0)" } ?? name, 0)
        }
    }
}

// MARK: - SpendInfo

public struct SpendInfo: Codable, Hashable, Sendable {
    public let usedMinor: Int
    public let limitMinor: Int?          // NULL in usage_team_no_spend.json
    public let exponent: Int
    public let currency: String
    public let percent: Int
    public let severity: Severity
    public let enabled: Bool
    /// Server's `disabled_reason` when extra usage is off ("out_of_credits": the user's switch is on but no credit is left).
    public let disabledReason: String?
    public var isAlertable: Bool { enabled && limitMinor != nil }
    public var usedFormatted: String     // "$728.60"
    public var limitFormatted: String?   // "$800.00" or nil
    public var asLimitInfo: LimitInfo?   // kind "spend"; nil when !isAlertable

    public init(usedMinor: Int, limitMinor: Int?, exponent: Int, currency: String,
                percent: Int, severity: Severity, enabled: Bool, disabledReason: String? = nil) {
        self.usedMinor = usedMinor
        self.limitMinor = limitMinor
        self.exponent = exponent
        self.currency = currency
        self.percent = min(max(percent, 0), 100)
        self.severity = severity
        self.enabled = enabled
        self.disabledReason = enabled ? nil : disabledReason
        self.usedFormatted = SpendInfo.formatMoney(minor: usedMinor, exponent: exponent, currency: currency)
        self.limitFormatted = limitMinor.map { SpendInfo.formatMoney(minor: $0, exponent: exponent, currency: currency) }
        self.asLimitInfo = (enabled && limitMinor != nil)
            ? LimitInfo(kind: "spend", group: nil, percent: self.percent, severity: severity,
                        resetsAt: nil, modelDisplayName: nil, isActive: true)
            : nil
    }

    /// The one-line extra-usage state: the amount spent when on; "Off", plus why when the server says
    /// ("Off · out of credits"), so an account whose switch is on but has no credit left doesn't read as switched off.
    public var statusLabel: String {
        if enabled { return usedFormatted }
        switch disabledReason {
        case "out_of_credits": return "Off · out of credits"
        default: return "Off"
        }
    }

    // Decimal, not Double — money. NumberFormatter currency code comes from the payload, never the user's locale.
    /// Whole-currency-unit form for the menu bar, where cents are noise: "$739".
    public var usedCompactFormatted: String {
        let amount = Decimal(usedMinor) / pow(Decimal(10), exponent)
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.locale = Locale(identifier: "en_US")
        formatter.maximumFractionDigits = 0
        return formatter.string(from: amount as NSDecimalNumber) ?? "\(currency) \(amount)"
    }

    /// Formats an arbitrary minor-unit amount (e.g. a delta) in this payload's currency.
    public func format(minor: Int) -> String {
        SpendInfo.formatMoney(minor: minor, exponent: exponent, currency: currency)
    }

    private static func formatMoney(minor: Int, exponent: Int, currency: String) -> String {
        let amount = Decimal(minor) / pow(Decimal(10), exponent)
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: amount as NSDecimalNumber) ?? "\(currency) \(amount)"
    }
}

// MARK: - UsageSnapshot

public struct UsageSnapshot: Sendable, Hashable {
    public let limits: [LimitInfo]
    public let spend: SpendInfo?
    public let fetchedAt: Date
    public var worstPercent: Int
    public var worstSeverity: Severity
    /// claude.ai "Limit resets" still left on the account (Settings › Usage), soonest expiry first.
    public var resets: [LimitReset] = []
    /// OpenAI's `plan_type` as sent ("pro", "plus"…); nil when the answer has none or the numbers come from the history.
    public var plan: String?
    /// Paid credits left, in words ("12.5", "Unlimited"); nil when the account has none.
    public var creditsLeft: String?
    /// For a plan with no limit at all: whether credits are left to work with; nil when the answer says nothing about it.
    public var roomOutsideLimits: Bool?
    /// The workspace's spending limit is reached: no work, whatever the windows say. Used-up extra credits are no such block, the plan goes on.
    var workspaceBlocked = false
    /// Plain lines under the limits for what has no window (a workspace's spending limit).
    public var notes: [String] = []

    /// Convenience for callers (tests, AlertEngine fixtures) building a snapshot directly
    /// rather than through `decode`. Computes worst* the same way `decode` does.
    public init(limits: [LimitInfo], spend: SpendInfo?, fetchedAt: Date = Date()) {
        self.limits = limits
        self.spend = spend
        self.fetchedAt = fetchedAt
        (self.worstPercent, self.worstSeverity) = UsageSnapshot.computeWorst(limits: limits, spend: spend)
    }

    public static func decode(_ data: Data, fetchedAt: Date = Date()) throws -> UsageSnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UsageDecodeError.invalidPayload
        }
        let limits: [LimitInfo]
        if let rawLimits = root["limits"] as? [[String: Any]] {
            limits = rawLimits.compactMap { parseLimit($0, now: fetchedAt) }
        } else {
            limits = parseFallbackWindows(root, now: fetchedAt)
        }
        let spend = (root["spend"] as? [String: Any]).flatMap(parseSpend)
        var snapshot = UsageSnapshot(limits: limits, spend: spend, fetchedAt: fetchedAt)
        snapshot.resets = parseResets(root["cedar_ember"])
        return snapshot
    }

    /// The windows that stop all work when they are full.
    static let blockingKinds: Set<String> = ["session", "weekly_all", "monthly"]

    /// Max of the windows that can actually stop you: session, weekly-all and monthly. Per-model windows
    /// are excluded — a maxed-out model still leaves the others usable — and so is spend, which
    /// is money, not a block.
    public var blockingPercent: Int? {
        limits.filter { Self.blockingKinds.contains($0.kind) }.map(\.percent).max()
    }

    /// Highest per-model window, with the model's name (e.g. 100, "Fable").
    public var modelScoped: (percent: Int, modelName: String?)? {
        guard let limit = limits.filter({ $0.kind == "weekly_scoped" }).max(by: { $0.percent < $1.percent })
        else { return nil }
        return (limit.percent, limit.modelDisplayName)
    }

    private static func computeWorst(limits: [LimitInfo], spend: SpendInfo?) -> (Int, Severity) {
        var candidates = limits
        if let spendLimit = spend?.asLimitInfo { candidates.append(spendLimit) }
        guard let worstPercent = candidates.map(\.percent).max() else { return (0, .normal) }
        let worstSeverity = candidates.filter { $0.percent == worstPercent }.map(\.severity).max() ?? .normal
        return (worstPercent, worstSeverity)
    }
}

/// One claude.ai limit reset grant (`cedar_ember.grants[]` with `?cedar_ember=1`; field names are
/// Anthropic's undocumented codenames, so anything unreadable is skipped, never an error).
public struct LimitReset: Sendable, Hashable {
    public let id: String
    public let label: String
    public let left: Int
    public let expiresAt: Date?
    public let usableNow: Bool

    public init(id: String, label: String, left: Int, expiresAt: Date?, usableNow: Bool) {
        self.id = id; self.label = label; self.left = left; self.expiresAt = expiresAt; self.usableNow = usableNow
    }
}

/// Grants with resets left, soonest expiry first. Paused grants count as not usable now.
func parseResets(_ any: Any?) -> [LimitReset] {
    guard let grants = (any as? [String: Any])?["grants"] as? [[String: Any]] else { return [] }
    return grants.compactMap { g -> LimitReset? in
        guard let id = g["id"] as? String, let left = (g["resets_left"] as? NSNumber)?.intValue, left > 0 else { return nil }
        return LimitReset(id: id, label: g["label"] as? String ?? "Limit reset", left: left,
                          expiresAt: parseDate(g["ends_at"]),
                          usableNow: g["usable_now"] as? Bool == true && g["paused"] as? Bool != true)
    }
    .sorted { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }
}

enum UsageDecodeError: Error, Equatable {
    case invalidPayload
}

// MARK: - Pacing

/// Pure, unit-tested. Where an even burn "should" be — the progress-bar tick.
public func pacingFraction(resetsAt: Date, windowLength: TimeInterval, now: Date = Date()) -> Double? {
    guard windowLength > 0 else { return nil }
    let start = resetsAt.addingTimeInterval(-windowLength)
    let elapsed = now.timeIntervalSince(start)
    return min(max(elapsed / windowLength, 0), 1)
}

// MARK: - AccountState

public enum AccountState: Sendable, Equatable {
    case idle
    case ok(UsageSnapshot)
    case stale(UsageSnapshot, error: String)   // last good + latest failure
    case notLoggedIn                            // no keychain entry
    case keychainDenied                         // consent refused
    case needsReauth                            // local, 401
    case needsCredentialsRepaste                // remote, refresh grant failed
    case rateLimited(until: Date)
    case failed(String)
}

// MARK: - Tolerant parsing (private)

private func numeric(_ any: Any?) -> Double? {
    (any as? NSNumber)?.doubleValue
}

private let isoWithFraction: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

private let isoPlain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

func parseDate(_ string: Any?) -> Date? {
    guard let string = string as? String else { return nil }
    return isoWithFraction.date(from: string) ?? isoPlain.date(from: string)
}

/// Server serves stale windows past their own reset time — null them out rather than show garbage.
private func nullIfPast(_ date: Date?, now: Date) -> Date? {
    guard let date else { return nil }
    return now >= date ? nil : date
}

private func parseLimit(_ dict: [String: Any], now: Date) -> LimitInfo? {
    guard let kind = dict["kind"] as? String else { return nil }
    let percent = Int((numeric(dict["percent"]) ?? 0).rounded())
    let severity = Severity(rawValue: dict["severity"] as? String ?? "") ?? .normal
    let resetsAt = nullIfPast(parseDate(dict["resets_at"]), now: now)
    let scope = dict["scope"] as? [String: Any]
    let model = scope?["model"] as? [String: Any]
    return LimitInfo(kind: kind, group: dict["group"] as? String, percent: percent, severity: severity,
                      resetsAt: resetsAt, modelDisplayName: model?["display_name"] as? String,
                      isActive: dict["is_active"] as? Bool ?? false)
}

/// Fallback for the older/looser response shape: any top-level object carrying a numeric
/// `utilization` and a `resets_at` key (even if null) is treated as a usage window.
private func parseFallbackWindows(_ root: [String: Any], now: Date) -> [LimitInfo] {
    root.keys.sorted().compactMap { key -> LimitInfo? in
        guard let dict = root[key] as? [String: Any],
              let utilization = numeric(dict["utilization"]),
              dict.keys.contains("resets_at") else { return nil }
        let resetsAt = nullIfPast(parseDate(dict["resets_at"]), now: now)
        return LimitInfo(kind: key, group: nil, percent: Int(utilization.rounded()), severity: .normal,
                          resetsAt: resetsAt, modelDisplayName: nil, isActive: false)
    }
}

private func parseSpend(_ dict: [String: Any]) -> SpendInfo? {
    let used = dict["used"] as? [String: Any]
    let limit = dict["limit"] as? [String: Any]
    let currency = used?["currency"] as? String ?? "USD"
    let exponent = Int(numeric(used?["exponent"]) ?? 2)
    let severity = Severity(rawValue: dict["severity"] as? String ?? "") ?? .normal
    return SpendInfo(usedMinor: Int(numeric(used?["amount_minor"]) ?? 0),
                      limitMinor: limit.flatMap { numeric($0["amount_minor"]).map(Int.init) },
                      exponent: exponent,
                      currency: currency,
                      percent: Int((numeric(dict["percent"]) ?? 0).rounded()),
                      severity: severity,
                      enabled: dict["enabled"] as? Bool ?? false,
                      disabledReason: dict["disabled_reason"] as? String)
}

// MARK: - Compact popover helpers

public extension LimitInfo {
    /// Chip tag for the compact row: "5h" / "7d" / model initial / "CR" / first letters (≤ 2).
    var shortTag: String {
        switch kind {
        case "session", "five_hour": return "5h"
        case "weekly_all", "seven_day": return "7d"
        case "monthly": return "30d"
        case "weekly_scoped": return modelDisplayName.flatMap { $0.first.map(String.init) } ?? "7d"
        case "session_scoped": return "5h " + (modelDisplayName?.prefix(1) ?? "")
        case "monthly_scoped": return "30d " + (modelDisplayName?.prefix(1) ?? "")
        default:
            return String(kind.split(separator: "_").compactMap(\.first).prefix(2)).uppercased()
        }
    }
}

public extension UsageSnapshot {
    /// Up to three limits for the compact row: session, weekly_all, monthly, the highest per-model week,
    /// then code_review (any other kind after it, in order).
    var compactLimits: [LimitInfo] {
        func first(_ kinds: Set<String>) -> LimitInfo? { limits.first { kinds.contains($0.kind) } }
        var picked = [first(["session", "five_hour"]), first(["weekly_all", "seven_day"]), first(["monthly"]),
                      limits.filter { $0.kind == "weekly_scoped" }.max { $0.percent < $1.percent }]
            .compactMap { $0 }
        let others = limits.filter { l in !["session", "five_hour", "weekly_all", "seven_day", "monthly", "weekly_scoped", "spend"].contains(l.kind) }
        picked += others.sorted { ($0.kind == "code_review" ? 0 : 1) < ($1.kind == "code_review" ? 0 : 1) }
        return Array(picked.prefix(3))
    }

    /// The chip limit a compact row's second line is about, or nil when every chip is calm: the worst
    /// one at warning or worse (server grade or the user's thresholds), at 100%, or on pace to run out
    /// before it resets (`projectedFull`). Worst = blocked first, then severity, then percent.
    func attentionLimit(thresholds: AlertThresholds,
                        projectedFull: (LimitInfo) -> Date?) -> (limit: LimitInfo, severity: Severity, full: Date?)? {
        let hits = compactLimits.compactMap { limit -> (limit: LimitInfo, severity: Severity, full: Date?)? in
            let local: Severity = limit.percent >= thresholds.critical ? .critical
                : limit.percent >= thresholds.warning ? .warning : .normal
            let severity = max(limit.severity, local)
            let full = projectedFull(limit)
            guard severity > .normal || limit.percent >= 100 || full != nil else { return nil }
            return (limit, severity, full)
        }
        return hits.max {
            ($0.limit.percent >= 100 ? 1 : 0, $0.severity, $0.limit.percent)
                < ($1.limit.percent >= 100 ? 1 : 0, $1.severity, $1.limit.percent)
        }
    }
}

/// "1h 46m" / "12m".
public func shortCountdown(to date: Date, now: Date = Date()) -> String {
    let seconds = max(0, Int(date.timeIntervalSince(now)))
    let h = seconds / 3600
    let m = (seconds % 3600) / 60
    return h > 0 ? "\(h)h \(m)m" : "\(m)m"
}
