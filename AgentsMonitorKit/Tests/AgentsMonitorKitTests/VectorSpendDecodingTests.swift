import Foundation
import XCTest
@testable import AgentsMonitorKit

func vectorDay(_ day: AnthropicDaySpend) -> VectorJSON {
    ["day": day.day.timeIntervalSince1970, "actualUSD": day.actualUSD, "estimatedUSD": day.estimatedUSD, "totalUSD": day.totalUSD]
}

private func vectorKey(_ key: OpenRouterKeyUsage, now: Date) -> VectorJSON {
    vectorObject(["id": key.id, "name": key.name, "label": key.label, "expiresAt": key.expiresAt?.timeIntervalSince1970,
                  "limit": key.limit, "limitRemaining": key.limitRemaining, "limitReset": key.limitReset, "usage": key.usage,
                  "usageDaily": key.usageDaily, "usageWeekly": key.usageWeekly, "usageMonthly": key.usageMonthly,
                  "budget": key.budget.map { b in
                      vectorObject(["scope": b.scope, "limitUSD": b.limitUSD, "spendUSD": b.spendUSD, "remainingUSD": b.remainingUSD,
                                    "resetInterval": b.resetInterval, "resetsAt": b.resetsAt?.timeIntervalSince1970])
                  },
                  "capTotal": key.capTotal, "capRemaining": key.capRemaining, "capPercent": key.capPercent,
                  "capSeverity": key.capSeverity.rawValue, "capResetsAt": key.capResetsAt(now: now)?.timeIntervalSince1970])
}

