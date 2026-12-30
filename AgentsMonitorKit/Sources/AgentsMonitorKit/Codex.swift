import Foundation
import os

// MARK: - Credentials

/// Codex keeps its OAuth lineage in `<CODEX_HOME>/auth.json` (mode 600), not in the keychain —
/// so unlike Claude there is no consent prompt and no `/usr/bin/security` fallback to arrange.
///
/// The token is **never refreshed here**, for the same reason the Claude local path doesn't:
/// OpenAI rotates the refresh token on use, so spending it would invalidate the copy on disk and
/// force `codex login`. The file is re-read on every poll instead — the CLI writes a fresh token
/// back whenever it runs — and a 401 surfaces as `.needsReauth`.
enum CodexAuthFile {
    static let fileName = "auth.json"

    static func path(configDir: String) -> String {
        "\(configDir)/\(fileName)"
    }

    /// BLOCKING file read — call off-main, as `CredentialStore` does.
    static func accessToken(configDir: String) throws -> String {
        let root = try json(configDir: configDir)
        guard let tokens = root["tokens"] as? [String: Any] else {
            // `auth_mode: apikey` logins have no ChatGPT tokens and no usage to report.
            throw CredentialError.notFound
        }
        guard let token = tokens["access_token"] as? String, !token.isEmpty else {
            throw CredentialError.badPayload
        }
        return token
    }

    /// `tokens.account_id` — the `chatgpt-account-id` header the usage endpoint expects.
    static func accountId(configDir: String) -> String? {
        guard let root = try? json(configDir: configDir),
              let tokens = root["tokens"] as? [String: Any] else { return nil }
        return tokens["account_id"] as? String
    }

    /// Signed-in address, read from the `id_token` claims — used to label the account. Claims
    /// only, no signature check: this is a display string, never an authorization decision.
    static func email(configDir: String) -> String? {
        guard let root = try? json(configDir: configDir),
              let tokens = root["tokens"] as? [String: Any],
              let idToken = tokens["id_token"] as? String else { return nil }
        return jwtClaims(idToken)?["email"] as? String
    }

    static func exists(configDir: String) -> Bool {
        FileManager.default.fileExists(atPath: path(configDir: configDir))
    }

    private static func json(configDir: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: path(configDir: configDir))
        guard let data = try? Data(contentsOf: url) else { throw CredentialError.notFound }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CredentialError.badPayload
        }
        return root
    }

    static func jwtClaims(_ jwt: String) -> [String: Any]? {
        let segments = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count >= 2 else { return nil }
        var base64 = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return claims
    }
}

// MARK: - Usage client

/// GET `https://chatgpt.com/backend-api/codex/usage` — the same numbers `codex` shows in its
/// status line, without spending a model call to see them. `chatgpt-account-id` and `originator`
/// mirror what the CLI sends.
public struct CodexUsageClient: Sendable {
    public static let userAgent = "codex_cli_rs/0.153.2"
    private static let endpoint = URL(string: "https://chatgpt.com/backend-api/codex/usage")!
    private static let log = Logger(subsystem: "com.roy.agentsmonitor", category: "http")

    private let session: URLSession

    public init(session: URLSession = UsageClient.noCacheSession) {
        self.session = session
    }

    public func fetch(accessToken: String, accountId: String?) async throws -> UsageSnapshot {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("codex_cli_rs", forHTTPHeaderField: "originator")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let accountId {
            request.setValue(accountId, forHTTPHeaderField: "chatgpt-account-id")
        }
        request.timeoutInterval = 10

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UsageError.unreachable(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw UsageError.transport("no response")
        }
        switch http.statusCode {
        case 200..<300:
            break
        case 401, 403:
            Self.log.error("codex usage endpoint \(http.statusCode) unauthorized")
            throw UsageError.unauthorized
        case 429:
            Self.log.error("codex usage endpoint 429 rate-limited")
            throw UsageError.rateLimited
        default:
            Self.log.error("codex usage endpoint HTTP \(http.statusCode)")
            throw UsageError.http(http.statusCode)
        }

        do {
            return try UsageSnapshot.decodeCodex(data)
        } catch {
            throw UsageError.decode(String(describing: error))
        }
    }
}

