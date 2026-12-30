// OAuth refresh-grant endpoint/params and writeback-merge logic adapted from
// Claude-Usage-Tracker's ClaudeCodeSyncService (docs/reference-ccsync.swift, vendored
// copy), MIT License:
//
//   Copyright (c) Claude-Usage-Tracker contributors
//   Permission is hereby granted, free of charge, to any person obtaining a copy of
//   this software and associated documentation files, to deal in the Software without
//   restriction, including without limitation the rights to use, copy, modify, merge,
//   publish, distribute, sublicense, and/or sell copies of the Software, subject to
//   inclusion of this notice in all copies or substantial portions of the Software.
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.

import Foundation
import os

public enum CredentialError: Error, Equatable {
    case notFound            // -> .notLoggedIn
    case denied              // consent refused; 30-min negative cache
    case badPayload
    case refreshFailed(Int)  // the server refused the login for good, or it can't renew itself (-1) -> .needsCredentialsRepaste (remote only)
}

/// Where logins are read and kept: the Keychain, or a test's own box.
public struct LoginItems: Sendable {
    var read: @Sendable (String) throws -> Data
    var write: @Sendable (Data, String) throws -> Void
    var delete: @Sendable (String) -> Bool
    var exists: @Sendable (String) -> Bool? = { _ in nil }

    static let empty = LoginItems(read: { _ in throw CredentialError.notFound },
                                  write: { _, _ in throw CredentialError.denied },
                                  delete: { _ in false }, exists: { _ in false })

    public static let keychain = LoginItems(read: { try KeychainService.readPayload(service: $0) },
                                            write: { try KeychainService.writeOwnedPayload($0, service: $1) },
                                            delete: { KeychainService.deleteOwnedPayload(service: $0) },
                                            exists: { KeychainService.ownedItemExists(service: $0) })
}

