import Foundation

/// Spend per Claude Console API key over the last 30 days. Needs an Admin API key (`sk-ant-admin…`).
/// The window is split at UTC midnight of yesterday (or earlier, at the cost report's `data_refreshed_at`).
/// The cost report fills recent hours late even behind its refresh mark (verified 2026-12-02: with the
/// mark at 18:04, the 17:00 hour held ~20% of its cost), so only whole days that ended over 24 h ago count:
/// - before the split: actual cost from `GET /v1/organizations/analytics/cost` (beta);
/// - from the split on: an estimate, hourly tokens from `GET /v1/organizations/usage_report/messages`
///   (about 30 min behind) priced with `AnthropicPricing`.
/// Key names come from `GET /v1/organizations/api_keys`.
public enum AnthropicSpend {
    public static let adminService = "AgentsMonitor-anthropic-admin"
    /// The recent estimate moves in hourly buckets that land ~30 min late; polling more often only spends rate limit.
    public static let pollInterval: TimeInterval = 15 * 60
}

public struct AnthropicKeySpend: Hashable, Sendable, Identifiable {
    public let id: String              // apikey_…
    public let name: String            // Console key name, or the id when the key is gone
    public let hint: String?           // masked, "sk-ant-api03-abc...wxyz"
    public let actualUSD: Double       // cost report, window start to `costThrough` (after discounts, before credits)
    public let estimatedUSD: Double    // tokens × list price, `costThrough` to `usageThrough`
    public var totalUSD: Double { actualUSD + estimatedUSD }
    public let active: Bool            // false: archived/expired/inactive, or gone from the key list
    /// This key's spend per UTC day, oldest first, today last (30 days); empty when the per-day cost could not be read.
    public let daily: [AnthropicDaySpend]
    /// Last 30 days by model, largest first, priced from token counts at list prices; empty when the usage report failed.
    public let models: [AnthropicModelUse]

    public init(id: String, name: String, hint: String?, actualUSD: Double, estimatedUSD: Double, active: Bool,
                daily: [AnthropicDaySpend] = [], models: [AnthropicModelUse] = []) {
        self.id = id; self.name = name; self.hint = hint; self.actualUSD = actualUSD; self.estimatedUSD = estimatedUSD; self.active = active
        self.daily = daily; self.models = models
    }

    /// UTC day / Monday week / month to date from `daily`, as of `now` (pass the snapshot's `fetchedAt`).
    /// nil when the per-day cost is missing or the window is rolling. `daily` holds 31 days, so month to date always fits.
    public func spend(in window: SpendWindow, now: Date) -> Double? {
        guard !window.isRolling, !daily.isEmpty else { return nil }
        let start = window.start(now: now)
        return daily.filter { $0.day >= start && $0.day <= now }.reduce(0) { $0 + $1.totalUSD }
    }
}

/// One model's share of a key's last 30 days: token counts from the usage report, `usd` = those tokens at list price.
public struct AnthropicModelUse: Hashable, Sendable {
    public let model: String
    public let usd: Double
    public let inputTokens: Double       // uncached input
    public let outputTokens: Double
    public let cacheReadTokens: Double
    public let cacheWriteTokens: Double

    public init(model: String, usd: Double, inputTokens: Double, outputTokens: Double, cacheReadTokens: Double, cacheWriteTokens: Double) {
        self.model = model; self.usd = usd; self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens; self.cacheWriteTokens = cacheWriteTokens
    }
    public var totalTokens: Double { inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens }
}

public struct AnthropicSpendSnapshot: Hashable, Sendable {
    public let keys: [AnthropicKeySpend]   // every active key plus any key that spent, largest total first
    public let costThrough: Date           // the split: actual cost before it, estimate from it
    public let usageThrough: Date?         // end of the last hourly usage bucket counted
    public let fetchedAt: Date
    /// Spend per UTC day across the keys, oldest first, today last (30 days); empty when the per-day cost could not be read.
    public let daily: [AnthropicDaySpend]

    public init(keys: [AnthropicKeySpend], costThrough: Date, usageThrough: Date?, fetchedAt: Date, daily: [AnthropicDaySpend] = []) {
        self.keys = keys; self.costThrough = costThrough; self.usageThrough = usageThrough; self.fetchedAt = fetchedAt; self.daily = daily
    }
}

