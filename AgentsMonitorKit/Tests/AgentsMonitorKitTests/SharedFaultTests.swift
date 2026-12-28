import Foundation
import XCTest
@testable import AgentsMonitorKit

/// Answers every request of a session itself; nothing leaves the Mac. One set of answers per session.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Answer { var status = 200; var body = "{}"; var headers: [String: String] = [:]; var delay: TimeInterval = 0; var fails = false }
    private static let lock = NSLock()
    private static var answers: [String: (inout URLRequest) -> Answer] = [:]
    private static let header = "X-Stub"

    static func session(_ answer: @escaping (URLRequest) -> Answer) -> URLSession {
        let id = UUID().uuidString
        lock.withLock { answers[id] = { answer($0) } }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        config.httpAdditionalHeaders = [header: id]
        return URLSession(configuration: config)
    }

    static func body(of request: URLRequest) -> String {
        guard let stream = request.httpBodyStream else { return String(decoding: request.httpBody ?? Data(), as: UTF8.self) }
        stream.open(); defer { stream.close() }
        var bytes = [UInt8](repeating: 0, count: 65536), all = Data()
        while case let n = stream.read(&bytes, maxLength: bytes.count), n > 0 { all.append(contentsOf: bytes[..<n]) }
        return String(decoding: all, as: UTF8.self)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let id = request.value(forHTTPHeaderField: Self.header), let make = Self.lock.withLock({ Self.answers[id] }) else {
            return client!.urlProtocol(self, didFailWithError: URLError(.badURL))
        }
        var asked = request
        let answer = make(&asked)
        DispatchQueue.global().asyncAfter(deadline: .now() + answer.delay) { [self] in
            if answer.fails { return client!.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) }
            let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!
            client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client!.urlProtocol(self, didLoad: Data(answer.body.utf8))
            client!.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}

final class AlertFaultTests: XCTestCase {
    private let account = Account(name: "Work", kind: .remote)
    private let now = Date(timeIntervalSince1970: 1_786_363_200)

    private func usage(_ percent: Int, reset: Date?) -> AccountState {
        .ok(UsageSnapshot(limits: [LimitInfo(kind: "session", group: nil, percent: percent, severity: .normal, resetsAt: reset,
                                             modelDisplayName: nil, isActive: true)], spend: nil, fetchedAt: now))
    }

    private func extra(_ used: Int) -> AccountState {
        .ok(UsageSnapshot(limits: [], spend: SpendInfo(usedMinor: used, limitMinor: nil, exponent: 2, currency: "USD", percent: 0,
                                                       severity: .normal, enabled: true), fetchedAt: now))
    }

    func testALimitAroundTheLineAlertsOnce() {
        var engine = AlertEngine()
        let reset = now.addingTimeInterval(3600)
        func levels(_ percents: [Int]) -> [AlertLevel] {
            percents.flatMap { engine.evaluate(account: account, state: usage($0, reset: reset), now: now) }.map(\.level)
        }
        XCTAssertEqual(levels([80, 79, 80, 76, 81]), [.warning])
        XCTAssertEqual(levels([95, 94, 95, 91, 96]), [.critical])
        XCTAssertEqual(levels([90, 95]), [.critical], "clearly below the critical line: armed again")
        XCTAssertEqual(levels([75, 80]), [.warning], "clearly below the warning line: armed again")
        // A new window starts from nothing.
        XCTAssertEqual(engine.evaluate(account: account, state: usage(80, reset: reset.addingTimeInterval(18000)), now: now).map(\.level), [.warning])
    }

    func testMovingTheLineArmsItAgain() {
        var engine = AlertEngine()
        let reset = now.addingTimeInterval(3600)
        func check(_ percent: Int) -> Int { engine.evaluate(account: account, state: usage(percent, reset: reset), now: now).count }
        XCTAssertEqual(check(82), 1)
        engine.thresholds = .init(warning: 85, critical: 95)
        XCTAssertEqual(check(83), 0)
        XCTAssertEqual(check(86), 1, "the line the user set now")
        XCTAssertEqual(check(84), 0)
        XCTAssertEqual(check(85), 0)
        // After a restart the level holds as before.
        var reborn = AlertEngine(thresholds: engine.thresholds)
        reborn.restoreMemory(from: engine.memorySnapshot!)
        XCTAssertEqual([84, 85].map { reborn.evaluate(account: account, state: usage($0, reset: reset), now: now).count }, [0, 0])
    }

