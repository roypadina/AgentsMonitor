import Foundation
import Observation
import os

public struct Settings: Codable, Equatable, Sendable {
    public var pollSeconds: Int = 300          // clamp 30...600 (enforced in the Settings UI)
    public var thresholds = AlertThresholds()
    public var ntfyServer: String = "https://ntfy.sh"
    public var ntfyDefaultTopic: String = ""   // user-local only, never committed
    public var menuBarShowSpend: Bool = false       // append extra-usage spend, e.g. "$739"
    /// Popover and menu-bar look (Settings › Appearance).
    public var look = Look()
    public var toastEnabled: Bool = true
    public var soundEnabled: Bool = true
    public var extraUsageAlerts: Bool = true   // notify when paid extra usage starts moving
    public var alertsEnabled: Bool = true      // master switch: off = no alert on any channel
    public var warningAlerts: Bool = true
    public var criticalAlerts: Bool = true
    public var providerBadge: ProviderBadgeStyle = .iconAndName
    public var providerColors: Bool = true     // tint the provider badge and account name
    public var openRouter = OpenRouterSettings()
    public var newKeys = NewKeyDefaults()
    /// AlertCase → pop-up style raw values (app-side PopupStyle), only the user's choices (a JSON object). Raw strings because the
    /// synthesized encode would write an enum-keyed dictionary as an array.
    public var alertStyles: [String: String] = [:]
    /// Two or more alerts at once arrive as one group: false = a row opens on a click, true = every row is open.
    public var groupAlwaysExpanded: Bool = false
    public var commandsMayChangeProtected: Bool = false

    public init() {}

    /// Every field decoded with `decodeIfPresent`: a settings blob written by an older version is
    /// missing newly added keys, and strict decoding would throw — which the caller turns into
    /// "fall back to defaults", silently wiping the user's ntfy topic and thresholds on upgrade.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        pollSeconds = try c.decodeIfPresent(Int.self, forKey: .pollSeconds) ?? d.pollSeconds
        thresholds = try c.decodeIfPresent(AlertThresholds.self, forKey: .thresholds) ?? d.thresholds
        ntfyServer = try c.decodeIfPresent(String.self, forKey: .ntfyServer) ?? d.ntfyServer
        ntfyDefaultTopic = try c.decodeIfPresent(String.self, forKey: .ntfyDefaultTopic) ?? d.ntfyDefaultTopic
        menuBarShowSpend = try c.decodeIfPresent(Bool.self, forKey: .menuBarShowSpend) ?? d.menuBarShowSpend
        toastEnabled = try c.decodeIfPresent(Bool.self, forKey: .toastEnabled) ?? d.toastEnabled
        soundEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? d.soundEnabled
        extraUsageAlerts = try c.decodeIfPresent(Bool.self, forKey: .extraUsageAlerts) ?? d.extraUsageAlerts
        alertsEnabled = try c.decodeIfPresent(Bool.self, forKey: .alertsEnabled) ?? d.alertsEnabled
        warningAlerts = try c.decodeIfPresent(Bool.self, forKey: .warningAlerts) ?? d.warningAlerts
        criticalAlerts = try c.decodeIfPresent(Bool.self, forKey: .criticalAlerts) ?? d.criticalAlerts
        providerBadge = try c.decodeIfPresent(ProviderBadgeStyle.self, forKey: .providerBadge) ?? d.providerBadge
        providerColors = try c.decodeIfPresent(Bool.self, forKey: .providerColors) ?? d.providerColors
        openRouter = try c.decodeIfPresent(OpenRouterSettings.self, forKey: .openRouter) ?? d.openRouter
        newKeys = ((try? c.decodeIfPresent(NewKeyDefaults.self, forKey: .newKeys)) ?? nil) ?? d.newKeys
        groupAlwaysExpanded = try c.decodeIfPresent(Bool.self, forKey: .groupAlwaysExpanded) ?? d.groupAlwaysExpanded
        commandsMayChangeProtected = try c.decodeIfPresent(Bool.self, forKey: .commandsMayChangeProtected) ?? d.commandsMayChangeProtected
        if let look = try? c.decodeIfPresent(Look.self, forKey: .look) {
            self.look = look
        } else if let old = try? decoder.container(keyedBy: LegacyKeys.self) {
            // Before 1.23 (one number per account): carry the old switches over once.
            if (try? old.decodeIfPresent(Bool.self, forKey: .showPercentInMenuBar)) == false { look.numberVisible = .never }
            if (try? old.decodeIfPresent(Bool.self, forKey: .menuBarBlockedDot)) == false { look.markScope = .none }
            switch (try? old.decodeIfPresent(MenuBarMetric.self, forKey: .menuBarMetric)) ?? nil {
            case .session: look.numberSource = .session
            case .weekly: look.numberSource = .week
            case .modelScoped: look.numberSource = .all
            default: break
            }
        }
        // Never throws: a wrong type or an unknown case is dropped; the app maps an unknown style (e.g. "classic")
        // to that case's default.
        alertStyles = (((try? c.decodeIfPresent([String: String].self, forKey: .alertStyles)) ?? nil) ?? [:])
            .filter { AlertCase(rawValue: $0.key) != nil }
    }

    private enum LegacyKeys: String, CodingKey { case showPercentInMenuBar, menuBarMetric, menuBarBlockedDot }

    /// Whether a fired alert may go out. Filtered at delivery, not in AlertEngine, so de-dupe
    /// memory keeps tracking and re-enabling a level never floods old alerts.
    /// The extra-usage alert has its own switch (`extraUsageAlerts`), so the level switches skip it.
    public func allows(_ alert: Alert) -> Bool {
        guard alertsEnabled else { return false }
        if alert.key == "spendBurst" { return true }
        switch alert.level {
        case .critical: return criticalAlerts
        case .warning: return warningAlerts
        case .none: return true
        }
    }
}

@MainActor
@Observable
public final class AppStore {
    public static let shared = AppStore()

    public var accounts: [Account] = []
    public var states: [UUID: AccountState] = [:]
    public var settings = Settings()
    public var lastRefresh: Date?
    public var isRefreshing = false
    /// A forced refresh (Connect, Add Key) that arrived during a poll: that poll runs once more.
    var refreshPending = false
    /// Recent samples per account, oldest first — what the graphs draw. The file keeps more.
    public var history: [UUID: [UsageSample]] = [:]
    public static let historyDays: Double = 30
    /// App assigns Notifier.deliver here — the Kit never imports AppKit/UserNotifications.
    public var onAlerts: (([Alert], Account) -> Void)?

