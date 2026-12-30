import Foundation
import XCTest
@testable import AgentsMonitorKit

/// Another person signs in, in the profile folder or with "Sign In Again": the old numbers are not theirs.
@MainActor
final class OtherPersonTests: XCTestCase {
    private var dir: URL!
    private var suite = ""

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("am-person-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        suite = "qa.\(UUID().uuidString)"
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func body(_ percent: Int) -> String { #"{"limits":[{"kind":"session","percent":\#(percent),"resets_at":"2099-01-01T00:00:00Z"}]}"# }

    // The saved answer

    func testASavedAnswerCountsForItsOwnerOnly() async throws {
        let file = dir.appendingPathComponent("x.usage.json")
        let answers = TokenAnswers(.init(body: body(80)), .init(body: body(5)))
        let client = UsageClient(session: answers.session)
        let a = try await client.fetch(accessToken: "qa-a", sharedFile: file, owner: "a")
        let again = try await client.fetch(accessToken: "qa-a", sharedFile: file, owner: "a")
        XCTAssertEqual([a, again].map(\.worstPercent), [80, 80])
        XCTAssertEqual(answers.requests.count, 1, "reused for the same person")
        let b = try await client.fetch(accessToken: "qa-b", sharedFile: file, owner: "b")
        XCTAssertEqual(b.worstPercent, 5)
    }

    func testAPauseOfAnotherPersonDoesNotHoldThisOne() async throws {
        let file = dir.appendingPathComponent("x.usage.json")
        SharedUsageCache.write(.init(fetched_at: Date().timeIntervalSince1970 - 900, body: body(80), throttled_until: Date().timeIntervalSince1970 + 900, owner: "a"), to: file)
        let client = UsageClient(session: StubProtocol.session { [body = body(5)] _ in .init(body: body) })
        let b = try await client.fetch(accessToken: "qa-b", sharedFile: file, owner: "b")
        XCTAssertEqual(b.worstPercent, 5)
    }

    func testAFileOfAnOlderVersionStillCounts() async throws {
        let file = dir.appendingPathComponent("x.usage.json")
        try Data(#"{"fetched_at":\#(Date().timeIntervalSince1970 - 60),"body":"{\"limits\":[]}","throttled_until":0}"#.utf8).write(to: file)
        let client = UsageClient(session: StubProtocol.session { _ in .init(status: 500) })
        _ = try await client.fetch(accessToken: "qa-a", sharedFile: file, owner: "a")
    }

    func testAnOlderVersionReadsTheNewFile() throws {
        struct Old: Codable { var fetched_at: Double?; var body: String?; var throttled_until: Double? }
        let file = dir.appendingPathComponent("x.usage.json")
        SharedUsageCache.write(.init(fetched_at: 1, body: "{}", throttled_until: 2, owner: "a"), to: file)
        let old = try JSONDecoder().decode(Old.self, from: Data(contentsOf: file))
        XCTAssertEqual(old.body, "{}")
    }

    func testTwoFoldersOfTheSameNameHaveTwoFiles() {
        func name(_ path: String) -> String { SharedUsageCache.file(configDir: path, in: dir, home: "/Users/r").lastPathComponent }
        XCTAssertNotEqual(name("/a/work"), name("/b/work"))
        XCTAssertNotEqual(name("/Users/r/a/work"), name("/Users/r/work"))
        XCTAssertEqual(name("/a/work"), name("/a/work/"))
        XCTAssertEqual(name("/Users/r/.claude-work"), ".claude-work.usage.json", "a profile folder keeps the file it has")
    }

    // The numbers in memory

    private func store(_ answers: TokenAnswers) throws -> (AppStore, Account) {
        try Data(#"{"tokens":{"access_token":"qa-fake-access","account_id":"qa"}}"#.utf8).write(to: dir.appendingPathComponent("auth.json"))
        let store = madeUpStore()
        store.defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        store.usageHistory = UsageHistory(url: dir.appendingPathComponent("history.jsonl"))
        store.anthropicSpendFetchedAt = Date()
        store.codexClient = CodexUsageClient(session: answers.session)
        let account = Account(name: "qa", kind: .local(configDirPath: dir.path), provider: .codex)
        store.accounts = [account]
        return (store, account)
    }
    private let good = StubProtocol.Answer(body: #"{"rate_limit":{"primary_window":{"used_percent":80,"limit_window_seconds":18000}}}"#)

    func testANewSignInForgetsTheOldNumbersAndPauses() async throws {
        let (store, account) = try store(TokenAnswers(good, .init(status: 500)))
        await store.refresh()
        guard case .ok? = store.states[account.id] else { return XCTFail("no numbers") }
        store.rateLimitedUntil[account.id] = Date().addingTimeInterval(600)
        store.replaceAccounts(with: store.accounts, changed: [account.id])
        XCTAssertEqual(store.states[account.id], .idle)
        await store.refresh(force: true)
        guard case .failed? = store.states[account.id] else { return XCTFail("\(String(describing: store.states[account.id]))") }
    }

    func testAnAnswerForTheOldSignInIsDropped() async throws {
        var slow = good
        slow.delay = 0.4
        let (store, account) = try store(TokenAnswers(slow, .init(status: 500)))
        let poll = Task { await store.refresh() }
        try await Task.sleep(nanoseconds: 150_000_000)
        store.replaceAccounts(with: store.accounts, changed: [account.id])
        await store.refresh(force: true)   // queued: the running check goes once more
        await poll.value
        guard case .failed? = store.states[account.id] else { return XCTFail("\(String(describing: store.states[account.id]))") }
        XCTAssertNil(store.history[account.id], "and it leaves no point in the graph")
    }

    func testAfterARestartTheGraphsLastPointIsNotAnotherPersons() {
        let now = Date()
        let point = UsageSample(account: UUID(), snapshot: UsageSnapshot(limits: [LimitInfo(kind: "weekly_all", group: nil, percent: 80, severity: .normal,
            resetsAt: now.addingTimeInterval(86400), modelDisplayName: nil, isActive: true)], spend: nil), at: now.addingTimeInterval(-600))
        func seed(_ owner: String?, _ email: String?) -> UsageSnapshot? {
            AppStore.seed(saved: .init(fetched_at: now.timeIntervalSince1970 - 900, body: body(80), throttled_until: 0, owner: owner), email: email, latest: point, now: now)
        }
        let a = SharedUsageCache.owner(email: "a@example.com", token: "")
        XCTAssertNil(seed(a, "b@example.com"))
        XCTAssertNotNil(seed(a, "A@example.com"))
        XCTAssertNotNil(seed(nil, "b@example.com"), "a file of 1.25.0 names nobody")
        XCTAssertNotNil(seed(a, nil), "the email can't be read: nothing says it is someone else")
    }

    func testAForcedCheckAsksOnlyForWhatIsNew() {
        let now = Date()
        let own = Account(name: "Work", kind: .remote), local = Account(name: "x", kind: .local(configDirPath: "/nowhere"))
        func read(_ age: TimeInterval) -> AccountState { .ok(UsageSnapshot(limits: [], spend: nil, fetchedAt: now.addingTimeInterval(-age))) }
        XCTAssertTrue(AppStore.isJustRead(own, state: read(5), now: now))
        XCTAssertFalse(AppStore.isJustRead(own, state: read(25), now: now))
        XCTAssertFalse(AppStore.isJustRead(own, state: read(-86400), now: now), "the clock was set back")
        for state in [AccountState.idle, .needsCredentialsRepaste, .failed("x"), nil] { XCTAssertFalse(AppStore.isJustRead(own, state: state, now: now)) }
        XCTAssertFalse(AppStore.isJustRead(local, state: read(5), now: now), "its cache answers")
    }

    func testAnotherPersonDoesNotInheritThePause() {
        let store = madeUpStore()
        let id = UUID()
        store.noteEmails([id: "a@example.com"])
        store.rateLimitedUntil[id] = Date().addingTimeInterval(600)
        store.backoffState[id] = BackoffLadder()
        store.noteEmails([id: "a@example.com"])
        XCTAssertNotNil(store.rateLimitedUntil[id])
        store.noteEmails([id: "b@example.com"])
        XCTAssertNil(store.rateLimitedUntil[id])
        XCTAssertNil(store.backoffState[id])
    }

    func testAnotherEmailInTheFolderForgetsTheOldNumbers() {
        let store = madeUpStore()
        let id = UUID()
        store.lastSnapshot[id] = UsageSnapshot(limits: [], spend: nil)
        store.states[id] = .ok(UsageSnapshot(limits: [], spend: nil))
        store.noteEmails([id: "a@example.com"])
        XCTAssertNotNil(store.lastSnapshot[id], "seen for the first time")
        store.noteEmails([id: "A@example.com"])
        XCTAssertNotNil(store.lastSnapshot[id])
        store.noteEmails([:])
        store.noteEmails([id: "a@example.com"])
        XCTAssertNotNil(store.lastSnapshot[id], "unreadable for a moment")
        store.noteEmails([id: "b@example.com"])
        XCTAssertNil(store.lastSnapshot[id])
        XCTAssertEqual(store.states[id], .idle, "nor shown while the new person's are on their way")
    }
}