// MARK: - Decoding

public extension UsageSnapshot {
    /// Maps the Codex payload onto the same windows the rest of the app already understands:
    /// the 5-hour limit decodes as `session`, the weekly one as `weekly_all`, a monthly one as `monthly`.
    /// That keeps the menu bar metrics, the blocked dot, pacing and the alert engine working untouched.
    /// The window's own length decides, not its place: plans with only a weekly limit (Pro, Business
    /// Premium since December 2026) send it as `primary_window`.
    ///
    /// ChatGPT chat and Codex share these windows, and so does Skydive on some plans (`sharedUse`): one pool, one row.
    /// `credits` is a *remaining* balance, not an amount spent, so it is a line of its own, never `SpendInfo`.
    /// Every field is optional: what is missing or has another type is left out, never guessed.
    static func decodeCodex(_ data: Data, fetchedAt: Date = Date()) throws -> UsageSnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UsageDecodeError.invalidPayload
        }
        let rateLimit = root["rate_limit"] as? [String: Any]
        let windows = [("session", rateLimit?["primary_window"]), ("weekly_all", rateLimit?["secondary_window"])]
            .compactMap { place, raw -> LimitInfo? in
                let dict = raw as? [String: Any]
                return codexWindow(dict, kind: codexKind(seconds: dict?["limit_window_seconds"], place: place), now: fetchedAt)
            }
        // Two windows of one kind would share a row, a history line and an alert key: the fuller one stands for both.
        var limits = ["session", "weekly_all", "monthly"].compactMap { kind in
            windows.filter { $0.kind == kind }.max { $0.percent < $1.percent }
        }
        if let review = codexWindow(root["code_review_rate_limit"] as? [String: Any], kind: "code_review", now: fetchedAt) {
            limits.append(review)
        }
        limits += additionalLimits(root["additional_rate_limits"], now: fetchedAt)
        var notes: [String] = []
        let control = root["spend_control"] as? [String: Any]
        if let cap = control?["individual_limit"] as? [String: Any], let (limit, note) = workspaceLimit(cap, now: fetchedAt) {
            limits.append(limit)
            note.map { notes.append($0) }
        } else if control?["reached"] as? Bool == true {
            notes.append("Your workspace's spending limit is reached.")
        }
        var snapshot = UsageSnapshot(limits: limits, spend: nil, fetchedAt: fetchedAt)
        snapshot.plan = root["plan_type"] as? String
        snapshot.creditsLeft = creditsLeft(root["credits"] as? [String: Any])
        snapshot.workspaceBlocked = control?["reached"] as? Bool == true
        snapshot.roomOutsideLimits = snapshot.workspaceBlocked ? false : creditsRemain(root["credits"] as? [String: Any])
        snapshot.notes = notes
        snapshot.resets = savedResets(root["rate_limit_reset_credits"] as? [String: Any])
        return snapshot
    }

    /// Limits for one model or feature, beside the shared ones. They never block: the rest keeps working.
    private static func additionalLimits(_ raw: Any?, now: Date) -> [LimitInfo] {
        let all = (raw as? [Any] ?? []).flatMap { entry -> [LimitInfo] in
            guard let entry = entry as? [String: Any],
                  let sent = [entry["limit_name"], entry["metered_feature"]].lazy.compactMap({ $0 as? String }).first(where: { !$0.isEmpty })
            else { return [] }
            // "codex_other" is OpenAI's code, not a name.
            let name = sent.contains("_") ? sent.replacingOccurrences(of: "_", with: " ").capitalized : sent
            let rate = entry["rate_limit"] as? [String: Any]
            return [("session", rate?["primary_window"]), ("weekly_all", rate?["secondary_window"])].compactMap { place, raw in
                let dict = raw as? [String: Any]
                let kind = codexKind(seconds: dict?["limit_window_seconds"], place: place)
                return codexWindow(dict, kind: kind == "weekly_all" ? "weekly_scoped" : kind + "_scoped", name: name, now: now)
            }
        }
        // One row per name and window, the fuller one, in the order sent.
        var seen = Set<String>()
        return all.filter { seen.insert($0.id).inserted }.map { first in
            all.filter { $0.id == first.id }.max { $0.percent < $1.percent } ?? first
        }
    }

    /// The cap a workspace admin set for this person: a percent row, and its amounts as a line.
    private static func workspaceLimit(_ cap: [String: Any], now: Date) -> (LimitInfo, String?)? {
        let (limit, used) = (decimal(cap["limit"]), decimal(cap["used"]))
        guard let percent = decimal(cap["used_percent"]) ?? decimal(cap["remaining_percent"]).map({ 100 - $0 })
                ?? limit.flatMap({ l in l > 0 ? used.map { $0 / l * 100 } : nil }) else { return nil }
        let row = codexWindow(["used_percent": percent as NSDecimalNumber, "reset_at": cap["reset_at"] as Any], kind: "workspace_limit", now: now)
        // An unknown unit gets no amounts: "40" of what?
        let unit = cap["unit"] as? String ?? "credit"
        guard let row else { return nil }
        guard let limit, let used, ["credit", "usd"].contains(unit) else { return (row, nil) }
        return (row, unit == "usd" ? "Workspace limit: $\(plain(used)) of $\(plain(limit)) used."
                                   : "Workspace limit: \(plain(used)) of \(plain(limit)) credits used.")
    }

    private static func creditsLeft(_ credits: [String: Any]?) -> String? {
        if credits?["unlimited"] as? Bool == true { return "Unlimited" }
        guard credits?["has_credits"] as? Bool == true else { return nil }
        let left = decimal(credits?["balance"]).map(plain) ?? "Available, amount not given"
        return credits?["overage_limit_reached"] as? Bool == true ? left + " · limit reached" : left
    }

    private static func creditsRemain(_ credits: [String: Any]?) -> Bool? {
        if credits?["unlimited"] as? Bool == true { return true }
        guard let has = credits?["has_credits"] as? Bool else { return nil }
        return has && credits?["overage_limit_reached"] as? Bool != true && decimal(credits?["balance"]).map { $0 > 0 } != false
    }

    /// Saved limit resets: the answer has only counts, no dates.
    private static func savedResets(_ raw: [String: Any]?) -> [LimitReset] {
        guard let left = (raw?["available_count"] as? NSNumber)?.intValue, left > 0 else { return [] }
        let now = (raw?["applicable_available_count"] as? NSNumber)?.intValue
        return [LimitReset(id: "openai", label: "Each one refills the plan's limits once", left: left, expiresAt: nil, usableNow: now.map { $0 > 0 } ?? true)]
    }

    /// Amounts come as strings ("9.99"), sometimes as numbers.
    private static func decimal(_ raw: Any?) -> Decimal? {
        let text = (raw as? String) ?? (raw as? NSNumber)?.stringValue
        return text.flatMap { t in
            t.range(of: #"^-?\d{1,15}(\.\d+)?$"#, options: .regularExpression) == nil ? nil : Decimal(string: t, locale: Locale(identifier: "en_US_POSIX"))
        }
    }

    /// At most two decimals, no thousands separators to misread: "1234.5".
    private static func plain(_ value: Decimal) -> String {
        var (value, rounded) = (value, Decimal())
        NSDecimalRound(&rounded, &value, 2, .plain)
        return rounded.description
    }

    /// Which limit a window of this length is; without a length, the place it came in says.
    private static func codexKind(seconds: Any?, place: String) -> String {
        guard let seconds = (seconds as? NSNumber)?.doubleValue, seconds > 0 else { return place }
        return seconds < 86400 ? "session" : seconds < 14 * 86400 ? "weekly_all" : "monthly"
    }

    private static func codexWindow(_ dict: [String: Any]?, kind: String, name: String? = nil, now: Date) -> LimitInfo? {
        guard let dict, let usedPercent = (dict["used_percent"] as? NSNumber)?.doubleValue else { return nil }
        let percent = Int(min(max(usedPercent, 0), 100).rounded())
        let windowSeconds = (dict["limit_window_seconds"] as? NSNumber)?.doubleValue

        // `reset_at` is epoch seconds; `reset_after_seconds` is the same instant expressed as a
        // countdown. Prefer the absolute one — the relative one drifts with response latency.
        var resetsAt: Date?
        if let epoch = (dict["reset_at"] as? NSNumber)?.doubleValue {
            resetsAt = Date(timeIntervalSince1970: epoch)
        } else if let after = (dict["reset_after_seconds"] as? NSNumber)?.doubleValue {
            resetsAt = now.addingTimeInterval(after)
        }
        if let date = resetsAt, now >= date { resetsAt = nil }   // same rule as the Claude path

        return LimitInfo(kind: kind, group: nil, percent: percent,
                         severity: codexSeverity(percent: percent),
                         resetsAt: resetsAt, modelDisplayName: name, isActive: true,
                         windowSeconds: windowSeconds)
    }

    /// Anthropic's usage endpoint grades each window for us; OpenAI's does not, so grade it here.
    /// The cutoffs match what Anthropic returns (observed: 81% warning, 95% critical) so the two
    /// providers' rows mean the same thing side by side. Alerting uses the user's own thresholds
    /// and ignores this grade (AlertEngine.evaluateLimit).
    internal static func codexSeverity(percent: Int) -> Severity {
        switch percent {
        case 95...: return .critical
        case 75...: return .warning
        default: return .normal
        }
    }
}