    // OpenRouter (logic in OpenRouterStore.swift; stored properties must live in the class body).
    public var openRouterKeys: [OpenRouterKeyConfig] = []
    public var openRouterState: OpenRouterState = .idle
    public var spendRules: [SpendRule] = []
    /// Login email per local Claude account, re-read each poll (views must not hit the disk).
    public var accountEmails: [UUID: String] = [:]
    var openRouterSamples: [String: [OpenRouterSample]] = [:]   // last 3 days, per key, oldest first
    var lastOpenRouterSnapshot: OpenRouterSnapshot?
    /// Per managed key, fetched when its card opens (OpenRouterStore.swift).
    public var openRouterActivity: [String: OpenRouterActivityState] = [:]
    let openRouterClient = OpenRouterClient()
    var openRouterHistory: OpenRouterHistory
    // Anthropic API spend (logic in AnthropicSpendStore.swift).
    public var anthropicSpend: AnthropicSpendState = .off
    var anthropicSpendFetchedAt: Date?
    let anthropicSpendClient = AnthropicSpendClient()
    // API key visibility and custom totals (logic in KeyTotals.swift).
    /// Anthropic per-key settings by key id; only non-default entries.
    public var anthropicKeyPrefs: [String: KeyPrefs] = [:]
    public var spendGroups: [SpendGroup] = []
    var keyMemory = KeyMemory()
    public var anthropicPeriod: AnthropicPeriod = .last30Days

    /// The app's only one: it alone knows of a renewal under way.
    public let credentialStore: CredentialStore
    private let usageClient = UsageClient()
    var codexClient = CodexUsageClient()
    var geminiClient: GeminiUsageClient
    private(set) var geminiPoll: Task<Void, Never>?
    /// The poll and Gemini's run beside it both apply results: one usage check between them.
    private var countedCheck = false
    var alertEngine = AlertEngine()
    var backoffState: [UUID: BackoffLadder] = [:]
    var rateLimitedUntil: [UUID: Date] = [:]
    /// Last good snapshot per account, kept so a transient failure never blanks the rows.
    var lastSnapshot: [UUID: UsageSnapshot] = [:]
    /// Counts up when an account gets another sign-in: an answer that was asked for before that is dropped.
    private var loginVersions: [UUID: Int] = [:]
    /// The last email seen per account, also while its file can't be read.
    private var knownEmails: [UUID: String] = [:]
    private var pollTask: Task<Void, Never>?
    private var restartPollingAfterRefresh = false
    private var accountImportRefreshWaiter: CheckedContinuation<Void, Never>?
    public let place: CommandPlace
    var usageHistory: UsageHistory
    var defaults: UserDefaults
    let loginItems: LoginItems
    private let legacyDefaults: UserDefaults?
    private let urlCache: URLCache?
    @ObservationIgnored private var commandStateWriter: CommandStateWriter?
    private var pollingForQuit = false
    /// Tests count reschedules here.
    @ObservationIgnored var onPollReschedule: (() -> Void)?

    let accountImportBackupURL: URL
    private let accountImportRefresh: ((Bool) async -> Void)?
    var accountImportBackupRevision = 0
    var accountImportInProgress = false

    private static let accountsKey = "AgentsMonitor.accounts"
    private static let settingsKey = "AgentsMonitor.settings"
    private static let alertMemoryKey = "AgentsMonitor.alertMemory"
    private static let scannedProvidersKey = "AgentsMonitor.scannedProviders"
    private static let openRouterKeysKey = "AgentsMonitor.openRouterKeys"
    private static let spendRulesKey = "AgentsMonitor.spendRules"
    /// Polls that brought fresh numbers for at least one account: the Ko-fi card's "usage checks"
    /// (SupportPrompt.swift). Counting starts with the version that ships the card.
    static let usageChecksKey = "AgentsMonitor.usageChecks"
    private static let log = Logger(subsystem: "com.roy.agentsmonitor", category: "poll")

    public convenience init() {
        self.init(place: try! CommandPlace.resolve())
    }

    public convenience init(place: CommandPlace, loginItems: LoginItems? = nil) {
        let items = loginItems ?? (place.isMadeUp ? .empty : .keychain)
        // An absolute suite name keeps the made-up preferences plist in the fixture.
        if place.isMadeUp { try? place.prepareSupportFolder() }
        self.init(place: place, defaults: place.openPreferences(), loginItems: items,
                  credentialStore: CredentialStore(session: place.isMadeUp ? UsageClient.noCacheSession : .shared,
                                                   items: items, home: place.userHome.path),
                  accountImportBackupFolder: place.backups,
                  legacyDefaults: place.isMadeUp ? nil : UserDefaults(suiteName: legacyDefaultsDomain),
                  urlCache: place.isMadeUp ? nil : .shared)
    }

    convenience init(defaults: UserDefaults, credentialStore: CredentialStore, accountImportBackupFolder: URL,
                     accountImportRefresh: ((Bool) async -> Void)? = nil) {
        let support = accountImportBackupFolder.deletingLastPathComponent()
        let place = CommandPlace(supportFolder: support, userHome: support.appendingPathComponent("home", isDirectory: true),
                                 preferenceDomain: support.appendingPathComponent("agents-monitor-test").path, isMadeUp: true)
        self.init(place: place, defaults: defaults, loginItems: .empty, credentialStore: credentialStore,
                  accountImportBackupFolder: accountImportBackupFolder, accountImportRefresh: accountImportRefresh)
    }

    private init(place: CommandPlace, defaults: UserDefaults, loginItems: LoginItems, credentialStore: CredentialStore,
                 accountImportBackupFolder: URL, legacyDefaults: UserDefaults? = nil, urlCache: URLCache? = nil,
                 accountImportRefresh: ((Bool) async -> Void)? = nil) {
        self.place = place
        self.defaults = defaults
        self.loginItems = loginItems
        self.credentialStore = credentialStore
        self.accountImportBackupURL = accountImportBackupFolder.appendingPathComponent("account-import.json")
        self.accountImportRefresh = accountImportRefresh
        self.legacyDefaults = legacyDefaults
        self.urlCache = urlCache
        usageHistory = UsageHistory(url: place.history)
        openRouterHistory = OpenRouterHistory(url: place.spendHistory)
        geminiClient = place.isMadeUp ? GeminiUsageClient(run: { .failure(.toolMissing) }) : GeminiUsageClient()
    }

    public func startCommandState(lock: CommandLock, content: @escaping () -> Data?) {
        precondition(lock.place.supportFolder == place.supportFolder)
        commandStateWriter = CommandStateWriter(lock: lock, synchronize: defaults.synchronize, content: content)
        commandStateWriter?.schedule()
    }

    /// A command acknowledges a saved change after its state is on disk. Quit takes a final snapshot.
    public func flushCommandState(force: Bool = false) throws { try commandStateWriter?.flush(force: force) }

    public func finishCommandState() throws {
        defer { commandStateWriter = nil }
        try flushCommandState(force: true)
    }