public struct AnthropicDaySpend: Hashable, Sendable {
    public let day: Date                   // UTC midnight
    public let actualUSD: Double
    public let estimatedUSD: Double
    public var totalUSD: Double { actualUSD + estimatedUSD }

    public init(day: Date, actualUSD: Double, estimatedUSD: Double) {
        self.day = day; self.actualUSD = actualUSD; self.estimatedUSD = estimatedUSD
    }
}

public enum AnthropicSpendState: Equatable, Sendable {
    case off                               // no Admin key stored
    case loading
    case ok(AnthropicSpendSnapshot)
    case failed(String, last: AnthropicSpendSnapshot?)
}

public struct AnthropicSpendClient: Sendable {
    public static let base = URL(string: "https://api.anthropic.com/v1/organizations")!
    private static let maxPages = 10
    private let session: URLSession

    public init(session: URLSession = UsageClient.noCacheSession) { self.session = session }

    public func fetch(adminKey: String, now: Date = Date()) async throws -> AnthropicSpendSnapshot {
        let windowStart = Self.dayStart(now).addingTimeInterval(-30 * 86400)
        // 1. Where the cost report's complete data ends (one small request).
        let probe = try Self.decodeCost(try await get("analytics/cost", query: [
            URLQueryItem(name: "starting_at", value: Self.iso(windowStart)), URLQueryItem(name: "limit", value: "1")],
            key: adminKey, beta: true))
        let split = Self.split(refreshedAt: probe.refreshedAt, windowStart: windowStart, now: now)
        // 2. Actual cost before the split.
        var actual: [String?: Double] = [:]
        var page: String?
        if split > windowStart {
            var done = false
            for _ in 0..<Self.maxPages {
                var query = [URLQueryItem(name: "starting_at", value: Self.iso(windowStart)),
                             URLQueryItem(name: "ending_at", value: Self.iso(split)),
                             URLQueryItem(name: "group_by[]", value: "api_key_id"),
                             URLQueryItem(name: "limit", value: "1000")]
                if let page { query.append(URLQueryItem(name: "page", value: page)) }
                let decoded = try Self.decodeCost(try await get("analytics/cost", query: query, key: adminKey, beta: true))
                for (id, usd, _) in decoded.rows { actual[id, default: 0] += usd }
                guard decoded.hasMore, let next = decoded.nextPage else { done = true; break }
                page = next
            }
            guard done else { throw UsageError.decode("cost report: too many pages") }
        }
        // 3. Estimated cost from the split on.
        var estimated: [String?: Double] = [:]
        var estimatedByDay: [Date: Double] = [:]
        var estimatedByKeyDay: [String: [Date: Double]] = [:]
        var usageThrough: Date?
        page = nil
        var done = false
        for _ in 0..<Self.maxPages {
            var query = [URLQueryItem(name: "starting_at", value: Self.iso(split)),
                         URLQueryItem(name: "bucket_width", value: "1h"),
                         URLQueryItem(name: "group_by[]", value: "api_key_id"),
                         URLQueryItem(name: "group_by[]", value: "model"),
                         URLQueryItem(name: "group_by[]", value: "speed"),
                         URLQueryItem(name: "limit", value: "168")]
            if let page { query.append(URLQueryItem(name: "page", value: page)) }
            let decoded = try Self.decodeUsage(try await get("usage_report/messages", query: query, key: adminKey, beta: false))
            for (id, usd, start) in decoded.rows {
                estimated[id, default: 0] += usd
                if let id, let start {
                    let day = Self.dayStart(start)
                    estimatedByDay[day, default: 0] += usd
                    estimatedByKeyDay[id, default: [:]][day, default: 0] += usd
                }
            }
            usageThrough = decoded.through ?? usageThrough
            guard decoded.hasMore, let next = decoded.nextPage else { done = true; break }
            page = next
        }
        guard done else { throw UsageError.decode("usage report: too many pages") }
        var names: [String: (name: String, hint: String?, active: Bool)] = [:]
        var after: String?
        done = false
        for _ in 0..<Self.maxPages {
            var query = [URLQueryItem(name: "limit", value: "1000")]
            if let after { query.append(URLQueryItem(name: "after_id", value: after)) }
            let decoded = try Self.decodeKeys(try await get("api_keys", query: query, key: adminKey, beta: false))
            for k in decoded.keys { names[k.id] = (k.name, k.hint, k.active) }
            guard decoded.hasMore, let last = decoded.lastId else { done = true; break }
            after = last
        }
        guard done else { throw UsageError.decode("api_keys: too many pages") }
        // 4. Actual cost per day (and per key and day), for the graphs. Its own request so a failure here never costs the key totals.
        let actualByKeyDay = split > windowStart ? try? await dailyCost(from: windowStart, to: split, key: adminKey) : [:]
        let actualByDay = actualByKeyDay.map { perKey in
            perKey.values.reduce(into: [Date: Double]()) { $0.merge($1, uniquingKeysWith: +) }
        }
        let daily = actualByDay.map { Self.daily(actual: $0, estimated: estimatedByDay, windowStart: windowStart, now: now) } ?? []
        // 5. Tokens by model per key (1-day buckets), also best-effort.
        let models = (try? await modelUse(from: windowStart, key: adminKey)) ?? [:]
        return Self.snapshot(actual: actual, estimated: estimated, names: names, costThrough: split,
                             usageThrough: usageThrough, now: now, daily: daily,
                             keyActualByDay: actualByKeyDay, keyEstimatedByDay: estimatedByKeyDay, windowStart: windowStart, models: models)
    }

