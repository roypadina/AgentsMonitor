import Foundation
import XCTest
@testable import AgentsMonitorKit

/// The Mac's clock ran three days ahead for a while and was set right again: nothing it left behind may hold anything up.
@MainActor
final class WrongClockTests: XCTestCase {
    private let ahead: TimeInterval = 3 * 86400
    private var dir: URL!
    private var suite = ""

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("am-clock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        suite = "qa.\(UUID().uuidString)"
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// One Codex account with a made-up login and a stub server; no Keychain, no real file.
    private func store() throws -> (AppStore, Account) {
        try Data(#"{"tokens":{"access_token":"qa-fake-access","account_id":"qa"}}"#.utf8).write(to: dir.appendingPathComponent("auth.json"))
        let store = madeUpStore()
        store.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        store.usageHistory = UsageHistory(url: dir.appendingPathComponent("history.jsonl"))
        store.anthropicSpendFetchedAt = Date()  // its key is in the Keychain: not asked for here
        store.codexClient = CodexUsageClient(session: StubProtocol.session { _ in
            .init(body: #"{"rate_limit":{"primary_window":{"used_percent":21,"limit_window_seconds":18000}}}"#)
        })
        let account = Account(name: "qa", kind: .local(configDirPath: dir.path), provider: .codex)
        store.accounts = [account]
        return (store, account)
    }

    func testChecksGoOn() async throws {
        let (store, account) = try store()
        store.lastRefresh = Date().addingTimeInterval(ahead)
        store.rateLimitedUntil[account.id] = Date().addingTimeInterval(ahead)
        await store.refresh()
        guard case .ok? = store.states[account.id] else { return XCTFail("\(String(describing: store.states[account.id]))") }
        XCTAssertEqual(try XCTUnwrap(store.lastRefresh).timeIntervalSinceNow, 0, accuracy: 5)
    }

    func testAPauseSetByTheServerStillHolds() async throws {
        let (store, account) = try store()
        store.rateLimitedUntil[account.id] = Date().addingTimeInterval(15 * 60)
        await store.refresh()
        guard case .rateLimited? = store.states[account.id] else { return XCTFail("asked during the pause") }
        store.lastRefresh = Date().addingTimeInterval(-5)
        store.rateLimitedUntil = [:]
        await store.refresh()
        guard case .rateLimited? = store.states[account.id] else { return XCTFail("asked twice within 20 seconds") }
    }

    func testTheGraphGetsNewPoints() async throws {
        let (store, account) = try store()
        let snapshot = UsageSnapshot(limits: [], spend: nil)
        let past = UsageSample(account: account.id, snapshot: snapshot, at: Date().addingTimeInterval(-3600))
        store.history[account.id] = [past, UsageSample(account: account.id, snapshot: snapshot, at: Date().addingTimeInterval(ahead))]
        await store.refresh()
        let points = try XCTUnwrap(store.history[account.id])
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points.first, past)
        XCTAssertEqual(try XCTUnwrap(points.last).date.timeIntervalSinceNow, 0, accuracy: 5)
        XCTAssertEqual(store.usageHistory.load(since: .distantPast).count, 1, "and it is saved")
    }

    func testSavedPointsFromTheFutureAreLeftOut() {
        let now = Date()
        let samples = [-60.0, 0, ahead].map { OpenRouterSample(t: now.timeIntervalSince1970 + $0, id: "k", u: 1) }
        XCTAssertEqual(AppStore.upToNow(samples, now: now, \.t).count, 2)
    }

    func testSpendIsSampledAgain() {
        let store = madeUpStore()
        store.openRouterHistory = OpenRouterHistory(url: dir.appendingPathComponent("or.jsonl"))
        store.openRouterKeys = [OpenRouterKeyConfig(id: "k", source: .pasted, nickname: nil, lastName: nil, lastLabel: "K")]
        let now = Date()
        store.openRouterSamples["k"] = [OpenRouterSample(t: now.timeIntervalSince1970 + ahead, id: "k", u: 1)]
        store.applyOpenRouter(OpenRouterFetch(pasted: ["k": OpenRouterKeyUsage(id: "k", label: "K", usage: 5)]), now: now)
        XCTAssertEqual(store.openRouterSamples["k"]?.map(\.u), [5])
    }

    func testExtraUsageAlertsAgain() {
        var engine = AlertEngine()
        let account = Account(name: "Work", kind: .remote)
        let now = Date()
        func spend(_ used: Int, at: Date) -> Int {
            let info = SpendInfo(usedMinor: used, limitMinor: nil, exponent: 2, currency: "USD", percent: 0, severity: .normal, enabled: true)
            return engine.evaluate(account: account, state: .ok(UsageSnapshot(limits: [], spend: info)), now: at).count
        }
        XCTAssertEqual(spend(100, at: now.addingTimeInterval(ahead)), 0)
        XCTAssertEqual(spend(200, at: now.addingTimeInterval(ahead + 60)), 1)
        XCTAssertEqual(spend(300, at: now), 1)
    }

    func testSavedAnswersFromTheFutureAreNotFresh() {
        let now = Date(), t = now.timeIntervalSince1970
        XCTAssertEqual(SharedUsageCache.decide(.init(fetched_at: t + ahead, body: "{}", throttled_until: 0), now: now), .fetch)
        XCTAssertEqual(SharedUsageCache.decide(.init(fetched_at: t - 9000, body: "{}", throttled_until: t + ahead), now: now), .fetch)
        XCTAssertEqual(SharedUsageCache.decide(.init(fetched_at: nil, body: nil, throttled_until: t + ahead), now: now), .fetch)
        XCTAssertEqual(SharedUsageCache.decide(.init(fetched_at: t + 1, body: "{}", throttled_until: 0), now: now), .use("{}"), "a second is no wrong clock")
        XCTAssertEqual(SharedUsageCache.decide(.init(fetched_at: t - 9000, body: "{}", throttled_until: t + 86400), now: now), .lastKnown)
    }

    func testAPauseIsAtMostADay() async {
        let file = dir.appendingPathComponent("x.usage.json")
        let client = UsageClient(session: StubProtocol.session { _ in .init(status: 429, headers: ["Retry-After": "300000000000"]) })
        _ = try? await client.fetch(accessToken: "qa-fake", sharedFile: file)
        XCTAssertEqual((SharedUsageCache.read(file)?.throttled_until ?? 0) - Date().timeIntervalSince1970, 86400, accuracy: 5)
    }

    func testOldNumbersLeaveTheMenuBar() {
        let snapshot = UsageSnapshot(limits: [], spend: nil, fetchedAt: Date().addingTimeInterval(ahead))
        XCTAssertNil(AppStore.menuBarSnapshot(.stale(snapshot, error: "x")))
    }
}