    /// Loads persisted defaults; on first run (no saved accounts) discovers local ones.
    public func bootstrap() {
        // Before 1.7.1 usage went through URLSession.shared, whose disk cache kept the responses
        // with their requests (bearer header included). Polls skip it now; drop what is left.
        urlCache?.removeAllCachedResponses()
        Self.migrateLegacyDefaults(into: defaults, legacy: legacyDefaults)
        if let data = defaults.data(forKey: Self.settingsKey),
           let decoded = try? JSONDecoder().decode(Settings.self, from: data) {
            settings = decoded
        }
        alertEngine = AlertEngine(thresholds: settings.thresholds)
        alertEngine.extraUsageAlerts = settings.extraUsageAlerts
        // Restore alert de-dupe memory so a relaunch doesn't re-fire everything already alerted.
        if let data = defaults.data(forKey: Self.alertMemoryKey) {
            alertEngine.restoreMemory(from: data)
        }
        // Before the save() below, which writes these back.
        if let data = defaults.data(forKey: Self.openRouterKeysKey),
           let decoded = try? JSONDecoder().decode([OpenRouterKeyConfig].self, from: data) {
            openRouterKeys = decoded
        }
        if let data = defaults.data(forKey: Self.spendRulesKey),
           let decoded = try? JSONDecoder().decode([SpendRule].self, from: data) {
            spendRules = decoded
        }
        anthropicKeyPrefs = Self.loadAnthropicKeyPrefs(defaults)
        spendGroups = Self.loadSpendGroups(defaults)
        keyMemory = Self.loadKeyMemory(managed: openRouterKeys.contains { $0.source == .managed }, defaults)
        anthropicPeriod = Self.loadAnthropicPeriod(defaults)

        let savedAccounts = defaults.data(forKey: Self.accountsKey)
        // Before the save() below, which writes the loaded list over the saved one.
        if let backup = Self.unreadableBackup(saved: savedAccounts) {
            defaults.set(backup, forKey: Self.accountsKey + ".unreadable")
            Self.log.error("account list: kept a copy this version can't fully read under \(Self.accountsKey, privacy: .public).unreadable")
        }
        accounts = Self.accountsToLoad(saved: savedAccounts, discover: discoverAccounts)
        adoptUnscannedProviders()
        for account in accounts where states[account.id] == nil {
            states[account.id] = .idle
        }
        save()

        usageHistory.prune(before: Date().addingTimeInterval(-Double(UsageHistory.keepDays) * 86400))
        history = Dictionary(grouping: Self.upToNow(usageHistory.load(since: Self.historyStart), now: Date(), \.t), by: \.id)
        // So a first poll that fails after a relaunch still shows numbers (as .stale).
        for account in accounts where lastSnapshot[account.id] == nil {
            var cache: SharedUsageCache.Entry?, email: String?
            if account.provider == .claude, case .local(let path) = account.kind {
                cache = SharedUsageCache.read(SharedUsageCache.file(configDir: path, in: place.cache, home: place.userHome.path))
                email = KeychainService.claudeEmail(configDir: path, home: place.userHome.path)
            }
            lastSnapshot[account.id] = Self.seed(saved: cache, email: email, latest: history[account.id]?.last)
        }

        let openRouterStart = Date().addingTimeInterval(-Double(OpenRouterHistory.keepDays) * 86400)
        openRouterHistory.prune(before: openRouterStart)
        openRouterSamples = Dictionary(grouping: Self.upToNow(openRouterHistory.load(since: openRouterStart), now: Date(), \.t), by: \.id)
    }

    /// The newer of the shared cache's last body (full detail) and the last history sample
    /// (percentages only), without the windows that have reset since; nil when nothing is left.
    nonisolated static func lastKnownSnapshot(cache: SharedUsageCache.Entry?, latest: UsageSample?,
                                              now: Date = Date()) -> UsageSnapshot? {
        var found: UsageSnapshot?
        if let body = cache?.body, let fetched = cache?.fetched_at, fetched >= (latest?.t ?? 0) {
            found = try? UsageSnapshot.decode(Data(body.utf8), fetchedAt: Date(timeIntervalSince1970: fetched))
        }
        guard let old = found ?? latest.map(UsageSnapshot.init(sample:)),
              now.timeIntervalSince(old.fetchedAt) < maxSeedAge else { return nil }
        // A window that reset since then is back near 0%, so its old number would mislead.
        let limits = old.limits.filter { limit in
            if let resetsAt = limit.resetsAt { return resetsAt > now }
            return limit.windowLength == 0 || now.timeIntervalSince(old.fetchedAt) < limit.windowLength
        }
        if limits.isEmpty && old.spend == nil { return nil }
        return UsageSnapshot(limits: limits, spend: old.spend, fetchedAt: old.fetchedAt)
    }

    /// Without the samples of the future, written while the clock was wrong: they would keep new ones out.
    nonisolated static func upToNow<T>(_ samples: [T], now: Date, _ t: (T) -> Double) -> [T] {
        samples.filter { t($0) <= now.timeIntervalSince1970 }
    }

    /// The numbers to start with: `saved` as the folder's cache file has it, `email` who is signed in there now.
    nonisolated static func seed(saved: SharedUsageCache.Entry?, email: String?, latest: UsageSample?, now: Date = Date()) -> UsageSnapshot? {
        let owner = email.map { SharedUsageCache.owner(email: $0, token: "") }
        if let owner, let named = saved?.owner, named != owner { return nil }  // the graph's last point is that person's too
        return lastKnownSnapshot(cache: saved?.owner == nil || saved?.owner == owner ? saved : nil, latest: latest, now: now)
    }

    static let maxSeedAge: TimeInterval = 7 * 86400

    private static var historyStart: Date { Date().addingTimeInterval(-historyDays * 86400) }

    /// One series per limit label ("Session", "Week", ...) for one account, oldest first.
    public func points(for accountId: UUID, label: String) -> [(date: Date, percent: Int)] {
        (history[accountId] ?? []).compactMap { sample in sample.p[label].map { (sample.date, $0) } }
    }

    /// Discovery only ever ran on first launch, so an existing install would never notice that
    /// the app learned about a new provider — Codex accounts would stay invisible until the user
    /// went looking for an Add button. Each provider is therefore scanned exactly once, and the
    /// fact that it was scanned is remembered: a provider the user has since deleted every
    /// account of stays deleted.
    private func adoptUnscannedProviders() {
        var scanned = Set(defaults.stringArray(forKey: Self.scannedProvidersKey) ?? [])
        let unscanned = Provider.allCases.filter { !scanned.contains($0.rawValue) }
        guard !unscanned.isEmpty else { return }

        // First launch of any build: whatever bootstrap just discovered counts as the scan.
        let knownDirs = Set(accounts.compactMap { account -> String? in
            guard case .local(let path) = account.kind else { return nil }
            return path
        })
        for provider in unscanned {
            let found = discoverAccounts()
                .filter { $0.provider == provider }
                .filter { account in
                    guard case .local(let path) = account.kind else { return true }
                    return !knownDirs.contains(path)
                }
            if !found.isEmpty {
                accounts.append(contentsOf: found)
                Self.log.info("adopted \(found.count) \(provider.rawValue, privacy: .public) account(s) on first scan")
            }
            scanned.insert(provider.rawValue)
        }
        defaults.set(Array(scanned).sorted(), forKey: Self.scannedProvidersKey)
    }