    /// Cost report in 1-day buckets per key; usage no key authenticated (Console workbench) is dropped, as in the key list.
    private func dailyCost(from start: Date, to end: Date, key: String) async throws -> [String: [Date: Double]] {
        var byKeyDay: [String: [Date: Double]] = [:]
        var page: String?
        for _ in 0..<Self.maxPages {
            var query = [URLQueryItem(name: "starting_at", value: Self.iso(start)),
                         URLQueryItem(name: "ending_at", value: Self.iso(end)),
                         URLQueryItem(name: "time_bucket_width", value: "1d"),
                         URLQueryItem(name: "group_by[]", value: "api_key_id"),
                         URLQueryItem(name: "limit", value: "1000")]
            if let page { query.append(URLQueryItem(name: "page", value: page)) }
            let decoded = try Self.decodeCost(try await get("analytics/cost", query: query, key: key, beta: true))
            for (id, usd, day) in decoded.rows {
                guard let id else { continue }
                guard let day else { throw UsageError.decode("cost report: day bucket without starting_at") }
                byKeyDay[id, default: [:]][Self.dayStart(day), default: 0] += usd
            }
            guard decoded.hasMore, let next = decoded.nextPage else { return byKeyDay }
            page = next
        }
        throw UsageError.decode("cost report: too many pages")
    }

    /// Usage report in 1-day buckets by key and model (the legacy report: no request counts, only tokens), priced at list.
    private func modelUse(from start: Date, key: String) async throws -> [String: [AnthropicModelUse]] {
        var sums: [String: [String: AnthropicModelUse]] = [:]
        var page: String?
        for _ in 0..<Self.maxPages {
            var query = [URLQueryItem(name: "starting_at", value: Self.iso(start)),
                         URLQueryItem(name: "bucket_width", value: "1d"),
                         URLQueryItem(name: "group_by[]", value: "api_key_id"),
                         URLQueryItem(name: "group_by[]", value: "model"),
                         URLQueryItem(name: "group_by[]", value: "speed"),
                         URLQueryItem(name: "limit", value: "31")]
            if let page { query.append(URLQueryItem(name: "page", value: page)) }
            let decoded = try Self.decodeModelUsage(try await get("usage_report/messages", query: query, key: key, beta: false))
            for r in decoded.rows {
                guard let id = r.id else { continue }
                let old = sums[id]?[r.model]
                sums[id, default: [:]][r.model] = AnthropicModelUse(
                    model: r.model, usd: (old?.usd ?? 0) + r.usd,
                    inputTokens: (old?.inputTokens ?? 0) + r.tokens.input, outputTokens: (old?.outputTokens ?? 0) + r.tokens.output,
                    cacheReadTokens: (old?.cacheReadTokens ?? 0) + r.tokens.cacheRead,
                    cacheWriteTokens: (old?.cacheWriteTokens ?? 0) + r.tokens.cacheWrite5m + r.tokens.cacheWrite1h)
            }
            guard decoded.hasMore, let next = decoded.nextPage else {
                return sums.mapValues { $0.values.sorted { $0.usd != $1.usd ? $0.usd > $1.usd : $0.model < $1.model } }
            }
            page = next
        }
        throw UsageError.decode("usage report: too many pages")
    }