final class VectorSpendDecodingTests: XCTestCase {
    func testOpenRouterVectors() throws {
        var vectors = Vectors()
        let now = vectorDate(1_798_761_599)
        let id = "pasted:" + Vectors.work.uuidString
        let cases: [(String, String, String)] = [
            ("keyList", "managed keys fixture", try Vectors.fixture("openrouter_keys")),
            ("keyList", "legacy keys list skips missing hash and label", #"{"keys":[{"hash":"work","label":"Work","expires_at":"2020-01-01T00:00:00Z","usage":true},{"hash":12,"label":"bad"},{"hash":"unlabelled"}]}"#),
            ("keyList", "mixed item types fail list cast", #"{"data":[{},null]}"#),
            ("keyList", "null data falls back to keys", #"{"data":null,"keys":[]}"#),
            ("keyList", "missing list", "{}"), ("keyList", "empty list text", ""),
            ("key", "effective budget fixture with past reset still present", try Vectors.fixture("openrouter_key")),
            ("key", "raw cap beats budget amounts and budget reset beats calendar", #"{"data":{"name":"Work","label":"Example","expires_at":"2027-01-02T00:00:00.125Z","limit":200,"limit_remaining":49,"limit_reset":"weekly","effective_budget":{"scope":"key","limit_usd":100,"remaining_usd":99,"spend_usd":1,"reset_interval":"daily","resets_at":"2027-01-01T00:00:00.500Z"}}}"#),
            ("key", "mixed cap fields and default budget scope", #"{"data":{"limit":100,"effective_budget":{"limit_usd":50,"spend_usd":49,"remaining_usd":-5},"limit_reset":"monthly"}}"#),
            ("key", "remaining above total clamps to zero", #"{"data":{"limit":10,"limit_remaining":12,"limit_reset":"daily"}}"#),
            ("key", "zero cap, bad budget and wrong types", #"{"data":{"limit":0,"limit_remaining":1,"usage_daily":"0.4","usage_weekly":false,"usage_monthly":null,"label":2,"expires_at":"bad","limit_reset":"other","effective_budget":{"limit_usd":1,"remaining_usd":"0"}}}"#),
            ("key", "missing remaining and weekly reset", #"{"data":{"limit":1,"limit_reset":"weekly"}}"#),
            ("key", "missing data object", #"{"data":null}"#),
            ("key", "half key JSON", #"{"data":{"#),
            ("credits", "credits fixture", try Vectors.fixture("openrouter_credits")),
            ("credits", "negative balance and boolean amount", #"{"data":{"total_credits":true,"total_usage":2.5}}"#),
            ("credits", "string cannot stand for a credit amount", #"{"data":{"total_credits":"3","total_usage":0}}"#),
            ("credits", "missing credits amount", #"{"data":{"total_usage":null}}"#),
            ("activity", "models include today but day series stops yesterday", #"{"data":[{"date":"2026-12-30T07:00:00Z","model":"Model B","usage":1,"byok_usage_inference":0.25,"requests":2,"prompt_tokens":8,"completion_tokens":4,"reasoning_tokens":1},{"date":"2026-12-30","model":"Model B","usage":0.75,"requests":true,"prompt_tokens":"8"},{"date":"2026-12-30","model":"Model A","usage":2,"requests":1.5},{"date":"2026-12-31","usage":0.5},{"date":"bad","model":"ignored","usage":99},{"date":null},{"date":"2026-11-01","model":"Model C","usage":"2"}]}"#),
            ("activity", "empty activity still has thirty days", #"{"data":[]}"#),
            ("activity", "activity has wrong list type", #"{"data":{}}"#)
        ]
        for (operation, name, json) in cases {
            var input: VectorJSON = ["operation": operation, "json": json, "now": now.timeIntervalSince1970]
            if operation == "key" { input["id"] = id }
            vectors.capture(name, input) {
                let data = Data(json.utf8)
                switch operation {
                case "keyList": return try OpenRouterClient.decodeKeyList(data, now: now).map { vectorKey($0, now: now) }
                case "key": return vectorKey(try OpenRouterClient.decodeKey(data, id: id, now: now), now: now)
                case "credits":
                    let b = try OpenRouterClient.decodeCredits(data)
                    return ["totalCredits": b.totalCredits, "totalUsage": b.totalUsage, "usd": b.usd]
                default:
                    let a = try OpenRouterClient.decodeActivity(data, now: now)
                    let days: [VectorJSON] = a.days.map { ["day": $0.day.timeIntervalSince1970, "usd": $0.usd, "requests": $0.requests] }
                    let models: [VectorJSON] = a.models.map {
                        ["model": $0.model, "usd": $0.usd, "requests": $0.requests, "promptTokens": $0.promptTokens,
                         "completionTokens": $0.completionTokens, "reasoningTokens": $0.reasoningTokens]
                    }
                    return ["days": days, "models": models, "usd": a.usd, "requests": a.requests,
                            "promptTokens": a.promptTokens, "completionTokens": a.completionTokens, "reasoningTokens": a.reasoningTokens] as VectorJSON
                }
            }
        }
        for value in [0, 0.005, 1.235, 99.994, 99.995, 99.996, 100, 100.5, -99.995, -1234.505] {
            vectors.add("format USD \(value)", ["operation": "format", "usd": value],
                        ["usd": OpenRouter.formatUSD(value), "compact": OpenRouter.formatUSDCompact(value)])
        }
        let dates: [(String, Double)] = [
            ("Sunday before Monday", 1_798_415_999), ("Monday starts new week", 1_798_416_000),
            ("last second of year", 1_798_761_599), ("new year", 1_798_761_600),
            ("leap-day end", 1_835_481_599)
        ]
        for (name, epoch) in dates {
            let date = vectorDate(epoch)
            for interval in ["daily", "weekly", "monthly", "unknown", ""] {
                vectors.add("\(name), \(interval.isEmpty ? "missing interval" : interval)",
                            vectorObject(["operation": "window", "interval": interval.isEmpty ? nil : interval, "now": epoch]),
                            vectorObject(["start": OpenRouter.utcWindowStart(interval, now: date)?.timeIntervalSince1970,
                                          "reset": OpenRouter.nextUTCReset(interval.isEmpty ? nil : interval, now: date)?.timeIntervalSince1970]))
            }
        }
        try vectors.finish("openrouter", about: "OpenRouter payloads, caps, money display and UTC windows.")
    }

    func testAnthropicVectors() throws {
        var vectors = Vectors()
        let usage = #"{"has_more":true,"next_page":"next","data":[{"starting_at":"2026-12-30T00:00:00.125Z","ending_at":"2026-12-30T01:00:00Z","results":[{"api_key_id":"work","model":"claude-opus-5-5","speed":"fast","uncached_input_tokens":1000,"output_tokens":250,"cache_read_input_tokens":500,"cache_creation":{"ephemeral_5m_input_tokens":250,"ephemeral_1h_input_tokens":100}},{"api_key_id":"work","model":"claude-opus-5-5","output_tokens":200}]},{"starting_at":"bad","ending_at":"2026-12-30T02:00:00.125Z","results":[{"uncached_input_tokens":true,"output_tokens":"100","cache_creation":null},{"model":"unknown","speed":1,"output_tokens":3}]},{"ending_at":"2026-12-31T00:00:00Z","results":[]},{"ending_at":"2026-12-29T00:00:00Z","results":[{}]}]}"#
        let cases: [(String, String, String)] = [
            ("cost", "strings, numeric cents, bad rows and fractional refresh", #"{"has_more":1,"next_page":"next","data_refreshed_at":"2026-12-29T14:30:00.125Z","data":[{"cost":{"amount":"123.45"},"group":{"api_key_id":"work"},"starting_at":"2026-12-29T00:00:00Z"},{"cost":{"amount":-10.5},"group":null},{"cost":{"amount":true}},{"cost":{"amount":"unknown"}},{"cost":{"amount":null}},{}]}"#),
            ("cost", "nothing has landed", #"{"data":[],"data_refreshed_at":null}"#),
            ("cost", "half cost JSON", #"{"data":["#), ("cost", "cost root is a list", "[]"),
            ("usage", "usage buckets with fast pricing, missing values and out-of-order ends", usage),
            ("usage", "unreadable bucket list is empty", #"{"data":{},"has_more":"true","next_page":null}"#),
            ("usage", "usage root is not an object", ""),
            ("modelUsage", "per-model rows retain token counts", usage),
            ("modelUsage", "bad results and defaults", #"{"data":[{"results":[null]},{"results":null}]}"#),
            ("modelUsage", "model usage root is not an object", "[]"),
            ("keys", "active, archived, missing id and name fallback", #"{"has_more":true,"last_id":"last","data":[{"id":"work","name":"Work","partial_key_hint":"example…1234","status":"active"},{"id":"personal","status":"archived"},{"id":"other","name":null,"partial_key_hint":1,"status":true},{"name":"Missing"}]}"#),
            ("keys", "no key list", "{}"), ("keys", "key root is not an object", "[]")
        ]
        for (operation, name, json) in cases {
            vectors.capture(name, ["operation": operation, "json": json]) {
                let data = Data(json.utf8)
                switch operation {
                case "cost":
                    let page = try AnthropicSpendClient.decodeCost(data)
                    return vectorObject(["rows": page.rows.map(spendRow), "hasMore": page.hasMore,
                                         "nextPage": page.nextPage, "refreshedAt": page.refreshedAt?.timeIntervalSince1970])
                case "usage":
                    let page = try AnthropicSpendClient.decodeUsage(data)
                    return vectorObject(["rows": page.rows.map(spendRow), "hasMore": page.hasMore,
                                         "nextPage": page.nextPage, "through": page.through?.timeIntervalSince1970])
                case "modelUsage":
                    let page = try AnthropicSpendClient.decodeModelUsage(data)
                    return vectorObject(["rows": page.rows.map { vectorObject(["id": $0.id, "model": $0.model,
                                                                               "tokens": tokens($0.tokens), "usd": $0.usd]) },
                                         "hasMore": page.hasMore, "nextPage": page.nextPage])
                default:
                    let page = try AnthropicSpendClient.decodeKeys(data)
                    return vectorObject(["keys": page.keys.map { vectorObject(["id": $0.id, "name": $0.name, "hint": $0.hint, "active": $0.active]) },
                                         "hasMore": page.hasMore, "lastId": page.lastId])
                }
            }
        }
        let now = vectorDate(1_798_761_599)
        let start = vectorDate(1_798_416_000)
        for (name, refresh): (String, Double?) in [
            ("no refresh", nil), ("refresh before window", 1_798_400_000), ("refresh mid-hour", 1_798_550_999),
            ("fresh enough to use yesterday", 1_798_717_000), ("future refresh", 1_800_000_000)
        ] {
            vectors.add(name, vectorObject(["operation": "split", "now": now.timeIntervalSince1970, "windowStart": start.timeIntervalSince1970,
                                            "refreshedAt": refresh]),
                        AnthropicSpendClient.split(refreshedAt: refresh.map(vectorDate), windowStart: start, now: now).timeIntervalSince1970)
        }
        let midnight = AnthropicSpendClient.dayStart(now)
        vectors.add("UTC midnight and ISO formatting", ["operation": "dayStart", "now": now.timeIntervalSince1970],
                    ["dayStart": midnight.timeIntervalSince1970, "iso": AnthropicSpendClient.iso(midnight)] as VectorJSON)
        for iso in ["2026-12-30T00:00:00.125Z", "2026-12-30T00:00:00Z", "bad"] {
            vectors.add("parse date \(iso)", ["operation": "parseDate", "text": iso],
                        vectorObject(["date": AnthropicSpendClient.parseDate(iso)?.timeIntervalSince1970]))
        }
        let sample = AnthropicPricing.Tokens(input: 1_000_000, output: 100_000, cacheRead: 500_000, cacheWrite5m: 200_000, cacheWrite1h: 100_000)
        let models = AnthropicPricing.rates.map { $0.prefix + ($0.prefix.hasSuffix("-") ? "4-8" : "-20261201") } + ["unknown"]
        for model in models {
            for fast in [false, true] {
                vectors.add("price \(model), \(fast ? "fast" : "standard")",
                            ["operation": "price", "model": model, "fast": fast, "tokens": tokens(sample)],
                            AnthropicPricing.usd(sample, model: model, fast: fast))
            }
        }
        try mergeCases(&vectors, now: now, start: start, today: midnight)
        let january = vectorDate(1_798_804_800)
        let series = [
            AnthropicDaySpend(day: vectorDate(1_798_329_600), actualUSD: 10, estimatedUSD: 0),
            AnthropicDaySpend(day: midnight, actualUSD: 2, estimatedUSD: 1),
            AnthropicDaySpend(day: vectorDate(1_798_761_600), actualUSD: 0, estimatedUSD: 4),
            AnthropicDaySpend(day: vectorDate(1_798_848_000), actualUSD: 0, estimatedUSD: 20)
        ]
        let key = AnthropicKeySpend(id: "work", name: "Work", hint: nil, actualUSD: 12,
                                    estimatedUSD: 25, active: true, daily: series)
        for window in SpendWindow.allCases {
            vectors.add("key spend in \(window.rawValue) at the start of January",
                        ["operation": "spendInWindow", "window": window.rawValue, "now": january.timeIntervalSince1970,
                         "daily": series.map(vectorDay)],
                        vectorObject(["usd": key.spend(in: window, now: january)]))
        }
        try vectors.finish("anthropic", about: "Anthropic cost, tokens, pricing, merged keys and UTC series.")
    }

    private func spendRow(_ row: (String?, Double, Date?)) -> VectorJSON {
        vectorObject(["id": row.0, "usd": row.1, "start": row.2?.timeIntervalSince1970])
    }

    private func tokens(_ t: AnthropicPricing.Tokens) -> VectorJSON {
        ["input": t.input, "output": t.output, "cacheRead": t.cacheRead, "cacheWrite5m": t.cacheWrite5m, "cacheWrite1h": t.cacheWrite1h]
    }

    private func modelFields(_ model: AnthropicModelUse) -> VectorJSON {
        ["model": model.model, "usd": model.usd, "inputTokens": model.inputTokens, "outputTokens": model.outputTokens,
         "cacheReadTokens": model.cacheReadTokens, "cacheWriteTokens": model.cacheWriteTokens]
    }

    private func mergeCases(_ vectors: inout Vectors, now: Date, start: Date, today: Date) throws {
        let actual: [String?: Double] = ["work": 7, "gone": 4, nil: 99]
        let estimated: [String?: Double] = ["work": 1, "archived": 4, nil: 12]
        let names: [String: (name: String, hint: String?, active: Bool)] = [
            "work": ("Work", "example…1234", true), "archived": ("Archived", nil, false),
            "new": ("Personal", nil, true), "unused": ("Unused", nil, false)
        ]
        let model = AnthropicModelUse(model: "claude-opus-5-5", usd: 1, inputTokens: 11, outputTokens: 2, cacheReadTokens: 3, cacheWriteTokens: 4)
        let secondModel = AnthropicModelUse(model: "claude-sonnet-5", usd: 0.5, inputTokens: 4, outputTokens: 5, cacheReadTokens: 6, cacheWriteTokens: 7)
        let models = [model, secondModel]
        let actualByDay = [start: 7.0]
        let estimatedByDay = [today: 1.0]
        let daily = AnthropicSpendClient.daily(actual: actualByDay, estimated: estimatedByDay, windowStart: start, now: now)
        func dayInput(_ rows: [Date: Double]) -> [VectorJSON] {
            rows.keys.sorted().map { ["day": $0.timeIntervalSince1970, "usd": rows[$0]!] }
        }
        vectors.add("daily series fills missing days", ["operation": "daily", "actual": dayInput(actualByDay), "estimated": dayInput(estimatedByDay),
                                                       "windowStart": start.timeIntervalSince1970, "now": now.timeIntervalSince1970],
                    daily.map(vectorDay))
        for hasDaily in [true, false] {
            let snapshot = AnthropicSpendClient.snapshot(actual: actual, estimated: estimated, names: names, costThrough: today,
                                                         usageThrough: hasDaily ? now : nil, now: now, daily: hasDaily ? daily : [],
                                                         keyActualByDay: hasDaily ? ["work": actualByDay] : nil,
                                                         keyEstimatedByDay: ["work": estimatedByDay], windowStart: start, models: ["work": models])
            let rows: [VectorJSON] = snapshot.keys.map { key in
                let windows = Dictionary(uniqueKeysWithValues: SpendWindow.allCases.compactMap { window in
                    key.spend(in: window, now: now).map { (window.rawValue, $0) }
                })
                return vectorObject(["id": key.id, "name": key.name, "hint": key.hint, "actualUSD": key.actualUSD,
                                     "estimatedUSD": key.estimatedUSD, "totalUSD": key.totalUSD, "active": key.active,
                                     "daily": key.daily.map(vectorDay), "models": key.models.map { use in
                                         modelFields(use).merging(["totalTokens": use.totalTokens]) { _, new in new }
                                     }, "spend": windows])
            }
            func amounts(_ values: [String?: Double]) -> [VectorJSON] {
                values.keys.sorted { ($0 ?? "") < ($1 ?? "") }.map { id in vectorObject(["id": id, "usd": values[id]]) }
            }
            let input = vectorObject(["operation": "merge", "now": now.timeIntervalSince1970, "windowStart": start.timeIntervalSince1970,
                                      "costThrough": today.timeIntervalSince1970, "usageThrough": hasDaily ? now.timeIntervalSince1970 : nil,
                                      "actual": amounts(actual), "estimated": amounts(estimated),
                                      "names": names.mapValues { vectorObject(["name": $0.name, "hint": $0.hint, "active": $0.active]) },
                                      "daily": hasDaily ? daily.map(vectorDay) : [],
                                      "keyActualByDay": hasDaily ? ["work": dayInput(actualByDay)] : nil,
                                      "keyEstimatedByDay": ["work": dayInput(estimatedByDay)], "models": ["work": models.map(modelFields)]])
            vectors.add(hasDaily ? "merge active and spending keys, ties and calendar spend" : "merge without daily cost or usage through", input,
                        vectorObject(["keys": rows, "costThrough": snapshot.costThrough.timeIntervalSince1970,
                                      "usageThrough": snapshot.usageThrough?.timeIntervalSince1970, "daily": snapshot.daily.map(vectorDay)]))
        }
    }
}