    /// The rename to Agents Monitor changed the bundle identifier, and with it the preferences
    /// domain — so an upgrade would land on first-run defaults and silently drop the account
    /// list (including remote accounts, which cannot be rediscovered) and the alert de-dupe
    /// memory, re-firing every threshold alert already sent. Copies the three keys over once,
    /// only into a domain that has nothing of its own yet. The app is un-sandboxed, so the old
    /// domain is readable by name.
    static func migrateLegacyDefaults(into defaults: UserDefaults, legacy legacyDefaults: UserDefaults?) {
        guard defaults.data(forKey: accountsKey) == nil,
              defaults.data(forKey: settingsKey) == nil,
              let legacyDefaults else { return }
        var migrated: [String] = []
        for (legacyKey, key) in [("ClaudeMonitor.accounts", accountsKey),
                                 ("ClaudeMonitor.settings", settingsKey),
                                 ("ClaudeMonitor.alertMemory", alertMemoryKey)] {
            guard let data = legacyDefaults.data(forKey: legacyKey) else { continue }
            defaults.set(data, forKey: key)
            migrated.append(key)
        }
        guard !migrated.isEmpty else { return }
        log.info("migrated \(migrated.count) key(s) from \(legacyDefaultsDomain, privacy: .public): \(migrated.joined(separator: ","), privacy: .public)")
    }

    /// Reorders `accounts` (same semantics as `Array.move(fromOffsets:toOffset:)`); caller saves.
    public func moveAccounts(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let moving = offsets.map { accounts[$0] }
        var rest = accounts
        for index in offsets.reversed() { rest.remove(at: index) }
        rest.insert(contentsOf: moving, at: destination - offsets.filter { $0 < destination }.count)
        accounts = rest
    }

    /// Saves the new account list. `changed`: added, or with another sign-in. Their old numbers and pauses are forgotten;
    /// follow it with `refresh(force: true)`.
    public func setAccounts(_ list: [Account], changed: [UUID] = []) {
        replaceAccounts(with: list, changed: changed)
        save()
    }

    func replaceAccounts(with list: [Account], changed: [UUID] = []) {
        let removed = accounts.map(\.id).filter { id in !list.contains { $0.id == id } }
        accounts = list
        for id in removed + changed {
            loginVersions[id, default: 0] += 1
            (backoffState[id], rateLimitedUntil[id], lastSnapshot[id], knownEmails[id]) = (nil, nil, nil, nil)
            states[id] = changed.contains(id) ? .idle : nil
        }
    }

    /// The emails as read for this check. Another person in a profile folder: the last numbers and pauses are not theirs.
    func noteEmails(_ emails: [UUID: String]) {
        accountEmails = emails
        for (id, email) in emails {
            if let known = knownEmails[id], known.caseInsensitiveCompare(email) != .orderedSame {
                (lastSnapshot[id], backoffState[id], rateLimitedUntil[id]) = (nil, nil, nil)
                states[id] = .idle  // until this check has the new person's
            }
            knownEmails[id] = email
        }
    }

    public func save() {
        // Settings edits must reach the live engine — otherwise a threshold or toggle change
        // only takes effect after a relaunch. Every Settings control routes through save().
        saveAccountsAndSettings(accounts: try? JSONEncoder().encode(accounts), settings: try? JSONEncoder().encode(settings))
        if let data = try? JSONEncoder().encode(openRouterKeys) {
            defaults.set(data, forKey: Self.openRouterKeysKey)
        }
        if let data = try? JSONEncoder().encode(spendRules) {
            defaults.set(data, forKey: Self.spendRulesKey)
        }
        saveKeyTotals()
        commandStateWriter?.schedule()
    }

    private func saveAccountsAndSettings(accounts: Data?, settings: Data?) {
        alertEngine.thresholds = self.settings.thresholds
        alertEngine.extraUsageAlerts = self.settings.extraUsageAlerts
        if let accounts { defaults.set(accounts, forKey: Self.accountsKey) }
        if let settings { defaults.set(settings, forKey: Self.settingsKey) }
    }