    func testAResetTimeThatIsGoneIsNotANewWindow() {
        var engine = AlertEngine()
        let reset = now.addingTimeInterval(3600)
        XCTAssertEqual(engine.evaluate(account: account, state: usage(96, reset: reset), now: now).count, 1)
        XCTAssertEqual(engine.evaluate(account: account, state: usage(96, reset: nil), now: now), [])
        XCTAssertEqual(engine.evaluate(account: account, state: usage(0, reset: nil), now: now), [])
        XCTAssertEqual(engine.evaluate(account: account, state: usage(96, reset: reset.addingTimeInterval(18000)), now: now).count, 1)
    }

    func testSpendWhileTheSwitchWasOffIsNotReportedLater() {
        var engine = AlertEngine()
        _ = engine.evaluate(account: account, state: extra(1000), now: now)
        engine.extraUsageAlerts = false
        XCTAssertEqual(engine.evaluate(account: account, state: extra(5000), now: now), [])
        engine.extraUsageAlerts = true
        XCTAssertEqual(engine.evaluate(account: account, state: extra(5000), now: now), [])
        let alerts = engine.evaluate(account: account, state: extra(5100), now: now)
        XCTAssertEqual(alerts.count, 1, "the next rise is new, and the switch is on")
        XCTAssertTrue(alerts.first?.body.hasPrefix("$1.00 just used") == true, alerts.first?.body ?? "")
    }
}

final class SavedAnswerTests: XCTestCase {
    private var dir: URL!
    private var file: URL { dir.appendingPathComponent("x.usage.json") }
    private let account = Account(name: "Work", kind: .local(configDirPath: "/nowhere/.claude"))

    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("am-saved-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func body(_ percent: Int, resetIn: TimeInterval) -> String {
        let at = ISO8601DateFormatter().string(from: Date().addingTimeInterval(resetIn))
        return #"{"limits":[{"kind":"session","percent":\#(percent),"resets_at":"\#(at)"},{"kind":"weekly_all","percent":40,"resets_at":"2099-01-01T00:00:00Z"}]}"#
    }

    private func save(_ body: String?, age: TimeInterval, parkedFor: TimeInterval = 0) {
        let t = Date().timeIntervalSince1970
        SharedUsageCache.write(.init(fetched_at: t - age, body: body, throttled_until: parkedFor == 0 ? 0 : t + parkedFor), to: file)
    }

    /// The state the account gets, as the poll makes it.
    private func state(_ client: UsageClient) async -> AccountState {
        do { return .ok(try await client.fetch(accessToken: "qa-fake", sharedFile: file)) }
        catch { return AppStore.state(forError: error, account: account) }
    }

    func testASavedAnswerIsNotUsedOnceALimitStartedAgain() async {
        let fresh = body(0, resetIn: 18000)
        let client = UsageClient(session: StubProtocol.session { _ in .init(body: fresh) })
        save(body(96, resetIn: -10), age: 60)
        guard case .ok(let snapshot) = await state(client) else { return XCTFail("no numbers") }
        XCTAssertEqual(snapshot.limits.first?.percent, 0, "asked again instead of showing the ended window")

        // The server may lag: an answer read after the reset counts, whatever time it names.
        save(body(7, resetIn: -90), age: 60)
        guard case .ok(let lagging) = await state(client) else { return XCTFail("no numbers") }
        XCTAssertEqual(lagging.limits.first?.percent, 7, "no request per poll")
    }

    func testASavedAnswerKeepsItsOwnTime() async {
        let client = UsageClient(session: StubProtocol.session { _ in .init(status: 500) })
        save(body(20, resetIn: 3600), age: 100)
        guard case .ok(let snapshot) = await state(client) else { return XCTFail("no numbers") }
        XCTAssertEqual(snapshot.fetchedAt.timeIntervalSinceNow, -100, accuracy: 5)
    }

