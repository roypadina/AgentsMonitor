import XCTest
@testable import AgentsMonitorKit

/// `agy usage --json`. Every value here is invented; the field names were read from the tool, whose real answer has not been seen.
final class GeminiUsageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_300_000)   // 26 Dec 2026
    private let groups = """
    "groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"g5","name":"5-hour limit","window":"5h","remaining_fraction":0.75,"reset_time":"2026-12-26T18:00:00Z"},
        {"id":"gw","name":"Weekly limit","window":"weekly","remaining_fraction":0.4,"reset_time":"2026-12-30T08:00:00.000Z"}]},
      {"name":"Claude and GPT models","buckets":[
        {"name":"5-hour limit","window":"18000s","remaining_fraction":1,"reset_time":"2026-12-26T18:00:00Z"},
        {"name":"Weekly limit","window":"604800s","remaining_fraction":0.1}]}]
    """

    private func decode(_ json: String) throws -> UsageSnapshot { try UsageSnapshot.decodeGemini(Data(json.utf8), fetchedAt: now) }
    private func one(_ bucket: String, group: String = "Gemini Models") throws -> UsageSnapshot {
        try decode(#"{"groups":[{"name":"\#(group)","buckets":[\#(bucket)]}]}"#)
    }

    func testTwoGroupsEachWithItsOwnWindows() throws {
        let s = try decode("{\(groups)}")
        XCTAssertEqual(s.limits.map(\.label), ["Session", "Week", "Session · Claude and GPT", "Week · Claude and GPT"])
        XCTAssertEqual(s.limits.map(\.percent), [25, 60, 0, 90], "used is what is not left")
        XCTAssertEqual(s.limits.map(\.windowLength), [18000, 604_800, 18000, 604_800])
        XCTAssertEqual(s.limits[1].resetsAt, ISO8601DateFormatter().date(from: "2026-12-30T08:00:00Z"))
        XCTAssertNil(s.limits[3].resetsAt)
        XCTAssertEqual(s.blockingPercent, 60, "the other models' limit doesn't stop Gemini")
        XCTAssertEqual(s.notes, [])
        let back = UsageSnapshot(sample: UsageSample(account: UUID(), snapshot: s, at: now))
        XCTAssertEqual(Set(back.limits.map(\.id)), Set(s.limits.map(\.id)), "graphs and a relaunch keep the rows")
    }

    /// The outer wrapper is not known: the groups are found wherever they are.
    func testAnyWrapper() throws {
        for json in ["{\"usage\":{\(groups)}}", "[{\"type\":\"result\",\"data\":{\"quota\":{\(groups)}}}]",
                     String(decoding: try JSONSerialization.data(withJSONObject: ["response": "{\(groups)}"]), as: UTF8.self)] {
            XCTAssertEqual(try decode(json).limits.count, 4, json)
        }
    }

    func testOnlyNothingLeftIsFull() throws {
        XCTAssertEqual(try one(#"{"window":"5h","remaining_fraction":0}"#).limits.map(\.percent), [100])
        XCTAssertEqual(try one(#"{"window":"5h","remaining_fraction":0.001}"#).limits.map(\.percent), [99])
    }

    /// A value that is not a share from 0 to 1 is not a number to show, and no value at all is not "0 left".
    func testUnknownValuesAreNeverNumbers() throws {
        for bad in ["", #","remaining_fraction":null"#, #","remaining_fraction":true"#, #","remaining_fraction":"0.5""#, #","remaining_fraction":63"#, #","remaining_fraction":-1"#] {
            let s = try one(#"{"window":"5h","remaining_fraction":0.5},{"window":"weekly"\#(bad)}"#)
            XCTAssertEqual(s.limits.map(\.label), ["Session"], bad)
            XCTAssertEqual(s.notes, ["Week: Google sends no number for it now."], bad)
            XCTAssertThrowsError(try one(#"{"window":"weekly"\#(bad)}"#), "no number at all is an answer this version can't read")
        }
    }

    func testAmountWithoutAShareIsALineNotAPercent() throws {
        let s = try one(#"{"window":"weekly","remaining_amount":"12"}"#, group: "Claude and GPT models")
        XCTAssertEqual(s.limits, [])
        XCTAssertEqual(s.notes, ["Week · Claude and GPT: 12 left. Google sends no percent for it."])
        XCTAssertThrowsError(try one(#"{"window":"weekly","remaining_amount":"plenty"}"#))
    }

    func testChangedShapes() throws {
        for json in ["", "{}", "[]", "null", "7", "not json", #"{"groups":[]}"#, #"{"groups":{"a":1}}"#, #"{"groups":[{"name":"Gemini"}]}"#,
                     #"{"groups":[{"name":"Gemini","buckets":[{"window":"5h","disabled":true,"remaining_fraction":0.5}]}]}"#, #"{"groups":[{"buckets":[1,2]}]}"#] {
            XCTAssertThrowsError(try decode(json), json)
        }
        XCTAssertEqual(try one(#"{"window":"5h","remainingFraction":0.5,"resetTime":"2026-12-26T18:00:00Z"}"#).limits.map(\.percent), [50])
        let odd = try one(#"{"window":"FORTNIGHT","name":"Sprint limit","remaining_fraction":0.5}"#)
        XCTAssertEqual(odd.limits.map(\.label), ["Sprint Limit"], "an unknown window keeps its own name")
        XCTAssertNil(try one(#"{"window":"5h","remaining_fraction":0.5,"reset_time":"2026-12-01T00:00:00Z"}"#).limits[0].resetsAt, "a reset in the past")
        XCTAssertEqual(try one(#"{"window":"5h","remaining_fraction":0.5},{"window":"5h","remaining_fraction":0.2}"#).limits.map(\.percent), [80])
    }

    // MARK: Running the tool (stand-ins, never the real one)

    private func tool(_ script: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fake-agy-\(UUID().uuidString)")
        try "#!/bin/sh\n\(script)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.path
    }

    private func failure(_ result: Result<UsageSnapshot, GeminiError>) -> GeminiError? {
        if case .failure(let e) = result { return e }
        return nil
    }

    func testGoodRunGetsOnlyTheUsageCommandAndNoUpdate() async throws {
        let path = try tool(#"""
        [ "$*" = "usage --json" ] && [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ] && [ -z "$(ls)" ] && [ -z "$(cat)" ] || exit 9
        echo '{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.5}]}]}'
        """#)
        let result = await GeminiUsageClient.ask(tool: path)
        XCTAssertEqual(try result.get().limits.map(\.percent), [50])
    }

    func testEveryFailureHasItsReason() async throws {
        let none = await GeminiUsageClient.ask(tool: nil)
        XCTAssertEqual(failure(none), .toolMissing)
        let cases: [(String, GeminiError)] = [
            ("echo 'Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.' >&2; exit 1", .signedOut),
            ("echo 'authentication required' >&2; exit 1", .signedOut),
            ("exit 2", .apiKeyLogin), ("echo boom >&2; exit 1", .failed), ("kill -9 $$", .failed),
            ("echo '{\"new\":\"shape\"}'", .unreadable), ("true", .unreadable),
        ]
        for (script, want) in cases {
            let got = await GeminiUsageClient.ask(tool: try tool(script))
            XCTAssertEqual(failure(got), want, script)
        }
    }

    /// Slow, deaf to a polite stop, or endless output: it ends, and soon.
    func testASlowOrEndlessToolIsStopped() async throws {
        let start = Date()
        let slow = await GeminiUsageClient.ask(tool: try tool("trap '' TERM; while :; do sleep 0.1; done"), timeout: 0.5)
        XCTAssertEqual(failure(slow), .timedOut)
        // A child that outlives the tool and keeps its output open must not hold the answer.
        let child = await GeminiUsageClient.ask(tool: try tool("sleep 8 & exit 1"), timeout: 5)
        XCTAssertEqual(failure(child), .failed)
        let endless = await GeminiUsageClient.ask(tool: try tool("yes"), timeout: 5)
        XCTAssertEqual(failure(endless), .unreadable)
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
    }

    /// The copy inside Gemini.app updates itself in place and breaks that app: never used, not even behind a link.
    func testToolPathSkipsAnAppsOwnCopy() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agy-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let helpers = dir.appendingPathComponent("Gemini.app/Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        for url in [helpers.appendingPathComponent("agy"), dir.appendingPathComponent("real")] {
            FileManager.default.createFile(atPath: url.path, contents: Data(), attributes: [.posixPermissions: 0o755])
        }
        let link = dir.appendingPathComponent("agy").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: helpers.appendingPathComponent("agy").path)
        let real = dir.appendingPathComponent("real").path
        XCTAssertNil(GeminiUsageClient.toolPath(places: [dir.path + "/missing", link]))
        XCTAssertEqual(GeminiUsageClient.toolPath(places: [link, real]), real)
    }

    func testAsksAtACalmPaceAndOnceAtATime() async {
        actor Count { var n = 0; func up() -> Int { n += 1; return n } }
        let count = Count()
        let good = UsageSnapshot(limits: [], spend: nil)
        let client = GeminiUsageClient { let n = await count.up(); try? await Task.sleep(nanoseconds: 50_000_000); return n == 1 ? .failure(.signedOut) : .success(good) }
        async let a = client.usage(), b = client.usage()
        _ = await (a, b)
        var n = await count.n; XCTAssertEqual(n, 1, "two at once share one run")
        _ = await client.usage(); n = await count.n; XCTAssertEqual(n, 1)
        _ = await client.usage(now: Date().addingTimeInterval(130)); n = await count.n; XCTAssertEqual(n, 2, "a failure is asked again after two minutes")
        _ = await client.usage(now: Date().addingTimeInterval(500)); n = await count.n; XCTAssertEqual(n, 2, "a good answer holds for ten")
        _ = await client.usage(now: Date().addingTimeInterval(700)); n = await count.n; XCTAssertEqual(n, 3)
        _ = await client.usage(fresh: true); n = await count.n; XCTAssertEqual(n, 4)
    }

    // MARK: In the app

    func testStatesAndMessages() {
        XCTAssertEqual(AppStore.geminiState(.failure(.signedOut)), .notLoggedIn)
        for error in [GeminiError.toolMissing, .apiKeyLogin, .timedOut, .unreadable, .failed] {
            XCTAssertEqual(AppStore.geminiState(.failure(error)), .failed(error.message))
            XCTAssertTrue(error.message.hasPrefix("Not available: "))
        }
    }

    @MainActor
    func testNeverFoundByItselfAndCountsInTheMenuBar() throws {
        XCTAssertFalse(AppStore.discoverLocalAccounts(home: FileManager.default.temporaryDirectory.path, includeClaude: false).contains { $0.provider == .gemini }, "only added by hand")
        let store = madeUpStore()
        let account = AppStore.geminiAccount(home: "/tmp/x")
        store.accounts = [account]
        store.settings.look.numberSource = .session
        store.states[account.id] = .ok(try one(#"{"window":"weekly","remaining_fraction":0.4}"#))
        XCTAssertEqual(store.menuBarModel.number, 60)
        store.states[account.id] = .ok(try one(#"{"window":"weekly","remaining_fraction":0.3}"#, group: "Claude and GPT models"))
        XCTAssertEqual(store.menuBarModel.number, 70)
    }

    @MainActor
    func testASlowToolNeverHoldsThePoll() async throws {
        let store = madeUpStore()
        let account = AppStore.geminiAccount(home: "/tmp/x")
        store.accounts = [account]
        store.anthropicSpendFetchedAt = Date()  // not due: a test must not read a real key or ask Anthropic
        // A failure on purpose: a good answer would be written to the history file.
        store.geminiClient = GeminiUsageClient { try? await Task.sleep(nanoseconds: 1_500_000_000); return .failure(.timedOut) }
        let start = Date()
        await store.refresh(force: true)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1, "the poll is over while the tool still runs")
        XCTAssertNil(store.states[account.id])
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertEqual(store.states[account.id], .failed(GeminiError.timedOut.message))
    }

    @MainActor
    func testAlertsFollowTheUsersThresholds() throws {
        var engine = AlertEngine(thresholds: AlertThresholds(warning: 85, critical: 95))
        let account = AppStore.geminiAccount(home: "/tmp/x")
        let alerts = engine.evaluate(account: account, state: .ok(try decode("{\(groups)}")), now: now)
        XCTAssertEqual(alerts.map(\.title), ["Gemini — Week · Claude and GPT"])
        XCTAssertEqual(engine.evaluate(account: account, state: .notLoggedIn, now: now), [])
    }
}