    static func encodeAccountImportState(_ list: [Account], _ settings: Settings) throws -> (accounts: Data, settings: Data) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do { return (try encoder.encode(list), try encoder.encode(settings)) }
        catch { throw AccountFileError.save }
    }

    func saveAccountImport(_ list: [Account], _ settings: Settings, encoded: (accounts: Data, settings: Data), added: [UUID]) {
        replaceAccounts(with: list, changed: added)
        self.settings = settings
        saveAccountsAndSettings(accounts: encoded.accounts, settings: encoded.settings)
        commandStateWriter?.schedule()
    }

    func refreshAfterAccountImport(pollChanged: Bool) async {
        if let accountImportRefresh {
            await accountImportRefresh(pollChanged)
        } else {
            if pollChanged, pollTask != nil {
                // Let a running poll drain the forced check before cancelling its sleep loop.
                if isRefreshing { restartPollingAfterRefresh = true }
                else { startPolling() }
            }
            if isRefreshing {
                await withCheckedContinuation { continuation in
                    accountImportRefreshWaiter = continuation
                    refreshPending = true
                }
            } else {
                await refresh(force: true)
            }
        }
    }

    /// Concurrent per-account; keychain read + network fetch happen off-main inside `fetch`.
    /// `force` skips the 20 s floor — only after Connect / Add Key.
    public func refresh(force: Bool = false) async {
        guard !pollingForQuit else { return }
        guard !isRefreshing else {
            // The running poll read its keys before this change; without a re-run they appear a poll later.
            if force { refreshPending = true }
            return
        }
        // Floor between polls: the Refresh button, a wake-up and the poll timer can otherwise
        // land on top of each other and spend three requests per account for one screenful.
        if !force, let last = lastRefresh, isWithin(Self.minRefreshInterval, of: last, now: Date()) { return }
        await poll()
        while refreshPending && !pollingForQuit {
            refreshPending = false
            await poll()
        }
        if restartPollingAfterRefresh { startPolling() }
        let waiter = accountImportRefreshWaiter
        accountImportRefreshWaiter = nil
        waiter?.resume()
    }

    private func poll() async {
        isRefreshing = true
        defer {
            isRefreshing = false
            lastRefresh = Date()
            commandStateWriter?.schedule()
        }
        countedCheck = false

        let place = self.place
        noteEmails(Self.accountEmails(for: accounts, readFolderEmail: { KeychainService.claudeEmail(configDir: $0, home: place.userHome.path) }))

        let now = Date()
        let versions = loginVersions
        var toFetch: [Account] = []
        for account in accounts {
            if Self.isJustRead(account, state: states[account.id], now: now) { continue }
            // Further ahead than any pause: written while the clock was wrong.
            if let until = rateLimitedUntil[account.id], until > now, until.timeIntervalSince(now) <= BackoffLadder.longest {
                states[account.id] = Self.preservingSnapshot(.rateLimited(until: until),
                                                             last: lastSnapshot[account.id])
            } else if account.provider == .gemini {
                pollGemini(account)
            } else {
                toFetch.append(account)
            }
        }

        let credentialStore = self.credentialStore
        let usageClient = self.usageClient
        let codexClient = self.codexClient
        let openRouterConfigs = openRouterKeys
        let managementKeyConfigured = settings.openRouter.managementKeyConfigured
        let openRouterClient = self.openRouterClient
        let loginItems = self.loginItems
        async let openRouter = Self.fetchOpenRouter(configs: openRouterConfigs,
                                                    managementKeyConfigured: managementKeyConfigured,
                                                    client: openRouterClient, items: loginItems)
        let results = await withTaskGroup(of: (UUID, AccountState).self) { group in
            for account in toFetch {
                group.addTask {
                    (account.id, await Self.fetch(account: account, credentialStore: credentialStore,
                                                  usageClient: usageClient, codexClient: codexClient, place: place))
                }
            }
            var collected: [(UUID, AccountState)] = []
            for await result in group { collected.append(result) }
            return collected
        }

        apply(results.filter { versions[$0.0] == loginVersions[$0.0] }, now: now)
        applyOpenRouter(await openRouter, now: now)
        await refreshAnthropicSpend(now: now)
        saveAlertMemory()
    }

    /// Google's tool is a program that may take up to half a minute, so it runs beside the poll: the other accounts never wait for it.
    private func pollGemini(_ account: Account) {
        guard !pollingForQuit, geminiPoll == nil else { return }
        geminiPoll = Task {
            let state = Self.geminiState(await geminiClient.usage())
            geminiPoll = nil
            apply([(account.id, state)], now: Date())
            saveAlertMemory()
            commandStateWriter?.schedule()
        }
    }

    /// Import can wait for its account without delaying any ordinary poll or stopping Google's tool.
    func waitForImportedGemini(_ account: Account, until deadline: ContinuousClock.Instant) async -> Bool {
        while accounts.contains(where: { $0.id == account.id }) {
            if let state = states[account.id], state != .idle { return true }
            let now = ContinuousClock.now
            guard now < deadline, !Task.isCancelled else { return false }
            // If a check for a removed account was still running, start this one as soon as it ends.
            pollGemini(account)
            try? await Task.sleep(until: min(deadline, now + .milliseconds(50)), clock: .continuous)
        }
        return true
    }

    nonisolated static func geminiState(_ result: Result<UsageSnapshot, GeminiError>) -> AccountState {
        switch result {
        case .success(let snapshot): return .ok(snapshot)
        case .failure(.signedOut): return .notLoggedIn
        case .failure(let error): return .failed(error.message)
        }
    }

    /// New states into the store: snapshots, history, alerts.
    private func apply(_ results: [(UUID, AccountState)], now: Date) {
        var newSamples: [UsageSample] = []
        var gotNumbers = false
        for (id, fetchedState) in results {
            guard let account = accounts.first(where: { $0.id == id }) else { continue }

            let resolvedState: AccountState
            if case .rateLimited = fetchedState {
                // Backoff state is per-account — one throttled account never stalls the rest.
                var ladder = backoffState[id] ?? BackoffLadder()
                let wait = ladder.advance()
                backoffState[id] = ladder
                let until = Date().addingTimeInterval(wait)
                rateLimitedUntil[id] = until
                resolvedState = .rateLimited(until: until)
            } else {
                backoffState[id]?.reset()
                rateLimitedUntil[id] = nil
                resolvedState = fetchedState
            }

            if case .ok(let snapshot) = resolvedState {
                gotNumbers = true
                lastSnapshot[id] = snapshot
                history[id] = history[id].map { Self.upToNow($0, now: now, \.t) }  // the clock was set back
                if now.timeIntervalSince1970 - (history[id]?.last?.t ?? 0) >= UsageHistory.minGap {
                    let sample = UsageSample(account: id, snapshot: snapshot, at: now)
                    newSamples.append(sample)
                    history[id, default: []].append(sample)
                    let cutoff = Self.historyStart.timeIntervalSince1970
                    history[id]?.removeAll { $0.t < cutoff }
                }
            }
            let displayState = Self.preservingSnapshot(resolvedState, last: lastSnapshot[id])

            let previous = states[id]
            states[id] = displayState
            Self.log.debug("\(account.name, privacy: .public): \(Self.describe(displayState), privacy: .public)")
            if let previous, Self.describe(previous) != Self.describe(displayState) {
                Self.log.info("\(account.name, privacy: .public) state: \(Self.describe(previous), privacy: .public) -> \(Self.describe(displayState), privacy: .public)")
            }
            let alerts = alertEngine.evaluate(account: account, state: displayState)
            if !alerts.isEmpty {
                Self.log.info("firing \(alerts.count) alert(s) for \(account.name, privacy: .public): \(alerts.map(\.key).joined(separator: ","), privacy: .public)")
                onAlerts?(alerts, account)
            }
        }

        if !countedCheck, gotNumbers {
            countedCheck = true
            defaults.set(usageChecks + 1, forKey: Self.usageChecksKey)
        }
        usageHistory.append(newSamples)
    }

    private func saveAlertMemory() {
        // Persist the de-dupe memory (cheap: a few hundred bytes once per poll).
        if let snapshot = alertEngine.memorySnapshot {
            defaults.set(snapshot, forKey: Self.alertMemoryKey)
        }
    }

    static let minRefreshInterval: TimeInterval = 20

    /// A forced check is for what is new. Own logins have no shared cache: adding a few accounts in a row would ask Anthropic for each of them every time.
    nonisolated static func isJustRead(_ account: Account, state: AccountState?, now: Date) -> Bool {
        guard account.provider == .claude, account.kind == .remote, case .ok(let snapshot)? = state else { return false }
        return isWithin(minRefreshInterval, of: snapshot.fetchedAt, now: now)
    }

    /// A throttled or failed poll must not blank an account that already has numbers — keep the
    /// last good snapshot and hang the failure text off it. Auth states are deliberately NOT
    /// converted: AlertEngine keys its auth alerts off them, and a stale bar would hide the
    /// one problem the user has to act on.
    nonisolated static func preservingSnapshot(_ state: AccountState, last: UsageSnapshot?) -> AccountState {
        guard let last else { return state }
        switch state {
        case .rateLimited(let until):
            return .stale(last, error: throttledText(until))
        case .failed(let message):
            return .stale(last, error: message)
        default:
            return state
        }
    }

    nonisolated private static func throttledText(_ until: Date) -> String {
        "Usage API throttled — retrying \(until.formatted(date: .omitted, time: .shortened))"
    }

    private static func describe(_ state: AccountState) -> String {
        switch state {
        case .idle: return "idle"
        case .ok(let s): return "ok worst=\(s.worstPercent)% \(s.worstSeverity.rawValue)"
        case .stale(let s, let e): return "stale worst=\(s.worstPercent)% err=\(e)"
        case .notLoggedIn: return "notLoggedIn"
        case .keychainDenied: return "keychainDenied"
        case .needsReauth: return "needsReauth"
        case .needsCredentialsRepaste: return "needsCredentialsRepaste"
        case .rateLimited(let until): return "rateLimited until=\(until.formatted(date: .omitted, time: .standard))"
        case .failed(let msg): return "failed \(msg)"
        }
    }

    func rescheduleCommandPolling() {
        onPollReschedule?()
        guard pollTask != nil else { return }
        if isRefreshing { restartPollingAfterRefresh = true }
        else { startPolling() }
    }

    /// One cancellable `Task` with `Task.sleep`, restarted whenever the interval changes.
    public func startPolling() {
        guard !pollingForQuit else { return }
        stopPolling()
        pollTask = Task {
            while !Task.isCancelled {
                await refresh()
                let seconds = Self.nextPollDelay(pollSeconds: settings.pollSeconds,
                                                 resets: lastSnapshot.values.flatMap { $0.limits.compactMap(\.resetsAt) })
                try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            }
        }
    }

    /// Seconds until the next poll: the poll interval, or sooner when a window resets before then, so a reset
    /// 5h limit doesn't sit at its old 100% for most of an interval. Never under the shared cache's age floor
    /// (a sooner read would just get the same cached body back).
    nonisolated static func nextPollDelay(pollSeconds: Int, resets: [Date], now: Date = Date()) -> Int {
        let interval = max(pollSeconds, 1)
        guard let next = resets.filter({ $0 > now }).min() else { return interval }
        let afterReset = Int(next.timeIntervalSince(now).rounded(.up)) + 15
        return min(interval, max(afterReset, Int(SharedUsageCache.minAge) + 5))
    }

    public func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        restartPollingAfterRefresh = false
    }

    /// Stop the timer after accepted commands finish. A check already applying results can
    /// finish while the login store drains, before the final command state is written.
    public func stopPollingForQuit() {
        pollingForQuit = true
        stopPolling()
    }

    public var usageChecks: Int { defaults.integer(forKey: Self.usageChecksKey) }

    /// Some account spent extra usage today (the usage history's rise since midnight): no Ko-fi card on a day that already cost money.
    public func spentExtraUsageToday(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        accounts.contains { (extraUsagePerDay(history[$0.id] ?? [], days: 1, now: now, calendar: calendar).first ?? 0) > 0 }
    }

    /// Every account has fresh numbers, all under the warning threshold: a calm look at the popover is
    /// the Ko-fi card's moment, never one next to a limit or an error.
    public var isCalm: Bool {
        switch openRouterState {  // an OpenRouter error line is not a calm look either
        case .stale, .failed: return false
        case .ok(let s) where s.managementError != nil || s.keys.contains(where: { $0.error != nil }): return false
        default: break
        }
        if case .failed = anthropicSpend { return false }  // nor an Anthropic API error line
        return !accounts.isEmpty && accounts.allSatisfy { account in
            guard case .ok(let snapshot) = states[account.id] else { return false }
            return snapshot.worstPercent < settings.thresholds.warning && snapshot.worstSeverity == .normal
        }
    }

    public var worst: (percent: Int, severity: Severity)? {
        let live = states.values.compactMap { state -> (Int, Severity)? in
            Self.menuBarSnapshot(state).map { ($0.worstPercent, $0.worstSeverity) }
        }
        guard let maxPercent = live.map(\.0).max() else { return nil }
        let severity = live.filter { $0.0 == maxPercent }.map(\.1).max() ?? .normal
        return (maxPercent, severity)
    }

    /// Worst percent for one account, or nil when it has no usable snapshot yet.
    public func worstPercent(for accountId: UUID) -> Int? {
        snapshot(for: accountId)?.worstPercent
    }

    /// Blocked = a limit you cannot work around is exhausted. Per-model windows are ignored on
    /// purpose: with Fable at 100% you can still work on another model.
    public func isBlocked(_ accountId: UUID) -> Bool {
        guard let snapshot = snapshot(for: accountId) else { return false }
        return snapshot.limits.contains { UsageSnapshot.blockingKinds.contains($0.kind) && $0.percent >= 100 }
    }

    private func snapshot(for accountId: UUID) -> UsageSnapshot? {
        states[accountId].flatMap { Self.menuBarSnapshot($0) }
    }

    /// The menu bar has no room to say how old a number is, so stale numbers past `menuBarMaxAge`
    /// (a long outage, or a seed from before this launch) drop out of it; the popover keeps them.
    nonisolated static func menuBarSnapshot(_ state: AccountState, now: Date = Date()) -> UsageSnapshot? {
        switch state {
        case .ok(let snapshot): return snapshot
        case .stale(let snapshot, _) where isWithin(menuBarMaxAge, of: snapshot.fetchedAt, now: now): return snapshot
        default: return nil
        }
    }

    static let menuBarMaxAge: TimeInterval = 3600

    /// Accounts the user chose to show in the menu bar (all of them by default).
    public var menuBarAccounts: [Account] {
        accounts.filter { $0.placement.showsInMenuBar }
    }

    /// One mark per menu-bar account with numbers: `percent` is what the mark draws (Look.markSource).
    public struct MenuBarMark: Identifiable, Sendable, Equatable {
        public let id: UUID
        public let name: String
        public let provider: Provider
        public let percent: Int
        public let severity: Severity
        public let followed: Bool

        public init(id: UUID, name: String, provider: Provider, percent: Int, severity: Severity = .normal, followed: Bool = false) {
            self.id = id; self.name = name; self.provider = provider; self.percent = percent; self.severity = severity; self.followed = followed
        }
    }

    /// The menu-bar item: the marks (one composite image), then one number for one account, then any extras
    /// (extra usage spent, OpenRouter keys and balance) as text.
    public struct MenuBarModel: Sendable, Equatable {
        public var marks: [MenuBarMark] = []
        public var number: Int?
        public var numberAccount: String?
        public var extras: [String] = []
        public init() {}

        /// "16% · $739 · o1 60%" — the text after the marks.
        public var text: String {
            ([number.map { "\($0)%" }].compactMap { $0 } + extras).joined(separator: " · ")
        }
    }

    public var menuBarModel: MenuBarModel {
        let look = settings.look
        let live = menuBarAccounts.compactMap { account in snapshot(for: account.id).map { (account, $0) } }
        var model = MenuBarModel()
        // An OpenAI or Google plan may have only one window (a week or a month): asked for the other one, show the one it has.
        func percent(_ source: LimitSource, _ account: Account, _ snapshot: UsageSnapshot) -> Int? {
            source.percent(snapshot) ?? (account.provider == .claude ? nil : snapshot.blockingPercent ?? snapshot.limits.map(\.percent).max())
        }
        // The number's account: most room / worst by the number's limit, the local Claude account, or a chosen one.
        let valued = live.compactMap { pair in percent(look.numberSource, pair.0, pair.1).map { (pair.0, $0) } }
        let followed: (Account, Int)? = {
            let room = valued.min { $0.1 < $1.1 }
            switch look.numberFollows {
            case NumberFollow.mostRoom: return room
            case NumberFollow.worst: return valued.max { $0.1 < $1.1 }
            case NumberFollow.local:
                return valued.first { pair in
                    if case .local = pair.0.kind { return pair.0.provider == .claude }
                    return false
                } ?? room
            default: return valued.first { $0.0.id.uuidString == look.numberFollows } ?? room
            }
        }()
        if let followed, look.numberVisible == .always || (look.numberVisible == .fromWarn && look.level(followed.1) > 0) {
            model.number = followed.1
            model.numberAccount = followed.0.name
        }
        if look.markScope != .none {
            model.marks = live.filter { look.markScope == .all || $0.0.provider == .claude }.compactMap { account, snapshot in
                percent(look.markSource, account, snapshot).map {
                    // Colour by the display thresholds only: a per-model warning must not tint a mark that shows another limit.
                    MenuBarMark(id: account.id, name: account.name, provider: account.provider, percent: $0,
                                followed: account.id == followed?.0.id)
                }
            }
        }
        if settings.menuBarShowSpend {
            let spends = live.compactMap { $0.1.spend }.filter { $0.enabled && $0.usedMinor > 0 }
            if let first = spends.first {
                let same = spends.filter { $0.currency == first.currency && $0.exponent == first.exponent }
                let total = SpendInfo(usedMinor: same.reduce(0) { $0 + $1.usedMinor }, limitMinor: nil, exponent: first.exponent,
                                      currency: first.currency, percent: 0, severity: .normal, enabled: true)
                model.extras.append(total.usedCompactFormatted)
            }
        }
        model.extras += openRouterMenuBarTexts
        return model
    }

    /// Plain-text menu bar (no marks): tests, logging and the status item's accessibility label.
    public var menuBarText: String { menuBarModel.text }

    /// One usage read for `account` as it would be polled (Settings checks a login with it before switching to it).
    public func probe(_ account: Account) async -> AccountState {
        if account.provider == .gemini { return Self.geminiState(await geminiClient.usage(fresh: true)) }
        let state = await Self.fetch(account: account, credentialStore: credentialStore,
                                     usageClient: usageClient, codexClient: codexClient, place: place)
        // A denied read must not block a retry for 30 minutes once the user has fixed the Keychain.
        await credentialStore.clearNegativeCache(accountId: account.id)
        return state
    }

    // MARK: - Off-main fetch (nonisolated: runs inside TaskGroup child tasks)

    nonisolated private static func fetch(account: Account, credentialStore: CredentialStore,
                                          usageClient: UsageClient,
                                          codexClient: CodexUsageClient, place: CommandPlace) async -> AccountState {
        // Both providers answer with the same `UsageSnapshot`, so only the call differs.
        let fetchUsage: (String) async throws -> UsageSnapshot = { token in
            switch account.provider {
            case .claude:
                guard case .local(let configDirPath) = account.kind else {
                    return try await usageClient.fetch(accessToken: token)
                }
                return try await usageClient.fetch(accessToken: token,
                                                   sharedFile: SharedUsageCache.file(configDir: configDirPath, in: place.cache, home: place.userHome.path),
                                                   owner: SharedUsageCache.owner(email: KeychainService.claudeEmail(configDir: configDirPath, home: place.userHome.path), token: token))
            case .codex:
                guard case .local(let configDirPath) = account.kind else {
                    throw CredentialError.notFound
                }
                return try await codexClient.fetch(accessToken: token,
                                                   accountId: CodexAuthFile.accountId(configDir: configDirPath))
            case .openrouter, .gemini:
                throw CredentialError.notFound   // polled by the OpenRouter store and by `pollGemini`, not here
            }
        }
        var usedToken: String?
        do {
            do {
                let token = try await credentialStore.accessToken(for: account)
                usedToken = token
                return .ok(try await fetchUsage(token))
            } catch UsageError.unauthorized {
                // Claude Code rotates its token mid-poll sometimes (observed live: single 401,
                // fresh token already in the keychain seconds later); Codex rewrites auth.json
                // on the same kind of schedule. Re-read and retry once —
                // but only when the token really changed: re-firing the same dead token just
                // buys a 429 on this account's usage-endpoint bucket (observed 2026-08-21).
                try await Task.sleep(nanoseconds: 2_000_000_000)
                let token = try await credentialStore.accessToken(for: account, after401: usedToken != nil)
                guard token != usedToken else {
                    fetchLog.info("401 for \(account.name, privacy: .public) — token unchanged, not retrying")
                    throw UsageError.unauthorized
                }
                fetchLog.info("401 for \(account.name, privacy: .public) — token rotated, retrying once")
                return .ok(try await fetchUsage(token))
            }
        } catch {
            return state(forError: error, account: account)
        }
    }

    // MARK: - Pure pieces of bootstrap / poll / fetch (QA harness H-4: moved as they were)

    nonisolated static func decodeAccounts(_ data: Data) -> [Account]? {
        // Per entry: one entry this version can't read must not cost the others.
        struct Entry: Decodable {
            let account: Account?
            init(from decoder: Decoder) throws { account = try? Account(from: decoder) }
        }
        return (try? JSONDecoder().decode([Entry].self, from: data))?.compactMap(\.account)
    }

    /// The saved bytes when loading them loses anything (a dropped entry or an unreadable blob), so a copy
    /// can be kept before `save()` writes the loaded list over them. Nil when nothing was lost.
    nonisolated static func unreadableBackup(saved: Data?) -> Data? {
        guard let saved else { return nil }
        guard let raw = (try? JSONSerialization.jsonObject(with: saved) as? [Any])?.count,
              decodeAccounts(saved)?.count == raw else { return saved }
        return nil
    }

    nonisolated static func accountsToLoad(saved: Data?, discover: () -> [Account]) -> [Account] {
        if let saved, let decoded = decodeAccounts(saved) { return decoded }
        return discover()
    }

    nonisolated static func accountEmails(for accounts: [Account], readFolderEmail: (String) -> String?) -> [UUID: String] {
        var emails: [UUID: String] = [:]
        for case let account in accounts where account.provider == .claude {
            if case .local(let path) = account.kind { emails[account.id] = readFolderEmail(path) }
            else if let email = account.loginEmail { emails[account.id] = email }
        }
        return emails
    }

    nonisolated static func state(forError error: Error, account: Account) -> AccountState {
        do {
            throw error
        } catch CredentialError.notFound {
            return .notLoggedIn
        } catch CredentialError.denied {
            return .keychainDenied
        } catch CredentialError.refreshFailed(_) {
            return .needsCredentialsRepaste
        } catch CredentialError.badPayload {
            return .failed("Can't read the saved login")
        } catch UsageError.unauthorized {
            if case .local = account.kind { return .needsReauth }
            return .needsCredentialsRepaste
        } catch let parked as ParkedUsage {
            return .stale(parked.last, error: throttledText(parked.until))
        } catch UsageError.rateLimited {
            return .rateLimited(until: Date())   // caller replaces with the real backoff date
        } catch let error as UsageError {
            fetchLog.error("\(account.name, privacy: .public) poll failed: \(String(describing: error), privacy: .public)")
            return .failed(error.message(company: account.provider.company))
        } catch {
            fetchLog.error("\(account.name, privacy: .public) poll failed: \(String(describing: error), privacy: .public)")
            return .failed("Couldn't check usage")
        }
    }

    // MARK: - First-run discovery

    /// Every provider profile on this Mac, Claude first.
    private func discoverAccounts() -> [Account] {
        Self.discoverLocalAccounts(home: place.userHome.path, includeClaude: !place.isMadeUp)
    }

    static func discoverLocalAccounts(home: String, includeClaude: Bool) -> [Account] {
        (includeClaude ? discoverClaudeAccounts(home: home) : []) + discoverCodexAccounts(home: home)
    }

    /// Config-dir candidates for a provider: `~/.claude`, `~/.claude-work`, `~/.claude-personal`,
    /// `~/.codex`, ... Directories only — files such as `.claude.json` share the prefix.
    static func profileDirs(for provider: Provider, home: String = NSHomeDirectory()) -> [String] {
        guard let prefix = provider.configDirPrefix else { return [] }
        var dirs = ["\(home)/\(prefix)"]
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: home) {
            dirs += entries
                .filter { $0.hasPrefix(prefix) && $0 != prefix }
                .sorted()
                .map { "\(home)/\($0)" }
        }
        return dirs.filter { dir in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: dir, isDirectory: &isDir) && isDir.boolValue
        }
    }

    /// A `~/.codex*` directory counts as an account once it holds an `auth.json` we can read a
    /// ChatGPT token out of — an api-key-only login has no usage to report. Named by the signed-in
    /// address from the token claims, falling back to the directory basename.
    private static func discoverCodexAccounts(home: String) -> [Account] {
        profileDirs(for: .codex, home: home).compactMap(codexAccount(configDir:))
    }

    /// The one Gemini account: Google's tool has one sign-in per Mac user. Only added by hand, because reading it runs that tool.
    nonisolated public static func geminiAccount(home: String = NSHomeDirectory(), id: UUID = UUID()) -> Account {
        Account(id: id, name: "Gemini", kind: .local(configDirPath: "\(home)/.gemini/antigravity-cli"), provider: .gemini)
    }

    /// nil when the directory holds no readable ChatGPT login — also what the Settings
    /// "Add Codex Account…" panel uses to reject a wrong folder before adding it.
    public static func codexAccount(configDir: String) -> Account? {
        guard CodexAuthFile.exists(configDir: configDir),
              (try? CodexAuthFile.accessToken(configDir: configDir)) != nil else { return nil }
        var fallback = (configDir as NSString).lastPathComponent
        if fallback.hasPrefix(".") { fallback.removeFirst() }
        return Account(name: CodexAuthFile.email(configDir: configDir) ?? fallback,
                       kind: .local(configDirPath: configDir), provider: .codex)
    }

    /// Always adds `~/.claude` if a keychain entry exists; globs `~/.claude-*` dirs and adds
    /// those with keychain entries too. Names come from `.claude.json`; unlabeled falls back
    /// to the directory basename — never dropped.
    private static func discoverClaudeAccounts(home: String) -> [Account] {
        let existingServices = Set(KeychainService.discoverClaudeServices())
        let labels = KeychainService.discoverLabels(home: home)

        return profileDirs(for: .claude, home: home).compactMap { dir in
            let service = KeychainService.serviceName(forConfigDir: dir, home: home)
            guard existingServices.contains(service) else { return nil }
            var fallback = (dir as NSString).lastPathComponent
            if fallback.hasPrefix(".") { fallback.removeFirst() }   // ".claude" reads better as "claude"
            let name = labels[service]?.email ?? fallback
            return Account(name: name, kind: .local(configDirPath: dir))
        }
    }
}

