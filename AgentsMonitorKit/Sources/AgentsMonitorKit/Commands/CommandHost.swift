import Darwin
import Foundation

public struct CommandChange: Sendable {
    public let before: CommandState
    public let after: CommandState
    /// Resolved folder paths are transient. They never enter saved command state.
    public var additions: [UUID: String] = [:]
}

public enum CommandSecret: Sendable {
    case ntfyToken, ntfyFallback, anthropic

    /// Metadata only, for the live app's wiring. A made-up home can inject its own answer.
    public func livePresence() -> Bool? {
        let service: String
        switch self {
        case .ntfyToken: service = Ntfy.Secret.token.rawValue
        case .ntfyFallback: service = Ntfy.Secret.fallbackURL.rawValue
        case .anthropic: service = AnthropicSpend.adminService
        }
        return KeychainService.ownedItemExists(service: service)
    }
}

@MainActor
public protocol CommandHost: AnyObject {
    func state() -> CommandState
    func commit(_ change: CommandChange) async throws
    func refresh() async
    func requestRefresh() -> Task<Void, Never>
    /// The last days as the app holds them, for "full at this pace".
    func recentSamples() -> [UsageSample]
    func readFolder(_ path: String, provider: Provider) async throws -> Account?
    func ownLoginKept(_ accountID: UUID) async -> Bool?
    func planImport(_ file: AccountFile, choices: AccountImportChoices) throws -> AccountImportPlan
    func applyImport(_ plan: AccountImportPlan, makeID: () -> UUID) throws
    func exportAccounts() throws -> String
    func appSwitch(_ key: CommandAppSwitch) -> Bool?
    func setAppSwitch(_ key: CommandAppSwitch, _ value: Bool) throws
}

public extension CommandHost {
    func requestRefresh() -> Task<Void, Never> { Task { await refresh() } }
    func recentSamples() -> [UsageSample] { [] }

    func appSwitch(_ key: CommandAppSwitch) -> Bool? { state().settings[key.key]?.bool }

    func setAppSwitch(_ key: CommandAppSwitch, _ value: Bool) throws {
        throw CommandFailure.invalid("This app switch is unavailable.")
    }
}

@MainActor
public final class StoreCommandHost: CommandHost {
    private let store: AppStore
    private let version: String
    private let home: String
    private let now: () -> Date
    private let settingsPath: String?
    private let getSwitch: (CommandAppSwitch) -> Bool?
    private let putSwitch: (CommandAppSwitch, Bool) throws -> Void
    private let secretPresence: (CommandSecret) -> Bool?
    private let folderReader: ((String, Provider) async throws -> Account?)?
    private var requestedRefresh: Task<Void, Never>?

    public init(store: AppStore, version: String, home: String, now: @escaping () -> Date = Date.init,
                settingsPath: String? = nil, appSwitch: @escaping (CommandAppSwitch) -> Bool? = { _ in nil },
                setAppSwitch: @escaping (CommandAppSwitch, Bool) throws -> Void = { _, _ in
                    throw CocoaError(.featureUnsupported)
                }, secretPresence: @escaping (CommandSecret) -> Bool? = { _ in nil },
                readFolder: ((String, Provider) async throws -> Account?)? = nil) {
        self.store = store
        self.version = version
        self.home = home
        self.now = now
        self.settingsPath = settingsPath
        getSwitch = appSwitch
        putSwitch = setAppSwitch
        self.secretPresence = secretPresence
        folderReader = readFolder
    }

    public func state() -> CommandState {
        let switches = Dictionary(uniqueKeysWithValues: CommandAppSwitch.allCases.compactMap { key in appSwitch(key).map { (key, $0) } })
        var state = CommandState(store: store, version: version, now: now(), home: home, switches: switches,
                                 ntfyTokenSet: secretPresence(.ntfyToken), ntfyFallbackSet: secretPresence(.ntfyFallback),
                                 anthropicConnected: secretPresence(.anthropic), settingsPath: settingsPath)
        state.refreshing = state.refreshing || requestedRefresh != nil
        return state
    }

