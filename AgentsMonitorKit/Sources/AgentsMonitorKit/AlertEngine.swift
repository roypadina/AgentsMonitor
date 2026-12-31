import Foundation
import os

public struct AlertThresholds: Codable, Equatable, Sendable {
    public var warning: Int = 80
    public var critical: Int = 95

    public init(warning: Int = 80, critical: Int = 95) {
        self.warning = warning
        self.critical = critical
    }
}

public enum AlertLevel: Int, Comparable, Codable, Sendable {
    case none = 0, warning = 1, critical = 2

    public static func < (lhs: AlertLevel, rhs: AlertLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct Alert: Equatable, Sendable {
    public let accountId: UUID
    public let accountName: String
    public let key: String        // LimitInfo.id
    public let title: String
    public let body: String
    public let level: AlertLevel
    fileprivate var burstStartedAt: Date? = nil
    public let gauge: AlertGauge? // limit alerts only: the numbers behind `body`, for the Meter toast

    // Explicit public init: a `public struct` only gets an `internal` synthesized memberwise
    // init by default, which blocks the app target from constructing a synthetic test alert.
    public init(accountId: UUID, accountName: String, key: String, title: String, body: String, level: AlertLevel,
                gauge: AlertGauge? = nil) {
        self.accountId = accountId
        self.accountName = accountName
        self.key = key
        self.title = title
        self.body = body
        self.level = level
        self.gauge = gauge
    }
}

/// An alert's numbers: how much is used, the threshold it fired at and when the window resets. Money alerts
/// also carry their amounts as text ("$12.40" of "$50.00") and a short note.
public struct AlertGauge: Equatable, Sendable {
    public let percent: Int
    public let threshold: Int?    // nil = no tick
    public let resetsAt: Date?
    public let value: String?     // nil = the percent
    public let limit: String?
    public let note: String?

    public init(percent: Int, threshold: Int?, resetsAt: Date?, value: String? = nil, limit: String? = nil, note: String? = nil) {
        self.percent = percent
        self.threshold = threshold
        self.resetsAt = resetsAt
        self.value = value
        self.limit = limit
        self.note = note
    }
}

public struct AlertEngine {
    public var thresholds: AlertThresholds
    /// Notify the moment paid extra usage starts being consumed (see `evaluateSpendBurst`).
    public var extraUsageAlerts: Bool = true

    /// The server recomputes `resets_at` on every request — the same logical window jitters by
    /// up to ~2s between polls (observed live: `19:00:00.399` vs `18:59:59.399`). Windows are
    /// hours long, so anything closer than this is the SAME window, not a roll.
    /// (Bug history: exact `Date` equality here caused a re-alert on every 3-minute poll — 351
    /// phone pushes in 12h.)
    public static let windowTolerance: TimeInterval = 120

    /// An announced level counts as left only this many points below its line: a limit that moves
    /// between 79% and 80% is one alert, not one per rise.
    static let rearmMargin = 5

    /// How long spend must stay flat before the next increase counts as a new burst.
    public static let spendBurstIdle: TimeInterval = 30 * 60

    /// De-dupe/re-arm memory, keyed `"<accountId>|<limitKey>"`. Codable so it survives relaunch.
    /// The spend-watch entry (`|spendWatch`) uses the last two fields instead of level/window.
    public struct MemoryEntry: Codable, Equatable, Sendable {
        public var level: AlertLevel
        public var window: Date?
        // Optional so entries persisted by older versions still decode.
        public var usedMinor: Int?
        public var lastIncreaseAt: Date?

        public init(level: AlertLevel, window: Date?, usedMinor: Int? = nil, lastIncreaseAt: Date? = nil) {
            self.level = level
            self.window = window
            self.usedMinor = usedMinor
            self.lastIncreaseAt = lastIncreaseAt
        }
    }
    var memory: [String: MemoryEntry] = [:]
    private var spendBurstStarts: [UUID: Date] = [:]
    /// The lines each limit was judged with last, in this run.
    private var judgedWith: [String: AlertThresholds] = [:]

    private static let log = Logger(subsystem: "com.roy.agentsmonitor", category: "alerts")

    public init(thresholds: AlertThresholds = .init()) {
        self.thresholds = thresholds
    }

    /// Persistence hooks — AppStore snapshots this across relaunches so an already-alerted
    /// critical doesn't re-fire every time the app starts.
    public var memorySnapshot: Data? {
        try? JSONEncoder().encode(memory)
    }

    public mutating func restoreMemory(from data: Data) {
        if let restored = try? JSONDecoder().decode([String: MemoryEntry].self, from: data) {
            memory = restored
            spendBurstStarts.removeAll()
        }
    }

    /// Mutates internal de-dupe memory. Pure w.r.t. everything else.
    public mutating func evaluate(account: Account, state: AccountState, now: Date = Date()) -> [Alert] {
        switch state {
        case .ok(let snapshot):
            var candidates = snapshot.limits
            if let spendLimit = snapshot.spend?.asLimitInfo { candidates.append(spendLimit) }
            var alerts = candidates.compactMap { evaluateLimit(account: account, limit: $0) }
            if let burst = evaluateSpendBurst(account: account, spend: snapshot.spend, now: now) {
                alerts.append(burst)
            }
            return alerts

        // Auth states never notify: in practice they were false alarms (token rotation, a poll
        // racing the CLI) while the CLI kept working. The popover still shows the status line.
        // Stale numbers were already judged when they were live, or date from before this
        // launch (seeded from disk, often without reset times) and could re-alert as a new window.
        case .needsReauth, .needsCredentialsRepaste,
             .idle, .notLoggedIn, .keychainDenied, .rateLimited, .failed, .stale:
            return []
        }
    }

    public mutating func reset() {
        memory.removeAll()
        spendBurstStarts.removeAll()
    }

    private mutating func evaluateLimit(account: Account, limit: LimitInfo) -> Alert? {
        let key = "\(account.id)|\(limit.id)"
        // Only Anthropic grades its windows. The other providers' rows are graded here for display
        // (Codex.swift), so their alerts follow the user's thresholds alone.
        let graded = account.provider == .claude ? Self.severityLevel(limit.severity) : .none
        let reached = max(graded, Self.thresholdLevel(percent: limit.percent, thresholds: thresholds))
        var stored = memory[key]
        // Up to 1.24.1 OpenAI's week or month was remembered as "session": the same window is not alerted again.
        if stored == nil, account.provider == .codex, ["weekly_all", "monthly"].contains(limit.kind),
           let old = memory["\(account.id)|session|"], old.window != nil, Self.isSameWindow(old.window, limit.resetsAt) {
            stored = old
        }
        // A reset time that is gone is no new window: the server still shows the ended one (decoding drops a time that has passed).
        let sameWindow = Self.isSameWindow(stored?.window, limit.resetsAt) || (stored != nil && limit.resetsAt == nil)
        // A line the user has moved since is armed again.
        let sameLines = judgedWith.updateValue(thresholds, forKey: key).map { $0 == thresholds } ?? true
        let held = sameWindow && sameLines ? heldLevel(stored?.level ?? .none, percent: limit.percent) : .none
        let newLevel = max(reached, held)
        let shouldFire = newLevel > (stored?.level ?? .none) || (!sameWindow && stored != nil && newLevel > .none)
        // Keep the first-seen date while the window is unchanged, so per-poll jitter can never
        // random-walk past the tolerance.
        let windowToStore = (sameWindow && stored != nil) ? stored?.window : limit.resetsAt
        memory[key] = MemoryEntry(level: newLevel, window: windowToStore)
        if !sameWindow || shouldFire {
            Self.log.info("eval \(account.name, privacy: .public)/\(limit.id, privacy: .public): \(limit.percent)% level=\(newLevel.rawValue) stored=\(stored?.level.rawValue ?? -1) sameWindow=\(sameWindow) fire=\(shouldFire)")
        }
        guard shouldFire else { return nil }
        return Alert(accountId: account.id, accountName: account.name, key: limit.id,
                      title: "\(account.name) — \(limit.label)",
                      body: "\(limit.percent)% used",
                      level: newLevel,
                      gauge: AlertGauge(percent: limit.percent,
                                        threshold: newLevel == .critical ? thresholds.critical : thresholds.warning,
                                        resetsAt: limit.resetsAt))
    }

    /// Fires the moment paid extra usage starts moving — the point where a session stops being
    /// covered by the plan and starts costing money. Once per burst: while spend keeps climbing
    /// it stays quiet, and it re-arms after `spendBurstIdle` of no movement. The first
    /// observation only records a baseline, so adding an account never alerts on past spend.
    private mutating func evaluateSpendBurst(account: Account, spend: SpendInfo?, now: Date) -> Alert? {
        guard let spend else { return nil }
        let key = "\(account.id)|spendWatch"
        guard spend.enabled else {
            spendBurstStarts[account.id] = nil
            return nil
        }

        guard let stored = memory[key], let lastUsed = stored.usedMinor else {
            memory[key] = MemoryEntry(level: .none, window: nil, usedMinor: spend.usedMinor)
            return nil
        }
        guard spend.usedMinor != lastUsed else { return nil }
        guard spend.usedMinor > lastUsed else {
            // Monthly reset (or a plan change) — re-baseline, don't alert.
            spendBurstStarts[account.id] = nil
            memory[key] = MemoryEntry(level: .none, window: nil, usedMinor: spend.usedMinor)
            return nil
        }

        // Switched off: the amount is still noted, so switching on later never reports what was spent meanwhile.
        guard extraUsageAlerts else {
            memory[key]?.usedMinor = spend.usedMinor
            return nil
        }

        let delta = spend.usedMinor - lastUsed
        let isNewBurst = stored.lastIncreaseAt.map { !isWithin(Self.spendBurstIdle, of: $0, now: now) } ?? true
        memory[key] = MemoryEntry(level: .none, window: nil, usedMinor: spend.usedMinor, lastIncreaseAt: now)
        guard isNewBurst else { return nil }
        spendBurstStarts[account.id] = now

        Self.log.info("extra usage started for \(account.name, privacy: .public): +\(delta) minor units")
        return Self.spendBurstAlert(account: account, spend: spend, startedAt: now, delta: delta)
    }

    private static func spendBurstAlert(account: Account, spend: SpendInfo, startedAt: Date, delta: Int? = nil) -> Alert {
        let monthly = spend.limitFormatted.map { "\(spend.usedFormatted) of \($0) this month" }
            ?? "\(spend.usedFormatted) this month"
        let increase = delta.map { "\(spend.format(minor: $0)) just used" }
        var alert = Alert(accountId: account.id, accountName: account.name, key: "spendBurst",
                          title: "\(account.name) — \(delta == nil ? "extra usage" : "extra usage started")",
                          body: increase.map { "\($0) · \(monthly)" } ?? monthly, level: .warning,
                          gauge: spend.limitFormatted.map {  // no cap, no bar
                              AlertGauge(percent: spend.percent, threshold: nil, resetsAt: nil,
                                         value: spend.usedFormatted, limit: $0, note: increase)
                          })
        alert.burstStartedAt = startedAt
        return alert
    }

    func currentLimitAlert(_ original: Alert, account: Account, snapshot: UsageSnapshot, now: Date) -> Alert? {
        let limits = snapshot.limits + [snapshot.spend?.asLimitInfo].compactMap { $0 }
        guard let limit = limits.first(where: { $0.id == original.key }),
              original.gauge?.resetsAt.map({ $0 > now }) ?? true,
              limit.resetsAt.map({ $0 > now }) ?? true,
              Self.isSameWindow(original.gauge?.resetsAt, limit.resetsAt) else { return nil }
        let graded = account.provider == .claude ? Self.severityLevel(limit.severity) : .none
        let level = max(graded, Self.thresholdLevel(percent: limit.percent, thresholds: thresholds))
        guard level >= original.level else { return nil }
        return Alert(accountId: account.id, accountName: account.name, key: limit.id,
                     title: "\(account.name) — \(limit.label)", body: "\(limit.percent)% used", level: original.level,
                     gauge: AlertGauge(percent: limit.percent, threshold: original.level == .critical ? thresholds.critical : thresholds.warning,
                                       resetsAt: limit.resetsAt))
    }

    func currentSpendBurst(_ original: Alert, account: Account, spend: SpendInfo?, now: Date) -> Alert? {
        guard let spend, spend.enabled, let startedAt = original.burstStartedAt,
              spendBurstStarts[account.id] == startedAt, let lastIncrease = memory["\(account.id)|spendWatch"]?.lastIncreaseAt,
              isWithin(Self.spendBurstIdle, of: lastIncrease, now: now) else { return nil }
        return Self.spendBurstAlert(account: account, spend: spend, startedAt: startedAt)
    }

    /// Same logical window iff both absent, or both present within `windowTolerance`.
    static func isSameWindow(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case (let a?, let b?): return abs(a.timeIntervalSince(b)) < windowTolerance
        default: return false
        }
    }

    private static func severityLevel(_ severity: Severity) -> AlertLevel {
        switch severity {
        case .normal: return .none
        case .warning: return .warning
        case .critical: return .critical
        }
    }

    /// The highest level up to `level` whose line, less the margin, the limit is still above.
    private func heldLevel(_ level: AlertLevel, percent: Int) -> AlertLevel {
        if level >= .critical, percent > thresholds.critical - Self.rearmMargin { return .critical }
        if level >= .warning, percent > thresholds.warning - Self.rearmMargin { return .warning }
        return .none
    }

    private static func thresholdLevel(percent: Int, thresholds: AlertThresholds) -> AlertLevel {
        if percent >= thresholds.critical { return .critical }
        if percent >= thresholds.warning { return .warning }
        return .none
    }
}

extension AppStore {
    public func currentAlert(for alert: Alert, since snoozedAt: Date, now: Date = Date()) -> Alert? {
        guard settings.toastEnabled, settings.allows(alert) else { return nil }
        var current = AlertEngine(thresholds: settings.thresholds)
        if alert.accountId == OpenRouter.alertAccountId {
            let parts = alert.key.split(separator: "|")
            guard settings.openRouter.desktopAlerts, case let .ok(snapshot) = openRouterState,
                  parts.count == 3, let rule = spendRules.first(where: { $0.id.uuidString == parts[1] }) else { return nil }
            let key = snapshot.keys.first { $0.id == parts[2] }
            guard rule.windowStart(for: key, now: snoozedAt) == rule.windowStart(for: key, now: now) else { return nil }
            return current.evaluateSpendRules([rule], snapshot: snapshot,
                                              displayName: { id in openRouterKeys.first { $0.id == id }?.displayName ?? "OpenRouter key" },
                                              spent: { self.rollingSpent($0, $1, now: now) }, now: now)
                .first { $0.key == alert.key && $0.level == alert.level }
        }
        guard let account = accounts.first(where: { $0.id == alert.accountId }), account.desktopAlerts,
              case let .ok(snapshot) = states[account.id] else { return nil }
        if alert.key == "spendBurst" {
            guard settings.extraUsageAlerts else { return nil }
            return alertEngine.currentSpendBurst(alert, account: account, spend: snapshot.spend, now: now)
        }
        return current.currentLimitAlert(alert, account: account, snapshot: snapshot, now: now)
    }
}
