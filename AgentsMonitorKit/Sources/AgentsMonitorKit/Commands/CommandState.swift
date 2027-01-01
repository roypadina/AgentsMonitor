import Foundation

public enum CommandAppSwitch: String, CaseIterable, Codable, Sendable {
    case openAtLogin, updateChecks, updateInstall, usageData
    var key: String { "app." + rawValue }
}

/// The saved command view. It deliberately never encodes AppStore's credential-bearing models.
public struct CommandState: Codable, Equatable, Sendable {
    public static let fileVersion = 1
    public static let fileName = "command-state.json"
    public var v = Self.fileVersion
    public var version: String
    public var savedAt: Date
    public var lastAt: Date?
    public var refreshing = false
    public var accounts: [Profile] = []
    public var settings: [String: CommandValue] = [:]
    public var keys: [Key] = []
    public var totals: [SpendGroup] = []
    public var rules: [SpendRule] = []
    public var balance: Double?
    public var sources = Sources()
    public var managementKeySet = false
    public var settingsPath: String?

    public init(version: String, savedAt: Date) {
        self.version = version
        self.savedAt = savedAt
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let values = try JSONDecoder().decode(CommandValue.self, from: encoder.encode(self))
        return Data((values.json() + "\n").utf8)
    }

    public static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        guard try decoder.decode(FileHeader.self, from: data).v == fileVersion else { throw FileError.version }
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(Self.self, from: data)
    }

    private struct FileHeader: Decodable { let v: Int }
    public enum FileError: Error { case version }

    public enum AccountStatus: String, Codable, Sendable {
        case ok, stale, waiting, signedOut = "signed-out", refused, needsSignIn = "needs-sign-in", paused, failed

        var needsUser: Bool { self == .signedOut || self == .refused || self == .needsSignIn }
    }

    public struct Profile: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var email: String?
        public var provider: Provider
        public var folder: String?
        public var placement: Placement
        public var desktopAlerts: Bool
        public var ntfyAlerts: Bool
        public var ownNtfyTopic: Bool?
        public var state: AccountStatus = .waiting
        public var retryAt: Date?
        public var numbers: Numbers?
        public var error: String?

        public init(account: Account, home: String, email: String? = nil) {
            id = account.id
            name = commandClean(account.name)
            self.email = (email ?? account.loginEmail).map { commandClean($0) }
            provider = account.provider
            switch account.kind {
            case .local(let path): folder = CommandState.displayPath(path, home: home)
            case .remote: folder = nil
            }
            placement = account.placement
            desktopAlerts = account.desktopAlerts
            ntfyAlerts = account.ntfyEnabled
            ownNtfyTopic = CommandState.isSet(account.ntfyTopicOverride)
        }

        var own: Bool { folder == nil }
        var login: String { own ? "own" : "folder" }
        var nameHidden: Bool { name.contains("@") }
        var privateName: String { Self.privateName(for: name, provider: provider, id: id) }
        static func privateName(for name: String, provider: Provider?, id: UUID) -> String {
            name.contains("@") ? "\(provider?.displayName ?? "Account") \(id.uuidString.prefix(8))" : name
        }
        func shownName(emails: Bool) -> String { emails ? name : privateName }

    }

    public struct Numbers: Codable, Equatable, Sendable {
        public var at: Date
        public var limits: [Limit]
        public var extraUsage: ExtraUsage?
        public var limitResets: [Reset]
        public var workspaceBlocked: Bool
        public var plan: String?
        public var notes: [String]

        init(_ snapshot: UsageSnapshot, scrub: (String?) -> String? = commandOutside) {
            at = snapshot.fetchedAt
            limits = snapshot.limits.map { Limit($0, scrub: scrub) }
            extraUsage = snapshot.spend.map(ExtraUsage.init(_:))
            limitResets = snapshot.resets.map { Reset(left: $0.left, expiresAt: $0.expiresAt, usableNow: $0.usableNow) }
            workspaceBlocked = snapshot.workspaceBlocked
                || snapshot.limits.contains { $0.kind == "workspace_limit" && $0.percent >= 100 }
            plan = scrub(snapshot.plan)
            notes = snapshot.notes.compactMap { scrub($0) }
        }
    }

    public struct Limit: Codable, Equatable, Sendable {
        public var kind: String
        public var used: Int
        public var level: Severity
        public var resetsAt: Date?
        public var windowSeconds: Double
        public var model: String?
        public var rawKind: String?

        init(_ limit: LimitInfo, scrub: (String?) -> String? = commandOutside) {
            switch limit.kind {
            case "session", "five_hour": kind = "session"
            case "week", "weekly_all", "seven_day": kind = "week"
            case "month", "monthly": kind = "month"
            case "week-model", "weekly_scoped": kind = "week-model"
            case "session-model", "session_scoped": kind = "session-model"
            case "month-model", "monthly_scoped": kind = "month-model"
            case "code_review", "code-review": kind = "code-review"
            default: kind = "other"
            }
            used = min(max(limit.percent, 0), 100)
            level = limit.severity
            resetsAt = limit.resetsAt
            windowSeconds = limit.windowLength.isFinite ? max(0, limit.windowLength) : 0
            model = scrub(limit.modelDisplayName)
            rawKind = kind == "other" ? scrub(limit.kind) : nil
        }

        var blocks: Bool { ["session", "week", "month"].contains(kind) }

        var label: String {
            switch kind {
            case "session": return windowSeconds == 18_000 ? "5 hours" : "Session"
            case "week": return "Week"
            case "month": return "Month"
            case "week-model": return "Week per model"
            case "session-model": return "Session per model"
            case "month-model": return "Month per model"
            case "code-review": return "Code review"
            default: return "Other"
            }
        }

        func fullAt(history: [UsageSample], now: Date) -> Date? {
            // History is keyed by the app's row labels. Recreate that label from the normalized window.
            let storedKind: String
            switch kind {
            case "week": storedKind = "weekly_all"
            case "month": storedKind = "monthly"
            case "week-model": storedKind = "weekly_scoped"
            case "session-model": storedKind = "session_scoped"
            case "month-model": storedKind = "monthly_scoped"
            case "code-review": storedKind = "code_review"
            default: storedKind = rawKind ?? kind
            }
            let limit = LimitInfo(kind: storedKind, group: nil, percent: used, severity: level, resetsAt: resetsAt,
                                  modelDisplayName: model, isActive: true, windowSeconds: windowSeconds)
            return projectedFull(history.compactMap { sample in
                sample.p[limit.label].map { (sample.date, min(max($0, 0), 100)) }
            }, limit: limit, now: now)
        }
    }

    public struct ExtraUsage: Codable, Equatable, Sendable {
        public var on: Bool
        public var used: Double
        public var limit: Double?
        public var currency: String?
        public var percent: Int
        public var outOfCredits: Bool

        init(_ spend: SpendInfo) {
            on = spend.enabled
            let scale = pow(10.0, Double(min(max(spend.exponent, 0), 12)))
            used = Double(spend.usedMinor) / scale
            limit = spend.limitMinor.map { Double($0) / scale }
            currency = spend.currency.utf8.count == 3 && spend.currency.utf8.allSatisfy { (65...90).contains($0) }
                ? spend.currency : nil
            percent = spend.percent
            outOfCredits = spend.disabledReason == "out_of_credits"
        }
    }

    public struct Reset: Codable, Equatable, Sendable {
        public var left: Int
        public var expiresAt: Date?
        public var usableNow: Bool
    }

    public struct Key: Codable, Equatable, Sendable {
        public var ref: KeyRef
        public var name: String?
        public var placement: Placement
        public var counted: Bool
        public var today: Double?
        public var week: Double?
        public var month: Double?
        public var stale = false
        public var outsideName: String?
        public var error: String?

        init(ref: KeyRef, name: String?, placement: Placement, counted: Bool) {
            self.ref = ref
            self.name = name.map { commandClean($0) }
            self.placement = placement
            self.counted = counted
        }

        var line: KeyLine {
            KeyLine(ref: ref, name: name ?? "", placement: placement, counted: counted,
                    today: today, week: week, month: month, stale: stale)
        }
    }

    /// The providers' load status for the app's existing totals calculation.
    public struct Sources: Codable, Equatable, Sendable {
        public enum Status: String, Codable, Sendable {
            case off, waiting, ok, stale

            init(_ source: ProviderData) {
                switch source {
                case .off: self = .off
                case .notLoaded: self = .waiting
                case .ok(let stale): self = stale ? .stale : .ok
                }
            }

            var source: ProviderData {
                switch self {
                case .off: return .off
                case .waiting: return .notLoaded
                case .ok, .stale: return .ok(stale: self == .stale)
                }
            }
        }

        public var openRouter: Status = .off
        public var anthropic: Status = .off
        var spend: SpendSources { SpendSources(openRouter: openRouter.source, anthropic: anthropic.source) }
    }

    static func isSet(_ text: String?) -> Bool { text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }

    static func displayPath(_ path: String, home: String) -> String {
        guard path.hasPrefix("/"), home.hasPrefix("/") else { return "(outside the home folder)" }
        let normalized = (path as NSString).standardizingPath
        let root = (home as NSString).standardizingPath
        if normalized == root { return "~" }
        let prefix = AccountFile.homePrefix(root)
        guard normalized.hasPrefix(prefix) else { return "(outside the home folder)" }
        let relative = commandClean(String(normalized.dropFirst(prefix.count)))
        return relative.contains("@") ? "(folder hidden)" : "~/" + relative
    }

    @MainActor
    public init(store: AppStore, version: String, now: Date, home: String,
                switches: [CommandAppSwitch: Bool] = [:], ntfyTokenSet: Bool? = nil,
                ntfyFallbackSet: Bool? = nil, anthropicConnected: Bool? = nil, settingsPath: String? = nil) {
        self.init(version: version, savedAt: now)
        lastAt = store.lastRefresh
        refreshing = store.isRefreshing
        self.settingsPath = settingsPath.map { Self.displayPath($0, home: home) }
        let router: OpenRouterSnapshot?, rawRouterError: String?
        switch store.openRouterState {
        case .idle: (router, rawRouterError) = (nil, nil)
        case .ok(let snapshot): (router, rawRouterError) = (snapshot, snapshot.managementError)
        case .stale(let snapshot, let error): (router, rawRouterError) = (snapshot, error)
        case .failed(let error): (router, rawRouterError) = (nil, error)
        }
        let secrets = store.commandTextSecrets(router: router)
        let folders = store.accounts.compactMap { account -> (String, String)? in
            guard case .local(let path) = account.kind, !path.isEmpty else { return nil }
            return (path, Self.displayPath(path, home: home))
        }.sorted { $0.0.count > $1.0.count }
        func scrub(_ text: String?) -> String? {
            commandOutside(text.map { text in
                let hidden = secrets.reduce(text) { $0.replacingOccurrences(of: $1, with: "(hidden)") }
                return folders.reduce(hidden) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            })
        }
        settings = CommandSettings.snapshot(store.settings, anthropicPeriod: store.anthropicPeriod, switches: switches)
        settings["alerts.ntfyToken"] = .secret(ntfyTokenSet)
        settings["alerts.ntfyFallback"] = .secret(ntfyFallbackSet)
        settings["keys.openRouterConnected"] = .secret(store.openRouterConfigured)
        settings["keys.anthropicConnected"] = .secret(anthropicConnected)
        managementKeySet = store.settings.openRouter.managementKeyConfigured
        accounts = store.accounts.filter { $0.provider != .openrouter }.map { account in
            var profile = Profile(account: account, home: home, email: store.accountEmails[account.id])
            var snapshot = store.lastSnapshot[account.id]
            switch store.states[account.id] ?? .idle {
            case .idle: profile.state = .waiting
            case .ok(let current): profile.state = .ok; snapshot = current
            case .stale(let current, let error): profile.state = .stale; profile.error = scrub(error); snapshot = current
            case .notLoggedIn: profile.state = .signedOut
            case .keychainDenied: profile.state = .refused
            case .needsReauth, .needsCredentialsRepaste: profile.state = .needsSignIn
            case .rateLimited(let until): profile.state = .paused; profile.retryAt = until
            case .failed(let error): profile.state = .failed; profile.error = scrub(error)
            }
            if let until = store.rateLimitedUntil[account.id] {
                if until > now, until.timeIntervalSince(now) <= BackoffLadder.longest {
                    profile.state = .paused
                    profile.retryAt = until
                }
                if profile.state == .paused || profile.state == .stale { profile.error = nil }
            }
            profile.numbers = snapshot.map { Numbers($0, scrub: scrub) }
            return profile
        }

        let routerError = scrub(rawRouterError)
        func finite(_ value: Double?) -> Double? { value.flatMap { $0.isFinite ? $0 : nil } }
        balance = finite(router?.balance?.usd)
        let data = store.spendSources
        sources = Sources(openRouter: .init(data.openRouter), anthropic: .init(data.anthropic))
        let lines = store.keyLines
        let usage = Dictionary((router?.keys ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byRef = Dictionary(lines.map { ($0.ref, $0) }, uniquingKeysWith: { first, _ in first })
        keys = store.openRouterKeys.map { config in
            let ref = KeyRef(.openRouter, config.id)
            var key = Key(ref: ref, name: config.nickname, placement: config.placement, counted: config.counted)
            let line = byRef[ref]
            (key.today, key.week, key.month, key.stale) = (finite(line?.today), finite(line?.week), finite(line?.month), line?.stale ?? false)
            key.outsideName = scrub(usage[config.id]?.name ?? config.lastName)
            key.error = scrub(usage[config.id]?.error) ?? routerError
            return key
        }
        let anthropicError: String?
        if case .failed(let error, _) = store.anthropicSpend { anthropicError = scrub(error) }
        else { anthropicError = nil }
        keys += lines.filter { $0.ref.provider == .anthropic }.map { line in
            var key = Key(ref: line.ref, name: nil, placement: line.placement, counted: line.counted)
            (key.today, key.week, key.month, key.stale) = (finite(line.today), finite(line.week), finite(line.month), line.stale)
            key.outsideName = scrub(line.name)
            key.error = anthropicError
            return key
        }
        // An ID stands in lines of the app's own: one that could break a line is no ID of these services.
        keys.removeAll { !Self.shows($0.ref.id) }
        totals = store.spendGroups
        rules = store.spendRules
    }
}

extension CommandState {
    static func shows(_ keyID: String) -> Bool { keyID.utf8.allSatisfy { (0x21...0x7e).contains($0) } }
}

extension AppStore {
    /// Values which must never be repeated in free text shown by the command or copied for an agent.
    func commandTextSecrets(router: OpenRouterSnapshot?) -> [String] {
        ([settings.ntfyDefaultTopic, settings.openRouter.ntfyTopicOverride]
            + accounts.map(\.ntfyTopicOverride) + openRouterKeys.map(\.lastLabel)
            + (router?.keys ?? []).map { Optional($0.label) } + (lastAnthropicSnapshot?.keys ?? []).map(\.hint))
            .compactMap { $0 }.filter { !$0.isEmpty }
    }
}