    /// One entry per UTC day from `windowStart` through today.
    static func daily(actual: [Date: Double], estimated: [Date: Double], windowStart: Date, now: Date) -> [AnthropicDaySpend] {
        stride(from: windowStart, through: dayStart(now), by: 86400).map { day in
            AnthropicDaySpend(day: day, actualUSD: actual[day] ?? 0, estimatedUSD: estimated[day] ?? 0)
        }
    }

    /// Yesterday's UTC midnight, or the cost report's refresh mark (rounded down to the hour) when that is
    /// earlier, kept inside the window; no mark (nothing landed yet) means the whole window is estimated.
    /// Token counts priced at list price matched the bill to the cent (2026-12-02), so estimating 1–2 days is safe.
    static func split(refreshedAt: Date?, windowStart: Date, now: Date) -> Date {
        guard let refreshedAt else { return windowStart }
        let hour = Date(timeIntervalSince1970: (min(refreshedAt, now).timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        return max(min(hour, dayStart(now).addingTimeInterval(-86400)), windowStart)
    }

    /// Every active key plus any key that spent in the window; usage no key authenticated (Console workbench) is dropped.
    /// `keyActualByDay` nil = the per-day cost could not be read: the keys get no daily series (the card says so).
    static func snapshot(actual: [String?: Double], estimated: [String?: Double] = [:],
                         names: [String: (name: String, hint: String?, active: Bool)],
                         costThrough: Date, usageThrough: Date? = nil, now: Date,
                         daily: [AnthropicDaySpend] = [],
                         keyActualByDay: [String: [Date: Double]]? = nil, keyEstimatedByDay: [String: [Date: Double]] = [:],
                         windowStart: Date? = nil, models: [String: [AnthropicModelUse]] = [:]) -> AnthropicSpendSnapshot {
        let ids = Set(actual.keys.compactMap { $0 }).union(estimated.keys.compactMap { $0 })
            .union(names.filter { $0.value.active }.keys)
        let keys = ids.map { id in
            AnthropicKeySpend(id: id, name: names[id]?.name ?? id, hint: names[id]?.hint,
                              actualUSD: actual[id] ?? 0, estimatedUSD: estimated[id] ?? 0, active: names[id]?.active ?? false,
                              daily: keyActualByDay != nil && windowStart != nil
                                  ? Self.daily(actual: keyActualByDay?[id] ?? [:], estimated: keyEstimatedByDay[id] ?? [:],
                                               windowStart: windowStart!, now: now)
                                  : [],
                              models: models[id] ?? [])
        }.sorted { $0.totalUSD != $1.totalUSD ? $0.totalUSD > $1.totalUSD : $0.name < $1.name }
        return AnthropicSpendSnapshot(keys: keys, costThrough: costThrough, usageThrough: usageThrough, fetchedAt: now, daily: daily)
    }

    private func get(_ path: String, query: [URLQueryItem], key: String, beta: Bool) async throws -> Data {
        var comps = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        comps.queryItems = query
        var request = URLRequest(url: comps.url!)
        request.httpMethod = "GET"
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        if beta { request.setValue("analytics-usage-cost-2026-08-24", forHTTPHeaderField: "anthropic-beta") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("agents-monitor", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UsageError.unreachable(error)
        }
        guard let http = response as? HTTPURLResponse else { throw UsageError.transport("no response") }
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw UsageError.unauthorized
        case 403: throw UsageError.forbidden
        case 429: throw UsageError.rateLimited
        default: throw UsageError.http(http.statusCode)
        }
    }

    // MARK: Decoding

    /// Rows: (api_key_id, USD, bucket start). The start is the row's own (cost) or its bucket's (usage).
    struct CostPage { var rows: [(String?, Double, Date?)]; var hasMore: Bool; var nextPage: String?; var refreshedAt: Date? }
    struct UsagePage { var rows: [(String?, Double, Date?)]; var hasMore: Bool; var nextPage: String?; var through: Date? }

    /// Legacy usage report: `data[]` buckets, each with `results[]` token counts per api_key_id/model/speed.
    static func decodeUsage(_ data: Data) throws -> UsagePage {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw UsageError.decode("usage: not an object") }
        var rows: [(String?, Double, Date?)] = []
        var through: Date?
        for bucket in root["data"] as? [[String: Any]] ?? [] {
            let results = bucket["results"] as? [[String: Any]] ?? []
            let start = (bucket["starting_at"] as? String).flatMap(parseDate)
            if !results.isEmpty, let end = (bucket["ending_at"] as? String).flatMap(parseDate) { through = max(through ?? end, end) }
            for r in results {
                rows.append((r["api_key_id"] as? String, usageRow(r).usd, start))
            }
        }
        return UsagePage(rows: rows, hasMore: root["has_more"] as? Bool ?? false, nextPage: root["next_page"] as? String, through: through)
    }

    /// One usage-report result priced at list: its tokens, model and USD.
    private static func usageRow(_ r: [String: Any]) -> (tokens: AnthropicPricing.Tokens, model: String, usd: Double) {
        func n(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }
        let cache = r["cache_creation"] as? [String: Any] ?? [:]
        let tokens = AnthropicPricing.Tokens(input: n(r["uncached_input_tokens"]), output: n(r["output_tokens"]),
                                             cacheRead: n(r["cache_read_input_tokens"]),
                                             cacheWrite5m: n(cache["ephemeral_5m_input_tokens"]),
                                             cacheWrite1h: n(cache["ephemeral_1h_input_tokens"]))
        let model = r["model"] as? String ?? ""
        return (tokens, model, AnthropicPricing.usd(tokens, model: model, fast: (r["speed"] as? String) == "fast"))
    }

    struct ModelUsagePage {
        var rows: [(id: String?, model: String, tokens: AnthropicPricing.Tokens, usd: Double)]
        var hasMore: Bool; var nextPage: String?
    }

    /// The same report, keeping key, model and token counts (the per-key card).
    static func decodeModelUsage(_ data: Data) throws -> ModelUsagePage {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw UsageError.decode("usage: not an object") }
        var rows: [(id: String?, model: String, tokens: AnthropicPricing.Tokens, usd: Double)] = []
        for bucket in root["data"] as? [[String: Any]] ?? [] {
            for r in bucket["results"] as? [[String: Any]] ?? [] {
                let row = usageRow(r)
                rows.append((r["api_key_id"] as? String, row.model, row.tokens, row.usd))
            }
        }
        return ModelUsagePage(rows: rows, hasMore: root["has_more"] as? Bool ?? false, nextPage: root["next_page"] as? String)
    }