    public func appSwitch(_ key: CommandAppSwitch) -> Bool? { getSwitch(key) }
    public func setAppSwitch(_ key: CommandAppSwitch, _ value: Bool) throws { try putSwitch(key, value) }
    public func refresh() async {
        await store.refresh()
        await store.geminiPoll?.value  // it runs beside the poll
    }
    public func recentSamples() -> [UsageSample] { store.history.values.flatMap { $0 } }

    public func requestRefresh() -> Task<Void, Never> {
        if let requestedRefresh { return requestedRefresh }
        let task = Task {
            await refresh()
            requestedRefresh = nil
        }
        requestedRefresh = task
        return task
    }

    public func readFolder(_ path: String, provider: Provider) async throws -> Account? {
        if let folderReader { return try await folderReader(path, provider) }
        let home = self.home
        let path = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let folder = URL(fileURLWithPath: path)
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
        let alreadyAdded = store.accounts.contains { account in
            guard account.provider == provider, case .local(let oldPath) = account.kind else { return false }
            return URL(fileURLWithPath: oldPath).resolvingSymlinksInPath().path == path
        }
        if alreadyAdded { throw CommandFailure.invalid("This profile is already monitored.") }
        func regularOrMissing(_ path: String) -> Bool {
            var info = stat()
            if lstat(path, &info) == 0 { return info.st_mode & S_IFMT == S_IFREG }
            return errno == ENOENT
        }
        switch provider {
        case .codex:
            guard regularOrMissing(CodexAuthFile.path(configDir: path)) else { return nil }
            return AppStore.codexAccount(configDir: path)
        case .claude:
            guard regularOrMissing(path + "/.claude.json"),
                  path != AccountFile.homePrefix(home) + ".claude" || regularOrMissing(AccountFile.homePrefix(home) + ".claude.json") else { return nil }
            let credentials = store.credentialStore
            let services = KeychainService.serviceNames(forConfigDir: path, home: home)
            guard await credentials.hasCommandFolderLogin(services) else { return nil }
            let name = KeychainService.claudeEmail(configDir: path, home: home) ?? folder.lastPathComponent
            return Account(name: name, kind: .local(configDirPath: path))
        case .gemini, .openrouter:
            return nil
        }
    }

    public func ownLoginKept(_ accountID: UUID) async -> Bool? {
        await store.credentialStore.commandOwnLoginKept(accountID)
    }

    public func planImport(_ file: AccountFile, choices: AccountImportChoices) throws -> AccountImportPlan {
        store.planAccountImport(file, choices: choices, home: home)
    }

    public func applyImport(_ plan: AccountImportPlan, makeID: () -> UUID) throws {
        try store.applyCommandAccountImport(plan, makeID: makeID)
    }

    public func exportAccounts() throws -> String {
        try AccountFile.export(accounts: store.accounts, settings: store.settings, home: home).text
    }

    public func commit(_ change: CommandChange) async throws {
        let remaining = Set(change.after.accounts.map(\.id))
        let removed = Set(change.before.accounts.map(\.id)).subtracting(remaining)
        guard !removed.isEmpty else { try apply(change); return }
        let credentials = store.credentialStore
        let reserved = await credentials.reserveUnsignedForAccountUndo(Array(removed))
        do {
            guard reserved == removed else { throw CommandFailure.invalid("Remove it in the app.") }
            try apply(change)
        } catch {
            await credentials.finishAccountUndo(reserved: reserved, removed: [])
            throw error
        }
        await credentials.finishAccountUndo(reserved: reserved, removed: removed)
    }