/// Preferences domain of the pre-rename Claude Monitor builds — see `AppStore.migrateLegacyDefaults`.
/// File scope, not a static member: `AppStore` is `@MainActor`, and a default argument is
/// evaluated in a nonisolated context.
let legacyDefaultsDomain = "com.roy.claudemonitor"

/// Off-main logger for the nonisolated fetch path (AppStore's own logger is MainActor-bound).
private let fetchLog = Logger(subsystem: "com.roy.agentsmonitor", category: "poll")

/// `date` is less than `span` ago. A time in the future, left by a clock that was set back, is not.
func isWithin(_ span: TimeInterval, of date: Date, now: Date) -> Bool {
    let age = now.timeIntervalSince(date)
    return age >= 0 && age < span
}

/// Per-account 429 backoff: 3 -> 6 -> 12 -> 15 minutes, holding at 15. Any 2xx resets to rung 0.
struct BackoffLadder: Sendable {
    private static let stepsMinutes: [Int] = [3, 6, 12, 15]
    static let longest = TimeInterval(stepsMinutes.max()! * 60)
    private var rungIndex = 0

    mutating func advance() -> TimeInterval {
        let minutes = Self.stepsMinutes[rungIndex]
        rungIndex = min(rungIndex + 1, Self.stepsMinutes.count - 1)
        return TimeInterval(minutes * 60)
    }

    mutating func reset() {
        rungIndex = 0
    }
}