    func testNumbersShownDuringAWaitAreLastKnown() async {
        let client = UsageClient(session: StubProtocol.session { _ in XCTFail("asked while parked"); return .init() })
        save(body(96, resetIn: -10), age: 7200, parkedFor: 600)
        guard case .stale(let snapshot, let error) = await state(client) else { return XCTFail("shown as if just read") }
        XCTAssertEqual(snapshot.limits.map(\.kind), ["weekly_all"], "the session has started again since")
        XCTAssertEqual(snapshot.fetchedAt.timeIntervalSinceNow, -7200, accuracy: 5)
        XCTAssertTrue(error.hasPrefix("Usage API throttled — retrying "), error)
    }
}

final class SpendFaultTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_786_363_200)
    private func sample(_ minutesAgo: Double, _ u: Double) -> OpenRouterSample {
        OpenRouterSample(t: now.timeIntervalSince1970 - minutesAgo * 60, id: "k", u: u)
    }
    private func lastHour(_ samples: [OpenRouterSample], _ usage: Double) -> Double? {
        openRouterSpent(samples: samples, since: SpendWindow.lastHour.start(now: now), nowUsage: usage, maxGap: SpendWindow.lastHour.maxSampleGap)?.usd
    }

    func testTheLastHourHoldsNoSpendFromBeforeAGap() {
        // Asleep for two days, then one read: nobody knows when the $40 went.
        XCTAssertEqual(lastHour([sample(2880, 100), sample(0, 140)], 140), 0)
        XCTAssertEqual(lastHour([sample(2880, 100), sample(30, 140), sample(0, 145)], 145), 5)
        XCTAssertEqual(lastHour([sample(2880, 100)], 140), 0, "no read since")
        // Running all the time, an unchanged amount is written once an hour: still exact.
        XCTAssertEqual(lastHour([sample(120, 100), sample(65, 100), sample(5, 103)], 103), 3)
        XCTAssertEqual(lastHour([sample(65, 100)], 103), 3)
    }

    func testANightAsleepStaysInTheLast24Hours() {
        let day = SpendWindow.last24h
        func spent(_ samples: [OpenRouterSample]) -> Double? {
            openRouterSpent(samples: samples, since: day.start(now: now), nowUsage: 150, maxGap: day.maxSampleGap)?.usd
        }
        XCTAssertEqual(spent([sample(1500, 100), sample(1080, 110), sample(0, 150)]), 50)
        XCTAssertEqual(spent([sample(4000, 100), sample(1080, 110), sample(0, 150)]), 40)
    }

    func testAKeyThatFailsForAMomentRepeatsNoAllKeysAlert() {
        var engine = AlertEngine()
        let rule = SpendRule(scope: .allKeys, window: .utcDay, threshold: 20)
        func poll(_ a: Double, _ b: Double, bFails: Bool = false) -> Int {
            let keys = [OpenRouterKeyUsage(id: "a", label: "A", usageDaily: a),
                        OpenRouterKeyUsage(id: "b", label: "B", usageDaily: b, error: bFails ? "timed out" : nil)]
            return engine.evaluateSpendRules([rule], snapshot: OpenRouterSnapshot(keys: keys, balance: nil, fetchedAt: now),
                                             displayName: { $0 }, spent: { _, _ in nil }, now: now).count
        }
        XCTAssertEqual(poll(15, 10), 1)
        XCTAssertEqual(poll(15, 10, bFails: true), 0)
        XCTAssertEqual(poll(15, 10), 0, "the same spend is not told twice")
    }

    func testAKeyThatStaysBrokenSilencesNoAllKeysRule() {
        var engine = AlertEngine()
        let rule = SpendRule(scope: .allKeys, window: .utcDay, threshold: 20)
        func poll(_ a: Double, broken: Double) -> Int {
            let keys = [OpenRouterKeyUsage(id: "a", label: "A", usageDaily: a),
                        OpenRouterKeyUsage(id: "b", label: "B", usageDaily: broken, error: "rejected")]
            return engine.evaluateSpendRules([rule], snapshot: OpenRouterSnapshot(keys: keys, balance: nil, fetchedAt: now),
                                             displayName: { $0 }, spent: { _, _ in nil }, now: now).count
        }
        XCTAssertEqual(poll(25, broken: 0), 1, "over with the other keys alone")
        XCTAssertEqual(poll(5, broken: 3), 0, "under, whatever the broken key has")
        XCTAssertEqual(poll(25, broken: 3), 1, "armed again")
    }
}