    private func apply(_ change: CommandChange) throws {
        guard change.before.matches(state()) else { throw CommandFailure.changed }
        let before = change.before, after = change.after
        var settings = store.settings
        var switches: [(CommandAppSwitch, Bool)] = []
        var period = store.anthropicPeriod
        for entry in CommandSettings.entries {
            guard let value = after.settings[entry.key], value != before.settings[entry.key] else { continue }
            if let key = entry.switchKey, let on = value.bool { switches.append((key, on)) }
            else if entry.key == "keys.anthropicPeriod", let value = value.string.flatMap(AnthropicPeriod.init(rawValue:)) { period = value }
            else { entry.write?(&settings, value) }
        }

        let originals = Dictionary(store.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let profiles = Dictionary(before.accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var accounts = try after.accounts.map { profile in
            if var account = originals[profile.id], let previous = profiles[profile.id] {
                if profile.name != previous.name { account.name = profile.name }
                (account.placement, account.desktopAlerts, account.ntfyEnabled) = (profile.placement, profile.desktopAlerts, profile.ntfyAlerts)
                return account
            }
            guard let folder = change.additions[profile.id] else { throw CommandFailure.changed }
            return Account(id: profile.id, name: profile.name, kind: .local(configDirPath: folder), provider: profile.provider)
        }
        // A legacy provider the CLI does not expose still belongs to the app.
        for (index, account) in store.accounts.enumerated() where profiles[account.id] == nil {
            accounts.insert(account, at: min(index, accounts.count))
        }

        let oldKeys = Dictionary(store.openRouterKeys.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let oldLines = Dictionary(before.keys.map { ($0.ref, $0) }, uniquingKeysWith: { first, _ in first })
        var routerKeys: [OpenRouterKeyConfig] = []
        var anthropicPrefs = store.anthropicKeyPrefs
        for key in after.keys {
            if key.ref.provider == .openRouter {
                guard var config = oldKeys[key.ref.id] else { throw CommandFailure.changed }
                if key.name != oldLines[key.ref]?.name { config.nickname = key.name }
                (config.placement, config.counted) = (key.placement, key.counted)
                routerKeys.append(config)
            } else if let old = oldLines[key.ref], old.placement != key.placement || old.counted != key.counted {
                let prefs = KeyPrefs(placement: key.placement, counted: key.counted)
                anthropicPrefs[key.ref.id] = prefs == KeyPrefs() ? nil : prefs
            }
        }
        // A key that commands don't show stays where it was.
        for (index, key) in store.openRouterKeys.enumerated() where !CommandState.shows(key.id) {
            routerKeys.insert(key, at: min(index, routerKeys.count))
        }
        // Validate the save data before touching any settings or external switch.
        _ = try AppStore.encodeAccountImportState(accounts, settings)
        let encoder = JSONEncoder()
        _ = try encoder.encode(after.rules)
        _ = try encoder.encode(after.totals)
        _ = try encoder.encode(routerKeys)
        _ = try encoder.encode(anthropicPrefs)

        for (key, on) in switches { try setAppSwitch(key, on) }
        let pollChanged = settings.pollSeconds != store.settings.pollSeconds
        store.settings = settings
        store.anthropicPeriod = period
        store.replaceAccounts(with: accounts, changed: Array(change.additions.keys))
        store.openRouterKeys = routerKeys
        store.anthropicKeyPrefs = anthropicPrefs
        store.keyMemory.newHidden.removeAll { ref in after.keys.contains { $0.ref == ref && $0.placement != .hidden } }
        store.spendGroups = after.totals
        store.spendRules = after.rules
        store.save()
        if pollChanged { store.rescheduleCommandPolling() }
    }
}

extension CommandState {
    /// False when something a command can have been based on changed. Numbers and how a check went change
    /// with every check and no command writes them.
    func matches(_ other: Self) -> Bool { basis == other.basis }

    private var basis: Self {
        var state = self
        (state.savedAt, state.lastAt, state.refreshing, state.balance) = (.distantPast, nil, false, nil)
        for i in state.accounts.indices {
            (state.accounts[i].numbers, state.accounts[i].retryAt, state.accounts[i].error) = (nil, nil, nil)
            // Only a login that needs the user counts; the rest is how the last check went.
            if !state.accounts[i].state.needsUser { state.accounts[i].state = .ok }
        }
        state.sources = .init()
        for i in state.keys.indices {
            (state.keys[i].today, state.keys[i].week, state.keys[i].month) = (nil, nil, nil)
            (state.keys[i].stale, state.keys[i].error) = (false, nil)
        }
        return state
    }
}
