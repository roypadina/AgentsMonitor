import XCTest
@testable import AgentsMonitorKit

final class AnthropicSpendTests: XCTestCase {
    func testCostPageCentsAndNullKey() throws {
        let json = """
        {"data":[
          {"starting_at":"2026-12-01T00:00:00Z","ending_at":"2026-12-02T00:00:00Z",
           "group":{"model":null,"api_key_id":"apikey_A"},"cost":{"currency":"USD","amount":"1234.500000","list_amount":"1500.0"}},
          {"group":{"api_key_id":null},"cost":{"currency":"USD","amount":"100"}},
          {"group":{"api_key_id":"apikey_B"},"cost":{"currency":"USD","amount":"5"}}
        ],"has_more":true,"next_page":"page_X","data_refreshed_at":"2026-12-02T10:00:00Z"}
        """
        let page = try AnthropicSpendClient.decodeCost(Data(json.utf8))
        XCTAssertEqual(page.rows.count, 3)
        XCTAssertEqual(page.rows[0].0, "apikey_A")
        XCTAssertEqual(page.rows[0].1, 12.345, accuracy: 1e-9)   // cents → USD
        XCTAssertNil(page.rows[1].0)
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.nextPage, "page_X")
        XCTAssertNotNil(page.refreshedAt)
    }

    func testEmptyMeansNoDataYet() throws {
        let page = try AnthropicSpendClient.decodeCost(Data(#"{"data":[],"has_more":false,"next_page":null,"data_refreshed_at":null}"#.utf8))
        XCTAssertTrue(page.rows.isEmpty)
        XCTAssertNil(page.refreshedAt)
        XCTAssertFalse(page.hasMore)
    }

    func testKeysAndSnapshot() throws {
        let json = """
        {"data":[{"id":"apikey_A","name":"alpha","partial_key_hint":"sk-ant-api03-abc...wxyz","status":"active","type":"api_key"},
                 {"id":"apikey_B","name":"beta","partial_key_hint":null,"status":"active","type":"api_key"},
                 {"id":"apikey_C","name":"old","status":"archived","type":"api_key"}],
         "first_id":"apikey_A","has_more":false,"last_id":"apikey_B"}
        """
        let keys = try AnthropicSpendClient.decodeKeys(Data(json.utf8))
        XCTAssertEqual(keys.keys.map(\.name), ["alpha", "beta", "old"])
        XCTAssertEqual(keys.lastId, "apikey_B")
        let names = Dictionary(uniqueKeysWithValues: keys.keys.map { ($0.id, (name: $0.name, hint: $0.hint, active: $0.active)) })
        let snap = AnthropicSpendClient.snapshot(actual: ["apikey_A": 9, nil: 50, "apikey_gone": 1],
                                                 names: names, costThrough: Date(), now: Date())
        // largest first; an active key with no spend stays (pickable); archived without spend and keyless usage drop
        XCTAssertEqual(snap.keys.map(\.name), ["alpha", "apikey_gone", "beta"])
        XCTAssertEqual(snap.keys.last?.totalUSD, 0)
        XCTAssertEqual(snap.keys.first(where: { $0.id == "apikey_gone" })?.active, false)
    }

    func testSplitAtRefreshHour() {
        let f = ISO8601DateFormatter()
        let start = f.date(from: "2026-11-02T00:00:00Z")!, now = f.date(from: "2026-12-02T20:30:00Z")!
        XCTAssertEqual(f.string(from: AnthropicSpendClient.split(refreshedAt: f.date(from: "2026-12-02T17:04:11Z"), windowStart: start, now: now)),
                       "2026-12-01T00:00:00Z", "recent hours fill late: yesterday and today are estimated")
        XCTAssertEqual(f.string(from: AnthropicSpendClient.split(refreshedAt: f.date(from: "2026-11-30T09:40:00Z"), windowStart: start, now: now)),
                       "2026-11-30T09:00:00Z", "a mark further back wins")
        XCTAssertEqual(AnthropicSpendClient.split(refreshedAt: nil, windowStart: start, now: now), start, "nothing landed: all estimated")
        XCTAssertEqual(AnthropicSpendClient.split(refreshedAt: f.date(from: "2026-10-01T00:00:00Z"), windowStart: start, now: now), start)
        XCTAssertEqual(f.string(from: AnthropicSpendClient.split(refreshedAt: f.date(from: "2026-12-03T00:00:00Z"), windowStart: start, now: now)),
                       "2026-12-01T00:00:00Z", "never past yesterday's midnight")
    }

    func testFable51CacheReadRate() {
        let t = AnthropicPricing.Tokens(input: 0, output: 0, cacheRead: 1_000_000, cacheWrite5m: 0, cacheWrite1h: 0)
        XCTAssertEqual(AnthropicPricing.usd(t, model: "claude-fable-5-1", fast: false), 0.25, accuracy: 1e-9)
        XCTAssertEqual(AnthropicPricing.usd(t, model: "claude-fable-5", fast: false), 1.00, accuracy: 1e-9)
        XCTAssertEqual(AnthropicPricing.usd(t, model: "claude-mythos-5-1", fast: false), 0.25, accuracy: 1e-9)
    }

    func testDayStartIsUTC() {
        let now = ISO8601DateFormatter().date(from: "2026-12-02T23:30:00Z")!
        XCTAssertEqual(AnthropicSpendClient.iso(AnthropicSpendClient.dayStart(now)), "2026-12-02T00:00:00Z")
    }

    func testUsageEstimate() throws {
        // Shape of the legacy usage report: hourly buckets with result rows (made-up numbers).
        let json = """
        {"data":[{"starting_at":"2026-12-02T17:00:00Z","ending_at":"2026-12-02T18:00:00Z","results":[
          {"uncached_input_tokens":1000000,"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":1000000},
           "cache_read_input_tokens":1000000,"output_tokens":1000000,"api_key_id":"apikey_A","model":"claude-fable-5-2","speed":"standard"},
          {"uncached_input_tokens":0,"cache_creation":{},"cache_read_input_tokens":0,"output_tokens":1000000,
           "api_key_id":"apikey_A","model":"claude-opus-5-5","speed":"fast"}]},
          {"starting_at":"2026-12-02T18:00:00Z","ending_at":"2026-12-02T19:00:00Z","results":[]}],
         "has_more":false,"next_page":null}
        """
        let page = try AnthropicSpendClient.decodeUsage(Data(json.utf8))
        // Fable 5.2: 8 in + 10 (5m write = 1.25×) + 0.20 read + 40 out = 58.20; Opus 5.5 fast: 20 × 2 = 40
        XCTAssertEqual(page.rows.map(\.1).reduce(0, +), 98.20, accuracy: 1e-6)
        XCTAssertEqual(AnthropicSpendClient.iso(try XCTUnwrap(page.through)), "2026-12-02T18:00:00Z")   // empty bucket ignored
        let snap = AnthropicSpendClient.snapshot(actual: ["apikey_A": 10], estimated: ["apikey_A": 5], names: [:],
                                                 costThrough: Date(), now: Date())
        XCTAssertEqual(snap.keys.first?.totalUSD, 15)
    }

    func testRowsCarryTheirDay() throws {
        let cost = #"{"data":[{"starting_at":"2026-12-01T00:00:00Z","ending_at":"2026-12-02T00:00:00Z","group":{"api_key_id":"apikey_A"},"cost":{"currency":"USD","amount":"250"}}],"has_more":false}"#
        let row = try XCTUnwrap(AnthropicSpendClient.decodeCost(Data(cost.utf8)).rows.first)
        XCTAssertEqual(row.2.map(AnthropicSpendClient.iso), "2026-12-01T00:00:00Z")
        let usage = #"{"data":[{"starting_at":"2026-12-02T17:00:00Z","ending_at":"2026-12-02T18:00:00Z","results":[{"output_tokens":1000000,"api_key_id":"apikey_A","model":"claude-opus-5-5","speed":"standard"}]}],"has_more":false}"#
        let hour = try XCTUnwrap(AnthropicSpendClient.decodeUsage(Data(usage.utf8)).rows.first)
        XCTAssertEqual(hour.2.map(AnthropicSpendClient.iso), "2026-12-02T17:00:00Z", "an hourly row keeps its bucket start")
    }

    func testDailyCoversEveryDayThroughToday() throws {
        let now = try XCTUnwrap(AnthropicSpendClient.parseDate("2026-12-14T09:30:00Z"))
        let today = AnthropicSpendClient.dayStart(now)
        let start = today.addingTimeInterval(-30 * 86400)
        let yesterday = today.addingTimeInterval(-86400)
        let days = AnthropicSpendClient.daily(actual: [start: 4, start.addingTimeInterval(86400): 6],
                                              estimated: [yesterday: 2, today: 1.5], windowStart: start, now: now)
        XCTAssertEqual(days.count, 31, "30 days back plus today")
        XCTAssertEqual(days.first?.totalUSD, 4)
        XCTAssertEqual(days[1].actualUSD, 6)
        XCTAssertEqual(days[29].estimatedUSD, 2)
        XCTAssertEqual(days.last?.day, today)
        XCTAssertEqual(days.last?.totalUSD, 1.5)
        XCTAssertEqual(days.map(\.totalUSD).reduce(0, +), 13.5, accuracy: 1e-9)
    }

    func testModelUsageKeepsKeyModelAndTokens() throws {
        let json = """
        {"data":[{"starting_at":"2026-12-01T00:00:00Z","ending_at":"2026-12-02T00:00:00Z","results":[
           {"api_key_id":"apikey_A","model":"claude-opus-5-5","speed":"standard","uncached_input_tokens":1000000,"output_tokens":100000,
            "cache_read_input_tokens":2000000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}},
           {"api_key_id":null,"model":"claude-opus-5-5","uncached_input_tokens":5,"output_tokens":5}]}],
         "has_more":true,"next_page":"page_Y"}
        """
        let page = try AnthropicSpendClient.decodeModelUsage(Data(json.utf8))
        XCTAssertEqual(page.rows.count, 2)
        XCTAssertEqual(page.rows[0].id, "apikey_A")
        XCTAssertEqual(page.rows[0].model, "claude-opus-5-5")
        XCTAssertEqual(page.rows[0].tokens.output, 100_000)
        XCTAssertGreaterThan(page.rows[0].usd, 0)
        XCTAssertNil(page.rows[1].id)
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.nextPage, "page_Y")
        XCTAssertThrowsError(try AnthropicSpendClient.decodeModelUsage(Data("[]".utf8)))
    }

    func testPerKeyDailySeries() {
        let cal = OpenRouter.utcCalendar
        let now = ISO8601DateFormatter().date(from: "2026-12-14T12:00:00Z")!
        let today = cal.startOfDay(for: now), start = today.addingTimeInterval(-30 * 86400)
        let names = ["apikey_A": (name: "alpha", hint: String?.none, active: true), "apikey_B": (name: "beta", hint: String?.none, active: true)]
        let snap = AnthropicSpendClient.snapshot(
            actual: ["apikey_A": 7], estimated: ["apikey_A": 2], names: names, costThrough: today.addingTimeInterval(-86400), now: now,
            keyActualByDay: ["apikey_A": [start: 3, today.addingTimeInterval(-2 * 86400): 4]],
            keyEstimatedByDay: ["apikey_A": [today: 2]], windowStart: start,
            models: ["apikey_A": [AnthropicModelUse(model: "m", usd: 9, inputTokens: 1, outputTokens: 2, cacheReadTokens: 3, cacheWriteTokens: 4)]])
        let a = snap.keys.first { $0.id == "apikey_A" }!, b = snap.keys.first { $0.id == "apikey_B" }!
        XCTAssertEqual(a.daily.count, 31)
        XCTAssertEqual(a.daily.first?.actualUSD, 3)
        XCTAssertEqual(a.daily.last?.day, today)
        XCTAssertEqual(a.daily.last?.estimatedUSD, 2)
        XCTAssertEqual(a.daily.reduce(0) { $0 + $1.totalUSD }, 9, accuracy: 1e-9)
        XCTAssertEqual(a.models.first?.totalTokens, 10)
        XCTAssertEqual(b.daily.count, 31, "a key with no spend still has an all-zero series")
        XCTAssertEqual(b.daily.reduce(0) { $0 + $1.totalUSD }, 0)
        // The cost report failed: no daily series at all, so the card says so rather than drawing zeros.
        let failed = AnthropicSpendClient.snapshot(actual: [:], names: names, costThrough: today, now: now)
        XCTAssertTrue(failed.keys.allSatisfy { $0.daily.isEmpty && $0.models.isEmpty })
    }
}