/// Local vs remote policy. Local credentials are owned by Claude Code on this Mac and are
/// **never** refreshed here — refreshing would consume the CLI's single-use refresh token
/// and force it to `/login` (ccsync:1012). Remote credentials are owned by us; we refresh
/// and write the rotated lineage back before returning. A renewal uses up the saved refresh token, so its
/// answer is the only copy of the login: it runs to its end whoever stops waiting, and what the Keychain
/// doesn't take is kept in memory and saved later. All use of one account's login goes through one store.
public actor CredentialStore {
    private let session: URLSession
    private let home: String
    private var negativeCacheUntil: [UUID: Date] = [:]
    /// A renewed login the Keychain did not take yet: the only copy, the saved one is used up.
    private var unsaved: [UUID: Data] = [:]
    /// The renewal under way, one per login.
    private var renewals: [UUID: Task<String, Error>] = [:]
    /// The token handed out last, and the one a login got when the server had refused it before its time.
    private var given: [UUID: String] = [:]
    private var renewedEarly: [UUID: String] = [:]
    /// How long a token renewed by this run lasts, by a clock nobody sets: the saved end time is the server's, the Mac's clock may be wrong.
    private var lasts: [UUID: (token: String, until: ContinuousClock.Instant)] = [:]
    /// Logins being saved or deleted now.
    private var changing = 0
    /// An import undo checks and reserves IDs on this actor before removing them on the main actor.
    private var remoteSaves: [UUID: Int] = [:]
    private var accountUndoReserved: Set<UUID> = []
    private var accountUndoRemoved: Set<UUID> = []
    /// The app is quitting: a renewal begun now would be cut short.
    private var closing = false

    private static let oauthRefreshURL = URL(string: "https://platform.claude.com/v1/oauth/token")!
    private static let defaultOAuthClientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    private static let refreshLeewaySeconds: TimeInterval = 60
    private static let log = Logger(subsystem: "com.roy.agentsmonitor", category: "credentials")
    private static let negativeCacheDuration: TimeInterval = 30 * 60

    private let items: LoginItems
    /// How long a usage check waits for a renewal.
    private let patience: TimeInterval
    /// How long the server may take over a renewal, and how long quitting tries again to save what the Keychain refuses.
    static let renewalLimit: TimeInterval = 60, saveLimit: TimeInterval = 10
    /// The longest `finish` may take, with some room for a Keychain that answers slowly.
    public static let finishLimit = renewalLimit + saveLimit + 10

    /// Not public: the app has one, `AppStore.credentialStore`. A second one would not know of a renewal under way and could lose the login.
    init(session: URLSession = .shared, items: LoginItems = .keychain, patience: TimeInterval = 10,
         home: String = NSHomeDirectory()) {
        self.session = session
        self.home = home
        self.items = items
        self.patience = patience
    }

    /// `after401`: the server refused the token handed out last.
    public func accessToken(for account: Account, after401: Bool = false) async throws -> String {
        if account.provider == .codex {
            guard case .local(let configDirPath) = account.kind else {
                // Remote (pasted-credentials) accounts are a Claude-only path — the Codex token
                // lives in a file we read directly, so there is nothing to paste.
                throw CredentialError.notFound
            }
            return try CodexAuthFile.accessToken(configDir: configDirPath)
        }
        switch account.kind {
        case .local(let configDirPath):
            if let until = negativeCacheUntil[account.id], isWithin(Self.negativeCacheDuration, of: until.addingTimeInterval(-Self.negativeCacheDuration), now: Date()) {
                throw CredentialError.denied
            }
            do {
                var payloads: [Data] = []
                for service in KeychainService.serviceNames(forConfigDir: configDirPath, home: home) {
                    do { payloads.append(try items.read(service)) }
                    catch CredentialError.notFound { continue }
                }
                guard let data = Self.freshestLogin(payloads) else { throw CredentialError.notFound }
                guard let token = Self.accessToken(from: data) else { throw CredentialError.badPayload }
                // Never send a token we know is dead: the endpoint answers expired tokens with
                // 429 (not 401), which reads as "throttled" forever instead of "log in again".
                if let raw = Self.rawExpiresAt(from: data),
                   Date().timeIntervalSince1970 >= Self.expiresAtSeconds(rawExpiresAt: raw) {
                    throw UsageError.unauthorized
                }
                return token
            } catch CredentialError.denied {
                Self.log.error("keychain denied for \(account.name, privacy: .public) — negative-caching 30m")
                negativeCacheUntil[account.id] = Date().addingTimeInterval(Self.negativeCacheDuration)
                throw CredentialError.denied
            }

        case .remote:
            return try await ownLogin(account, after401: after401)
        }
    }

    private func ownLogin(_ account: Account, after401: Bool) async throws -> String {
        let id = account.id
        guard !accountUndoReserved.contains(id), !accountUndoRemoved.contains(id) else { throw CredentialError.notFound }
        if let running = renewals[id] { return try await waiting(for: running) }
        saveLate(id)
        let data = try unsaved[id] ?? savedLogin(account)
        guard let token = Self.accessToken(from: data) else { throw CredentialError.badPayload }
        // Renewed while the clock ran ahead, a login claims to last longer than it does. The server's word counts, once per login.
        let refused = after401 && token == given[id] && token != renewedEarly[id]
        // No expiry info in the payload = assume valid (mirrors ccsync).
        let expiry = Self.rawExpiresAt(from: data).map(Self.expiresAtSeconds(rawExpiresAt:)) ?? .infinity
        let valid = if let known = lasts[id], known.token == token { ContinuousClock.now < known.until - .seconds(Self.refreshLeewaySeconds) }
            else { Date().timeIntervalSince1970 < expiry - Self.refreshLeewaySeconds }
        if !refused, valid {
            given[id] = token
            return token
        }

        guard let refreshToken = Self.refreshToken(from: data), !refreshToken.isEmpty else {
            Self.log.error("remote \(account.name, privacy: .public): payload has no refreshToken")
            throw CredentialError.refreshFailed(-1)
        }
        guard !closing else { throw UsageError.transport("quitting") }
        // A Keychain that takes the login as it is will take the new one. If not, better an old login than a new one lost.
        if unsaved[id] == nil {
            do { try items.write(data, KeychainService.ownedServiceName(accountId: id)) } catch { throw CredentialError.denied }
        }
        Self.log.info("remote \(account.name, privacy: .public): token \(refused ? "refused" : "expired", privacy: .public), running refresh grant")
        let renewal = Task { try await renew(id, data, refreshToken, early: refused) }
        renewals[id] = renewal
        return try await waiting(for: renewal)
    }

    private func savedLogin(_ account: Account) throws -> Data {
        let service = KeychainService.ownedServiceName(accountId: account.id)
        do {
            return try items.read(service)
        } catch CredentialError.notFound {
            // Pre-rename item name. Migrate it across rather than making the user re-paste.
            let legacy = try items.read(KeychainService.legacyOwnedServiceName(accountId: account.id))
            try items.write(legacy, service)
            Self.log.info("migrated remote credentials for \(account.name, privacy: .public) to the new keychain item")
            return legacy
        }
    }

    private func renew(_ id: UUID, _ data: Data, _ refreshToken: String, early: Bool) async throws -> String {
        defer { renewals[id] = nil }
        let (refreshed, at) = try await performRefresh(refreshToken: refreshToken)
        // From here on the saved login is used up: into memory first, so that nothing that goes wrong with the Keychain loses the new one.
        guard let merged = Self.mergeCredentials(cliJSON: data, refreshed: refreshed, now: at) else { throw CredentialError.badPayload }
        unsaved[id] = merged
        saveLate(id)
        given[id] = refreshed.access_token
        lasts[id] = (refreshed.access_token, .now + .seconds(refreshed.expires_in))
        if early { renewedEarly[id] = refreshed.access_token }
        return refreshed.access_token
    }

    private func saveLate(_ id: UUID) {
        guard let data = unsaved[id] else { return }
        do {
            try items.write(data, KeychainService.ownedServiceName(accountId: id))
            unsaved[id] = nil
        } catch {  // tried again at the next check; until then it is used from memory
            Self.log.error("remote \(id, privacy: .public): the keychain didn't take the renewed login, keeping it in memory")
        }
    }

    /// The renewal's token, or a failed check after `patience`; the renewal goes on.
    private func waiting(for renewal: Task<String, Error>) async throws -> String {
        let patience = self.patience
        let first = FirstAnswer<String>()
        return try await withCheckedThrowingContinuation { continuation in
            Task { first.resume(continuation, with: await renewal.result) }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000))
                first.resume(continuation, with: .failure(UsageError.transport("timed out")))
            }
        }
    }

    /// A renewal under way ends before its login is replaced or deleted: it would save itself over that.
    private func settled(_ id: UUID) async {
        while let running = renewals[id] { _ = await running.result }
    }

    /// Validates the pasted blob parses and carries an access token, then stores it in our
    /// own keychain item. Never touches `UserDefaults`, never logs the payload. With nothing overwritten it throws
    /// `badPayload` when there is no access token, or when the login can't renew itself but would replace one (`replacing`).
    public func storeRemoteCredentials(_ json: Data, accountId: UUID, replacing: Bool = false) async throws {
        guard Self.accessToken(from: json)?.isEmpty == false, !replacing || Self.canRenew(json) else { throw CredentialError.badPayload }
        guard !accountUndoReserved.contains(accountId), !accountUndoRemoved.contains(accountId) else { throw CredentialError.notFound }
        changing += 1
        remoteSaves[accountId, default: 0] += 1
        defer {
            changing -= 1
            if remoteSaves[accountId] == 1 { remoteSaves[accountId] = nil }
            else { remoteSaves[accountId, default: 1] -= 1 }
        }
        await settled(accountId)
        try items.write(json, KeychainService.ownedServiceName(accountId: accountId))
        (unsaved[accountId], given[accountId], renewedEarly[accountId]) = (nil, nil, nil)
    }

    func hasCommandFolderLogin(_ services: [String]) -> Bool {
        let payloads = services.compactMap { try? items.read($0) }
        return Self.loginStatus(payloads: payloads) != .none
    }

    /// Metadata only, including a login whose latest contents are still being saved.
    func commandOwnLoginKept(_ id: UUID) -> Bool? {
        if accountUndoReserved.contains(id) || remoteSaves[id] != nil || renewals[id] != nil || unsaved[id] != nil { return true }
        let current = items.exists(KeychainService.ownedServiceName(accountId: id))
        let legacy = items.exists(KeychainService.legacyOwnedServiceName(accountId: id))
        if current == true || legacy == true { return true }
        return current == false && legacy == false ? false : nil
    }

    /// Unknown presence counts as a sign-in. No payload is read or changed.
    func reserveUnsignedForAccountUndo(_ ids: [UUID]) -> Set<UUID> {
        let unsigned = Set(ids.filter { commandOwnLoginKept($0) == false })
        accountUndoReserved.formUnion(unsigned)
        return unsigned
    }

    func finishAccountUndo(reserved: Set<UUID>, removed: Set<UUID>) {
        accountUndoReserved.subtract(reserved)
        // A sign-in already in flight may reach the store after undo has removed its account.
        accountUndoRemoved.formUnion(removed)
    }

    /// The login has a token to renew itself with.
    public static func canRenew(_ login: Data) -> Bool { refreshToken(from: login)?.isEmpty == false }

    /// Which of these accounts already has this login (by the token that renews it, else the access token).
    public func holder(of login: Data, among accounts: [UUID]) -> UUID? {
        let field = Self.canRenew(login) ? Self.refreshToken(from:) : Self.accessToken(from:)
        guard let token = field(login) else { return nil }
        return accounts.first { id in
            // Can't be read: nothing to compare with.
            (unsaved[id] ?? (try? items.read(KeychainService.ownedServiceName(accountId: id)))).flatMap(field) == token
        }
    }

    /// Which of these profile folders holds this very login for Claude Code.
    public func folder(with login: Data, among folders: [String]) -> String? {
        let mine = Set([Self.accessToken(from: login), Self.refreshToken(from: login)].compactMap { $0 }.filter { !$0.isEmpty })
        return folders.first { folder in
            KeychainService.serviceNames(forConfigDir: folder, home: home).contains { service in
                guard let data = try? items.read(service) else { return false }  // can't be read: nothing to compare with
                return [Self.accessToken(from: data), Self.refreshToken(from: data)].contains { $0.map(mine.contains) ?? false }
            }
        }
    }

    /// Deletes the account's own login; true when nothing is left.
    public func remove(accountId: UUID) async -> Bool {
        changing += 1
        defer { changing -= 1 }
        await settled(accountId)
        (unsaved[accountId], given[accountId], renewedEarly[accountId]) = (nil, nil, nil)
        return items.delete(KeychainService.ownedServiceName(accountId: accountId))
    }

    /// Ends when no login is being renewed, saved or deleted; what the Keychain refuses is tried again for `saveLimit`. Quitting waits for it: a
    /// renewal cut short can cost the login.
    public func finish() async {
        closing = true
        while !renewals.isEmpty || changing > 0 { try? await Task.sleep(nanoseconds: 50_000_000) }
        let end = ContinuousClock.now + .seconds(Self.saveLimit)
        for id in Array(unsaved.keys) { saveLate(id) }
        while !unsaved.isEmpty, .now < end {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            for id in Array(unsaved.keys) { saveLate(id) }
        }
    }

    /// Ends when every login is saved, however long that takes: an update can wait, and the app goes on meanwhile.
    /// What the Keychain refuses is tried again every `retry` seconds; not more often, a locked one may ask for the password each time.
    public func allSaved(retry: TimeInterval = 30) async {
        var next = ContinuousClock.now
        while !renewals.isEmpty || changing > 0 || !unsaved.isEmpty {
            if !unsaved.isEmpty, .now >= next {
                for id in Array(unsaved.keys) { saveLate(id) }
                next = .now + .seconds(retry)
            } else {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    public func clearNegativeCache(accountId: UUID) {
        negativeCacheUntil[accountId] = nil
    }

    // MARK: - Network (never exercised in tests — see the two pure helpers below instead)

    struct RefreshResponse: Decodable, Equatable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Int
        let token_type: String?

        init(access_token: String, refresh_token: String?, expires_in: Int, token_type: String?) {
            (self.access_token, self.refresh_token, self.expires_in, self.token_type) = (access_token, refresh_token, expires_in, token_type)
        }

        /// Only the access token has to be there. Without a usable end time the login counts for an hour: renewing it at every check would risk it.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            access_token = try c.decode(String.self, forKey: .access_token)
            guard !access_token.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .access_token, in: c, debugDescription: "empty") }
            let next = try? c.decodeIfPresent(String.self, forKey: .refresh_token)
            refresh_token = next?.isEmpty == false ? next : nil
            let seconds = (try? c.decodeIfPresent(Double.self, forKey: .expires_in)) ?? 0
            expires_in = seconds >= 1 && seconds < 1e10 ? Int(seconds) : 3600
            token_type = try? c.decodeIfPresent(String.self, forKey: .token_type)
        }
        private enum CodingKeys: String, CodingKey { case access_token, refresh_token, expires_in, token_type }
    }

    /// The answer and when the server gave it. `CredentialError` = the server refused the token. Everything else says nothing about it.
    private func performRefresh(refreshToken: String) async throws -> (RefreshResponse, Date) {
        let clientId = ProcessInfo.processInfo.environment["CLAUDE_CODE_OAUTH_CLIENT_ID"] ?? Self.defaultOAuthClientID
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "client_id", value: clientId),
        ]
        var request = URLRequest(url: Self.oauthRefreshURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((components.percentEncodedQuery ?? "").utf8)
        request.timeoutInterval = Self.renewalLimit  // longer than a check waits: see `waiting`

        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw UsageError.unreachable(error) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200:
            do {
                let date = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Date").flatMap(Self.httpDate)
                return (try JSONDecoder().decode(RefreshResponse.self, from: data), date ?? Date())
            }
            catch { throw UsageError.decode("renewal") }  // a hotel's sign-in page, for one
        case 429: throw UsageError.rateLimited
        // Only these two are the server's word on the login, and only in its own words. A 403, or a page instead of JSON, may be a firewall's.
        case 400, 401:
            guard (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] != nil else { throw UsageError.http(status) }
            throw CredentialError.refreshFailed(status)
        default: throw UsageError.http(status)
        }
    }

    private static func httpDate(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return format.date(from: text)
    }

    // MARK: - Pure helpers (unit-tested without network or keychain)

    /// `v > 1e12 ? v/1000 : v` — accepts an `expiresAt` in either milliseconds or seconds
    /// and returns seconds-since-epoch.
    static func expiresAtSeconds(rawExpiresAt: Double) -> Double {
        rawExpiresAt > 1e12 ? rawExpiresAt / 1000 : rawExpiresAt
    }

    /// The payload that expires last — the one the CLI is actually keeping fresh.
    static func freshest(_ payloads: [Data]) -> Data? {
        payloads.max { (rawExpiresAt(from: $0) ?? 0) < (rawExpiresAt(from: $1) ?? 0) }
    }

    /// The freshest payload that has a `claudeAiOauth.accessToken` key. An item holding only MCP logins is no login (`.notFound`, not "can't read"). A blanked login (empty token) is kept: it reads as expired.
    static func freshestLogin(_ payloads: [Data]) -> Data? {
        freshest(payloads.filter { accessToken(from: $0) != nil })
    }

    /// A folder's `/login` state from its Keychain payloads (the item can also hold only MCP logins).
    /// An expired access token means Claude Code isn't refreshing this login (a setup-token or API-key
    /// profile, or one not opened in hours) — reading it as a local account would show "expired".
    static func loginStatus(payloads: [Data], now: Date = Date()) -> ClaudeProfiles.LoginStatus {
        let logins = payloads.filter { !(accessToken(from: $0) ?? "").isEmpty }
        guard let data = freshest(logins) else { return .none }
        guard let raw = rawExpiresAt(from: data) else { return .live }
        return now.timeIntervalSince1970 < expiresAtSeconds(rawExpiresAt: raw) ? .live : .stale
    }

    /// Merges a refresh response into the existing `claudeAiOauth` payload, preserving every
    /// field the response doesn't touch. `expiresAt` is written in **milliseconds** (how
    /// Claude Code persists it). Sorted keys, never pretty-printed — embedded newlines have
    /// corrupted the stored payload under `security add-generic-password -w` on some builds.
    static func mergeCredentials(cliJSON: Data, refreshed: RefreshResponse, now: Date = Date()) -> Data? {
        guard let parsed = try? JSONSerialization.jsonObject(with: cliJSON) as? [String: Any],
              var oauth = parsed["claudeAiOauth"] as? [String: Any] else { return nil }
        var root = parsed

        oauth["accessToken"] = refreshed.access_token
        if let newRefreshToken = refreshed.refresh_token {
            oauth["refreshToken"] = newRefreshToken
        }
        oauth["expiresAt"] = Int64(now.timeIntervalSince1970 * 1000) + Int64(refreshed.expires_in) * 1000
        root["claudeAiOauth"] = oauth

        return try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    private static func accessToken(from cliJSON: Data) -> String? {
        oauthField(cliJSON, "accessToken") as? String
    }

    private static func refreshToken(from cliJSON: Data) -> String? {
        oauthField(cliJSON, "refreshToken") as? String
    }

    private static func rawExpiresAt(from cliJSON: Data) -> Double? {
        (oauthField(cliJSON, "expiresAt") as? NSNumber)?.doubleValue
    }

    private static func oauthField(_ cliJSON: Data, _ key: String) -> Any? {
        guard let root = try? JSONSerialization.jsonObject(with: cliJSON) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any] else { return nil }
        return oauth[key]
    }
}

/// Ends when `work` has, or after `seconds`; the work itself goes on.
public func waitAtMost(_ seconds: TimeInterval, for work: Task<Void, Never>) async {
    let first = FirstAnswer<Void>()
    try? await withCheckedThrowingContinuation { continuation in
        Task {
            await work.value
            first.resume(continuation, with: .success(()))
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            first.resume(continuation, with: .success(()))
        }
    }
}

/// The first of two answers wins.
private final class FirstAnswer<Answer: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var answered = false

    func resume(_ continuation: CheckedContinuation<Answer, Error>, with result: Result<Answer, Error>) {
        guard lock.withLock({ defer { answered = true }; return !answered }) else { return }
        continuation.resume(with: result)
    }
}