// MARK: - What an OpenAI number covers

public extension UsageSnapshot {
    /// Plans whose one weekly allowance ChatGPT chat, Codex and Skydive share (OpenAI's help pages, December 2026).
    private static let skydiveSharedPlans: Set<String> = ["pro", "prolite", "promax", "self_serve_business_prolite"]
    /// The Skydive holiday offer on Plus and Business Standard ends 2 January 2027, 10:00 Pacific.
    private static let skydiveOfferEnds = Date(timeIntervalSince1970: 1_798_912_800)

    /// The products that draw from the shared windows, for the line under the account's name. Only what OpenAI documents
    /// for the plan; a plan this version doesn't know says "Codex", which is where the numbers come from.
    var openAICoverage: String {
        switch plan {
        case let plan? where Self.skydiveSharedPlans.contains(plan) && !limits.contains { $0.kind == "session" }: return "Chat, Codex, Skydive"
        case "team": return "Chat, Codex"
        default: return "Codex"
        }
    }

    /// The same in sentences, for the open card. The Skydive line changes by itself when the offer ends.
    func openAINotes(now: Date = Date()) -> [String] {
        switch openAICoverage {
        case "Chat, Codex, Skydive":
            return ["ChatGPT chat, Codex and Skydive share this one allowance. OpenAI sends no split between them."]
        case "Chat, Codex":
            return ["ChatGPT chat and Codex share this one allowance. OpenAI sends no split between them.", Self.skydiveNote(now)]
        default:
            return plan == "plus" ? ["ChatGPT chat counts here too once OpenAI has turned on shared usage for the account.", Self.skydiveNote(now)] : []
        }
    }

    private static func skydiveNote(_ now: Date) -> String {
        now < skydiveOfferEnds
            ? "Skydive has its own free 60 minutes a week until Jan 2, 2027, where offered. OpenAI sends no number for it."
            : "OpenAI sends no separate Skydive number for this plan."
    }
}