    struct KeyPage { var keys: [(id: String, name: String, hint: String?, active: Bool)]; var hasMore: Bool; var lastId: String? }

    /// `cost.amount` is a decimal string in cents; empty `data` with `data_refreshed_at: null` means "nothing landed yet".
    static func decodeCost(_ data: Data) throws -> CostPage {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw UsageError.decode("cost: not an object") }
        let rows = (root["data"] as? [[String: Any]] ?? []).compactMap { row -> (String?, Double, Date?)? in
            guard let cost = row["cost"] as? [String: Any],
                  let cents = (cost["amount"] as? String).flatMap(Double.init) ?? (cost["amount"] as? Double) else { return nil }
            return ((row["group"] as? [String: Any])?["api_key_id"] as? String, cents / 100,
                    (row["starting_at"] as? String).flatMap(parseDate))
        }
        return CostPage(rows: rows, hasMore: root["has_more"] as? Bool ?? false, nextPage: root["next_page"] as? String,
                        refreshedAt: (root["data_refreshed_at"] as? String).flatMap(parseDate))
    }

    static func decodeKeys(_ data: Data) throws -> KeyPage {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw UsageError.decode("api_keys: not an object") }
        let keys = (root["data"] as? [[String: Any]] ?? []).compactMap { k -> (id: String, name: String, hint: String?, active: Bool)? in
            guard let id = k["id"] as? String else { return nil }
            return (id, (k["name"] as? String) ?? id, k["partial_key_hint"] as? String, (k["status"] as? String) == "active")
        }
        return KeyPage(keys: keys, hasMore: root["has_more"] as? Bool ?? false, lastId: root["last_id"] as? String)
    }

    static func dayStart(_ now: Date) -> Date { OpenRouter.utcCalendar.startOfDay(for: now) }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }

    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}
