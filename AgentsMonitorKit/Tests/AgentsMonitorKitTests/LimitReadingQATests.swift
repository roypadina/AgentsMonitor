// Scenarios LR-01..LR-10 (docs/qa/test-plan.md, "LR: Limit reading"). Every value is invented; `agy` is a shell script
// written into the sandbox, the OpenAI answer comes from a URLProtocol stub (no request leaves the process).
import Foundation
import XCTest
@testable import AgentsMonitorKit

/// Answers every request itself. The `chatgpt-account-id` header picks the status, so no shared mutable state.
private final class UsageStub: URLProtocol {
    static let answer = #"{"rate_limit":{"primary_window":{"used_percent":21,"limit_window_seconds":18000},"secondary_window":{"used_percent":34,"limit_window_seconds":604800}}}"#
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let status = request.value(forHTTPHeaderField: "chatgpt-account-id") == "qa-fail" ? 500 : 200
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((status == 200 ? Self.answer : "{}").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class LimitReadingQATests: QACase {
    private let now = Date(timeIntervalSince1970: 1_798_300_000)   // 26 Dec 2026
    private var week: Int { Int(now.timeIntervalSince1970) + 3 * 86400 }
    private var month: Int { Int(now.timeIntervalSince1970) + 20 * 86400 }

    // MARK: Builders

    private func codex(_ json: String, at date: Date? = nil) throws -> UsageSnapshot {
        try UsageSnapshot.decodeCodex(Data(json.utf8), fetchedAt: date ?? now)
    }

    private func gemini(_ buckets: String, at date: Date? = nil) throws -> UsageSnapshot {
        try UsageSnapshot.decodeGemini(Data(#"{"groups":[{"name":"Gemini Models","buckets":[\#(buckets)]}]}"#.utf8), fetchedAt: date ?? now)
    }

    private func window(_ percent: Int, _ seconds: Int? = nil, reset: Int? = nil) -> String {
        var fields = ["\"used_percent\":\(percent)"]
        if let seconds { fields.append("\"limit_window_seconds\":\(seconds)") }
        if let reset { fields.append("\"reset_at\":\(reset)") }
        return "{\(fields.joined(separator: ","))}"
    }

    private func primary(_ w: String) -> String { #"{"rate_limit":{"primary_window":\#(w)}}"# }

    private func account(_ provider: Provider, _ name: String = "qa") -> Account {
        Account(name: name, kind: .local(configDirPath: "\(sandbox.path)/\(name)"), provider: provider)
    }

    private func rows(_ s: UsageSnapshot) -> String {
        s.limits.map { "\($0.label) [\($0.id)] \($0.percent)%" }.joined(separator: ", ")
    }

    // MARK: LR-01

    func test_LR01_windowIsNamedByItsOwnLength() throws {
        var log: [String] = []
        func decode(_ label: String, _ json: String) throws -> UsageSnapshot {
            let s = try codex(json)
            log.append("\(label): \(json)\n  -> \(rows(s))")
            return s
        }
        defer { evidence("then-rows.txt", log.joined(separator: "\n")) }

        let weekly = try decode("weekly only", primary(window(40, 604_800)))
        XCTAssertEqual(weekly.limits.map(\.label), ["Week"])

        let monthly = try decode("monthly only", primary(window(40, 2_592_000)))
        XCTAssertEqual(monthly.limits.map(\.label), ["Month"])
        XCTAssertEqual(monthly.limits.map(\.kind), ["monthly"])
        XCTAssertEqual(monthly.limits.map(\.windowLength), [30 * 86400])
        XCTAssertEqual(monthly.limits.map(\.shortTag), ["30d"])
        XCTAssertEqual(monthly.blockingPercent, 40)
        XCTAssertEqual(monthly.compactLimits.map(\.label), ["Month"])

        let two = try decode("two weeks", #"{"rate_limit":{"primary_window":\#(window(20, 604_800)),"secondary_window":\#(window(60, 604_800))}}"#)
        XCTAssertEqual(two.limits.map(\.label), ["Week"])
        XCTAssertEqual(two.limits.map(\.percent), [60])

        // Each length sits in the place that would name it differently.
        let short = try decode("86399 s second", #"{"rate_limit":{"secondary_window":\#(window(1, 86399))}}"#)
        XCTAssertEqual(short.limits.map(\.kind), ["session"])
        for (seconds, kind) in [(86400, "weekly_all"), (1_209_599, "weekly_all"), (1_209_600, "monthly")] {
            XCTAssertEqual(try decode("\(seconds) s first", primary(window(1, seconds))).limits.map(\.kind), [kind], "\(seconds)")
        }
        for seconds in [nil, 0] as [Int?] {
            let s = try decode("length \(seconds.map(String.init) ?? "none")",
                               #"{"rate_limit":{"primary_window":\#(window(11, seconds)),"secondary_window":\#(window(22, seconds))}}"#)
            XCTAssertEqual(s.limits.map(\.kind), ["session", "weekly_all"])
            XCTAssertEqual(s.limits.map(\.percent), [11, 22])
        }

        let extra = [30, 70].map { #"{"limit_name":"Image Studio","rate_limit":{"primary_window":\#(window($0, 604_800))}}"# }
        let doubled = try decode("additional limit listed twice", #"{"additional_rate_limits":[\#(extra.joined(separator: ","))]}"#)
        XCTAssertEqual(doubled.limits.map(\.label), ["Week · Image Studio"])
        XCTAssertEqual(doubled.limits.map(\.percent), [70])
        XCTAssertNil(doubled.blockingPercent)
    }

    // MARK: LR-02

    func test_LR02_menuBarShowsThePlansWindow() throws {
        func extra(_ name: String, _ percent: Int) -> String {
            #"{"limit_name":"\#(name)","rate_limit":{"primary_window":\#(window(percent, 604_800))}}"#
        }
        let cap = #""spend_control":{"individual_limit":{"used_percent":40}}"#
        let claude = UsageSnapshot(limits: [LimitInfo(kind: "weekly_all", group: nil, percent: 55, severity: .normal,
                                                      resetsAt: nil, modelDisplayName: nil, isActive: true)], spend: nil)
        let monthly = try codex(primary(window(100, 2_592_000)))
        let mixed = try codex(#"{"rate_limit":{"primary_window":\#(window(37, 604_800))},"additional_rate_limits":[\#(extra("A", 90)),\#(extra("B", 100))],\#(cap)}"#)
        let workspace = try codex("{\(cap)}")

        var log: [String] = []
        func read(_ label: String, _ provider: Provider, _ snapshot: UsageSnapshot, _ source: LimitSource) -> (number: Int?, marks: [Int], blocked: Bool) {
            let store = madeUpStore()
            let a = account(provider)
            store.accounts = [a]
            store.states[a.id] = .ok(snapshot)
            store.settings.look.numberSource = source
            store.settings.look.markSource = source
            store.settings.look.markScope = .all
            let model = store.menuBarModel
            let got = (model.number, model.marks.map(\.percent), store.isBlocked(a.id))
            log.append("\(label) [\(rows(snapshot))] asked \(source.rawValue): number=\(got.0.map(String.init) ?? "none") marks=\(got.1) blocked=\(got.2)")
            return got
        }
        defer { evidence("then-menubar.txt", log.joined(separator: "\n")) }

        for source in [LimitSource.session, .week, .all] {
            let m = read("monthly only", .codex, monthly, source)
            XCTAssertEqual(m.number, 100, source.rawValue)
            XCTAssertEqual(m.marks, [100], source.rawValue)
            XCTAssertTrue(m.blocked, source.rawValue)

            let x = read("week + features + workspace", .codex, mixed, source)
            XCTAssertEqual(x.number, source == .all ? 100 : 37, source.rawValue)
            XCTAssertEqual(x.marks, [source == .all ? 100 : 37], source.rawValue)
            XCTAssertFalse(x.blocked, source.rawValue)

            let w = read("workspace only", .codex, workspace, source)
            XCTAssertEqual(w.number, 40, source.rawValue)
            XCTAssertEqual(w.marks, [40], source.rawValue)
            XCTAssertFalse(w.blocked, source.rawValue)
        }
        let c = read("Claude, weekly row only", .claude, claude, .session)
        XCTAssertNil(c.number)
        XCTAssertEqual(c.marks, [])
    }

    // MARK: LR-03

    func test_LR03_newLimitsAlertByTheUsersThresholdsOnly() throws {
        func openAI(_ percent: Int, reset: Int) throws -> UsageSnapshot {
            try codex("""
            {"rate_limit":{"primary_window":\(window(percent, 2_592_000, reset: reset))},
             "additional_rate_limits":[{"limit_name":"X","rate_limit":{"primary_window":\(window(percent, 18000, reset: reset)),
               "secondary_window":\(window(percent, 2_592_000, reset: reset))}}],
             "spend_control":{"individual_limit":{"used_percent":\(percent),"reset_at":\(reset)}}}
            """)
        }
        func google(_ percent: Int, reset: Int) throws -> UsageSnapshot {
            let at = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(reset)))
            return try gemini(#"{"window":"monthly","remaining_fraction":\#(Double(100 - percent) / 100),"reset_time":"\#(at)"}"#)
        }
        let o = account(.codex, "openai"), g = account(.gemini, "google")
        var engine = AlertEngine(thresholds: AlertThresholds(warning: 85, critical: 97))
        var log: [String] = []
        defer { evidence("then-alerts.txt", log.joined(separator: "\n")) }
        func evaluate(_ step: String, _ percent: Int, reset: Int) throws -> [Alert] {
            let got = engine.evaluate(account: o, state: .ok(try openAI(percent, reset: reset)), now: now)
                + engine.evaluate(account: g, state: .ok(try google(percent, reset: reset)), now: now)
            log.append("\(step) (\(percent)%, reset \(reset)): " + (got.isEmpty ? "none" : got.map { "\($0.title) \($0.level)" }.joined(separator: "; ")))
            return got
        }
        let titles = ["openai — Month", "openai — Session · X", "openai — Month · X", "openai — Workspace Limit", "google — Month"]
        let first = month, later = month + 30 * 86400

        XCTAssertEqual(try evaluate("under the threshold", 80, reset: first), [])
        let warned = try evaluate("over warning", 86, reset: first)
        XCTAssertEqual(warned.map(\.title), titles)
        XCTAssertEqual(warned.map(\.level), Array(repeating: .warning, count: 5))
        XCTAssertEqual(try evaluate("same again", 86, reset: first), [])
        let again = try evaluate("the next window", 86, reset: later)
        XCTAssertEqual(again.map(\.title), titles)
        XCTAssertEqual(again.map(\.level), Array(repeating: .warning, count: 5))
        let critical = try evaluate("over critical", 98, reset: later)
        XCTAssertEqual(critical.map(\.title), titles)
        XCTAssertEqual(critical.map(\.level), Array(repeating: .critical, count: 5))

        let flows = Set(warned.map { Ntfy.flow(forAlertKey: $0.key) })
        log.append("flows: \(flows.sorted())")
        XCTAssertEqual(flows, ["monthly-limit", "session-model-limit", "monthly-model-limit", "workspace-limit"])

        let claude = LimitInfo(kind: "weekly_all", group: nil, percent: 80, severity: .warning,
                               resetsAt: nil, modelDisplayName: nil, isActive: true)
        let graded = engine.evaluate(account: account(.claude, "claude"), state: .ok(UsageSnapshot(limits: [claude], spend: nil)), now: now)
        log.append("Claude 80% graded warning: \(graded.map(\.title))")
        XCTAssertEqual(graded.map(\.level), [.warning])
    }

    // MARK: LR-04

    /// A stand-in `agy` in the sandbox that records its environment's names, its folder and its process id.
    private func fakeAgy(_ name: String, _ body: String) throws -> (path: String, record: URL) {
        let record = sandbox.appendingPathComponent("\(name)-record")
        try FileManager.default.createDirectory(at: record, withIntermediateDirectories: true)
        let url = sandbox.appendingPathComponent(name)
        try """
        #!/bin/sh
        /usr/bin/env | sed -nE 's/^([A-Za-z_][A-Za-z0-9_]*)=.*/\\1/p' > '\(record.path)/env'
        /bin/pwd > '\(record.path)/pwd'
        echo $$ > '\(record.path)/pid'
        \(body)
        """.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return (url.path, record)
    }

    func test_LR04_toolGetsFixedEnvironmentAndOnlyAFinishedRunCounts() async throws {
        setenv("GEMINI_API_KEY", "qa-fake-key", 1)
        setenv("QA_SENTINEL_LR04", "qa-fake", 1)
        defer { unsetenv("GEMINI_API_KEY"); unsetenv("QA_SENTINEL_LR04") }
        let good = #"echo '{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.5}]}]}'"#
        var log: [String] = []
        defer { evidence("then-runs.txt", log.joined(separator: "\n")) }

        func run(_ name: String, _ body: String, timeout: TimeInterval = 10) async throws -> Result<UsageSnapshot, GeminiError> {
            let fake = try fakeAgy(name, body)
            evidence("given-\(name).sh", body)
            let result = await GeminiUsageClient.ask(tool: fake.path, timeout: timeout)
            func recorded(_ file: String) -> String {
                ((try? String(contentsOf: fake.record.appendingPathComponent(file), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let names = Set(recorded("env").split(separator: "\n").map(String.init))
            let folder = recorded("pwd"), pid = pid_t(recorded("pid")) ?? 0
            log.append("\(name): \(result.map { rows($0) }) env=\(names.sorted()) folder=\(folder)")
            guard !names.isEmpty, !folder.isEmpty, pid > 0 else {
                XCTFail("HARNESS: \(name) recorded nothing")
                return result
            }
            let fixed: Set = ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG", "AGY_CLI_DISABLE_AUTO_UPDATE"]
            XCTAssertEqual(names.intersection(fixed), fixed, name)
            XCTAssertEqual(names.subtracting(fixed).subtracting(["PWD", "OLDPWD", "SHLVL", "_", "__CF_USER_TEXT_ENCODING"]), [], name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder), "\(name): the folder stayed")
            XCTAssertFalse(FileManager.default.fileExists(atPath: (folder as NSString).deletingLastPathComponent), "\(name): the run folder stayed")
            XCTAssertEqual(kill(pid, 0), -1, "\(name): the process is still there")
            return result
        }
        func failure(_ r: Result<UsageSnapshot, GeminiError>) -> GeminiError? {
            if case .failure(let e) = r { return e }
            return nil
        }

        let ok = try await run("answers", "\(good)\necho 'sign in to sync' >&2")
        XCTAssertEqual(try? ok.get().limits.map(\.percent), [50])
        for (name, words) in [("notlogged", "You are not logged in."), ("signin", "SIGN IN required")] {
            let out = try await run(name, "echo '\(words)' >&2\nexit 1")
            XCTAssertEqual(failure(out), .signedOut, words)
        }
        let hung = try await run("hangs", "\(good)\nwhile :; do sleep 0.1; done", timeout: 0.5)
        XCTAssertEqual(failure(hung), .timedOut)
    }

    // MARK: LR-05 / LR-09 (H-13)

    /// A store whose state, history and OpenAI answers are all the test's own. No Claude account may be added to it.
    private func store(openAI: String?) throws -> (store: AppStore, openAI: Account?, gemini: Account) {
        // A path as the suite name keeps the plist in the sandbox: a plain name leaves an empty file in ~/Library/Preferences.
        let suite = "qa.\(UUID().uuidString)"
        let plist = sandbox.appendingPathComponent(suite).path
        let defaults = UserDefaults(suiteName: plist)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: plist) }
        let store = madeUpStore()
        store.defaults = defaults
        store.usageHistory = UsageHistory(url: sandbox.appendingPathComponent("\(suite).jsonl"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UsageStub.self]
        store.codexClient = CodexUsageClient(session: URLSession(configuration: config))
        store.anthropicSpendFetchedAt = Date()   // not due: a test must not read a real key or ask Anthropic
        var openAIAccount: Account?
        if let openAI {
            let dir = sandbox.appendingPathComponent("\(suite)-codex")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try #"{"tokens":{"access_token":"qa-fake-access","account_id":"\#(openAI)"}}"#
                .write(to: dir.appendingPathComponent("auth.json"), atomically: true, encoding: .utf8)
            openAIAccount = Account(name: openAI, kind: .local(configDirPath: dir.path), provider: .codex)
        }
        let gemini = AppStore.geminiAccount(home: sandbox.path)
        store.accounts = [openAIAccount, gemini].compactMap { $0 }
        return (store, openAIAccount, gemini)
    }

    private func google(_ percent: Int, after: TimeInterval = 0) throws -> GeminiUsageClient {
        let snapshot = try gemini(#"{"window":"5h","remaining_fraction":\#(Double(100 - percent) / 100)}"#, at: Date())
        return GeminiUsageClient { try? await Task.sleep(nanoseconds: UInt64(after * 1e9)); return .success(snapshot) }
    }

    private func failing(_ error: GeminiError, after: TimeInterval = 0) -> GeminiUsageClient {
        GeminiUsageClient { try? await Task.sleep(nanoseconds: UInt64(after * 1e9)); return .failure(error) }
    }

    /// The Gemini run ends beside the poll: wait (at most 10 s) for what it changes.
    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<500 {
            if done() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("nothing changed in 10 s: \(what)")
    }

    private func show(_ state: AccountState?) -> String {
        switch state {
        case .ok(let s): return "ok \(s.limits.map(\.percent))"
        case .stale(let s, let e): return "stale \(s.limits.map(\.percent)) \(e)"
        case .notLoggedIn: return "notLoggedIn"
        case .failed(let m): return "failed \(m)"
        case nil: return "none"
        default: return "other"
        }
    }

    func test_LR05_geminiStateIsItsOwnWhileSlowFailedOrSignedOut() async throws {
        let (store, openAI, gemini) = try store(openAI: "qa-ok")
        let o = try XCTUnwrap(openAI)
        var log: [String] = []
        defer { evidence("then-states.txt", log.joined(separator: "\n")) }
        func note(_ step: String) { log.append("\(step): openai=\(show(store.states[o.id])) gemini=\(show(store.states[gemini.id]))") }
        func percents(_ id: UUID) -> [Int]? {
            if case .ok(let s) = store.states[id] { return s.limits.map(\.percent) }
            return nil
        }

        store.geminiClient = try google(25)
        await store.refresh(force: true)
        try await wait("the first Gemini answer") { store.states[gemini.id] != nil }
        note("poll 1, good")
        XCTAssertEqual(percents(o.id), [21, 34])
        XCTAssertEqual(percents(gemini.id), [25])

        store.geminiClient = failing(.timedOut, after: 1.5)
        let start = Date()
        await store.refresh(force: true)
        note("poll 2 ended, slow run still going")
        XCTAssertLessThan(Date().timeIntervalSince(start), 1, "the poll waited for Google's tool")
        XCTAssertEqual(percents(gemini.id), [25])
        XCTAssertEqual(percents(o.id), [21, 34])
        try await wait("the slow run") { percents(gemini.id) == nil }
        note("slow run ended, timed out")
        if case .stale(let snapshot, let message) = store.states[gemini.id] {
            XCTAssertEqual(snapshot.limits.map(\.percent), [25])
            XCTAssertEqual(message, GeminiError.timedOut.message)
        } else {
            XCTFail("not stale: \(show(store.states[gemini.id]))")
        }
        XCTAssertEqual(percents(o.id), [21, 34])

        store.geminiClient = failing(.signedOut)
        await store.refresh(force: true)
        try await wait("the signed-out answer") {
            if case .stale = store.states[gemini.id] { return false }
            return true
        }
        note("poll 3, signed out")
        XCTAssertEqual(store.states[gemini.id], .notLoggedIn)
        XCTAssertEqual(store.menuBarModel.marks.map(\.id), [o.id])
        XCTAssertEqual(percents(o.id), [21, 34])

        store.geminiClient = try google(30)
        await store.refresh(force: true)
        try await wait("the last answer") { percents(gemini.id) != nil }
        note("poll 4, good")
        XCTAssertEqual(percents(gemini.id), [30])
        XCTAssertEqual(percents(o.id), [21, 34])
    }

    // MARK: LR-06

    func test_LR06_sessionAndWeekAccountSurvivesTheUpdate() throws {
        let claudeID = "11111111-1111-1111-1111-111111111111", codexID = "22222222-2222-2222-2222-222222222222"
        // As 1.24.1 wrote them.
        let list = Data("""
        [{"id":"\(claudeID)","name":"me@example.com","kind":{"local":{"configDirPath":"/qa/home/.claude"}},"desktopAlerts":true,"ntfyEnabled":false,"placement":"menuBar","showInMenuBar":true,"provider":"claude"},
         {"id":"\(codexID)","name":"codex@example.com","kind":{"local":{"configDirPath":"/qa/home/.codex"}},"desktopAlerts":true,"ntfyEnabled":false,"placement":"popover","showInMenuBar":false,"provider":"codex"}]
        """.utf8)
        let t = Int(now.timeIntervalSince1970) - 600
        let session = Int(now.timeIntervalSince1970) + 3 * 3600
        let line = #"{"t":\#(t),"id":"\#(codexID)","p":{"Session":86,"Week":87,"Code Review":10},"r":{"Session":\#(session),"Week":\#(week),"Code Review":\#(week)}}"#
        // `Date` as the default JSONEncoder writes it: seconds since 2001.
        let memory = Data(#"{"\#(codexID)|session|":{"level":1,"window":\#(session - 978_307_200)},"\#(codexID)|weekly_all|":{"level":1,"window":\#(week - 978_307_200)}}"#.utf8)
        evidence("given-accounts.json", String(decoding: list, as: UTF8.self))
        evidence("given-history.jsonl", line)
        evidence("given-alert-memory.json", String(decoding: memory, as: UTF8.self))

        let accounts = try XCTUnwrap(AppStore.decodeAccounts(list))
        XCTAssertEqual(accounts.map(\.id.uuidString), [claudeID, codexID])
        XCTAssertEqual(accounts.map(\.provider), [.claude, .codex])
        XCTAssertNil(AppStore.unreadableBackup(saved: list))

        let history = sandbox.appendingPathComponent("history.jsonl")
        try (line + "\n").write(to: history, atomically: true, encoding: .utf8)
        let sample = try XCTUnwrap(UsageHistory(url: history).load(since: .distantPast).first)
        let seeded = try XCTUnwrap(AppStore.lastKnownSnapshot(cache: nil, latest: sample, now: now))

        let today = try codex("""
        {"rate_limit":{"primary_window":\(window(86, 18000, reset: session)),"secondary_window":\(window(87, 604_800, reset: week))},
         "code_review_rate_limit":\(window(10, reset: week))}
        """)
        var engine = AlertEngine(thresholds: AlertThresholds(warning: 80, critical: 95))
        engine.restoreMemory(from: memory)
        let alerts = engine.evaluate(account: accounts[1], state: .ok(today), now: now)
        evidence("then-rows.txt", "from history: \(rows(seeded))\ntoday: \(rows(today))\nalerts: \(alerts.map(\.title))")
        XCTAssertEqual(seeded.limits.map(\.label), ["Session", "Week", "Code Review"])
        XCTAssertEqual(today.limits.map(\.label), ["Session", "Week", "Code Review"])
        XCTAssertEqual(seeded.limits.map(\.id), today.limits.map(\.id))
        XCTAssertEqual(alerts, [])
    }

    // MARK: LR-07

    func test_LR07_noSecondAlertForAWeeklyOrMonthlyOnlyPlan() throws {
        let a = account(.codex)
        var log: [String] = []
        defer { evidence("then-alerts.txt", log.joined(separator: "\n")) }
        // 1.24.1 named the primary window "session" whatever its length.
        func after(_ label: String, stored reset: Int, today percent: Int, _ seconds: Int, _ todayReset: Int) throws -> [AlertLevel] {
            var engine = AlertEngine(thresholds: AlertThresholds(warning: 80, critical: 95))
            let memory = #"{"\#(a.id.uuidString)|session|":{"level":1,"window":\#(reset - 978_307_200)}}"#
            engine.restoreMemory(from: Data(memory.utf8))
            let answer = primary(window(percent, seconds, reset: todayReset))
            let alerts = engine.evaluate(account: a, state: .ok(try codex(answer)), now: now)
            log.append("\(label)\n  memory \(memory)\n  today \(answer)\n  alerts \(alerts.map { "\($0.title) \($0.level)" })")
            return alerts.map(\.level)
        }

        let weekly = try after("weekly only, same week", stored: week, today: 85, 604_800, week)
        let monthly = try after("monthly only, same month", stored: month, today: 85, 2_592_000, month)
        XCTAssertEqual(weekly, [])
        XCTAssertEqual(monthly, [])
        XCTAssertEqual(try after("the week reset", stored: week, today: 85, 604_800, week + 7 * 86400), [.warning])
        XCTAssertEqual(try after("over critical", stored: week, today: 98, 604_800, week), [.critical])
        let session = Int(now.timeIntervalSince1970) + 3 * 3600
        XCTAssertEqual(try after("memory of a real 5-hour session", stored: session, today: 85, 604_800, week), [.warning])
    }

    // MARK: LR-08

    func test_LR08_weeklyWindowSavedAsSessionReadsAsTheWeek() throws {
        let weekly = UUID(), five = UUID()
        let t = Int(now.timeIntervalSince1970) - 600
        let lines = """
        {"t":\(t),"id":"\(weekly.uuidString)","p":{"Session":37},"r":{"Session":\(t + 3 * 86400)}}
        {"t":\(t),"id":"\(five.uuidString)","p":{"Session":44},"r":{"Session":\(t + 4 * 3600)}}

        """
        evidence("given-history.jsonl", lines)
        let url = sandbox.appendingPathComponent("history.jsonl")
        try lines.write(to: url, atomically: true, encoding: .utf8)
        let store = madeUpStore()
        store.history = Dictionary(grouping: UsageHistory(url: url).load(since: .distantPast), by: \.id)
        func read(_ id: UUID) throws -> (rows: [LimitInfo], week: [Int], session: [Int]) {
            let sample = try XCTUnwrap(store.history[id]?.last)
            let snapshot = try XCTUnwrap(AppStore.lastKnownSnapshot(cache: nil, latest: sample, now: now))
            return (snapshot.limits, store.points(for: id, label: "Week").map(\.percent), store.points(for: id, label: "Session").map(\.percent))
        }
        let w = try read(weekly), s = try read(five)
        evidence("then-rows.txt", [w, s].map { "rows \($0.rows.map { "\($0.label) \($0.windowLength)s" }) week-graph \($0.week) session-graph \($0.session)" }.joined(separator: "\n"))

        XCTAssertEqual(w.rows.map(\.label), ["Week"])
        XCTAssertEqual(w.rows.map(\.windowLength), [7 * 86400])
        XCTAssertEqual(w.week, [37])
        XCTAssertEqual(s.rows.map(\.label), ["Session"])
        XCTAssertEqual(s.session, [44])

        // A month saved as "Session": also its last sample, taken under a day before the reset.
        let reset = t + 20 * 86400
        try """
        {"t":\(t),"id":"\(weekly.uuidString)","p":{"Session":10},"r":{"Session":\(reset)}}
        {"t":\(reset - 3600),"id":"\(weekly.uuidString)","p":{"Session":90},"r":{"Session":\(reset)}}

        """.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(UsageHistory(url: url).load(since: .distantPast).map(\.p), [["Month": 10], ["Month": 90]])
    }

    /// Gemini removed while its check runs: the result is dropped, so it is no usage check either.
    func test_aCheckOfARemovedGeminiAccountDoesNotCount() async throws {
        let (store, _, gemini) = try store(openAI: nil)
        store.geminiClient = try google(10, after: 0.3)
        await store.refresh(force: true)
        store.replaceAccounts(with: [])
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertNil(store.states[gemini.id])
        XCTAssertEqual(store.usageChecks, 0)
    }

    // MARK: LR-09

    func test_LR09_onePollCountsAsOneUsageCheck() async throws {
        func poll(_ store: AppStore, _ accounts: [Account], gemini: Account, percent: Int) async throws {
            store.geminiClient = try google(percent)
            await store.refresh(force: true)
            try await wait("every state") {
                guard accounts.allSatisfy({ store.states[$0.id] != nil }), case .ok(let s) = store.states[gemini.id] else { return false }
                return s.limits.map(\.percent) == [percent]
            }
        }
        var log: [String] = []
        defer { evidence("then-counts.txt", log.joined(separator: "\n")) }
        func count(_ label: String, openAI: String?) async throws -> (first: Int, store: AppStore, gemini: Account) {
            let made = try store(openAI: openAI)
            XCTAssertEqual(made.store.usageChecks, 0, "HARNESS: the count does not start at 0")
            try await poll(made.store, made.store.accounts, gemini: made.gemini, percent: 10)
            log.append("\(label): after one poll \(made.store.usageChecks); openai=\(show(made.openAI.flatMap { made.store.states[$0.id] })) gemini=\(show(made.store.states[made.gemini.id]))")
            return (made.store.usageChecks, made.store, made.gemini)
        }

        let both = try await count("OpenAI and Gemini", openAI: "qa-ok")
        try await poll(both.store, both.store.accounts, gemini: both.gemini, percent: 11)
        let second = both.store.usageChecks
        log.append("OpenAI and Gemini: after two polls \(second)")
        let alone = try await count("Gemini only", openAI: nil)
        let broken = try await count("OpenAI answering 500 and Gemini", openAI: "qa-fail")

        XCTAssertEqual(both.first, 1)
        XCTAssertEqual(second, 2)
        XCTAssertEqual(alone.first, 1)
        XCTAssertEqual(broken.first, 1)
    }

    // MARK: LR-10

    func test_LR10_unknownWindowNameKeepsTheModelGroup() throws {
        func group(_ name: String, _ left: Double) -> String {
            #"{"name":"\#(name)","buckets":[{"window":"FORTNIGHT","name":"Sprint limit","remaining_fraction":\#(left)}]}"#
        }
        let answer = #"{"groups":[\#(group("Gemini Models", 0.5)),\#(group("Claude and GPT models", 0.2))]}"#
        evidence("given-answer.json", answer)
        let snapshot = try UsageSnapshot.decodeGemini(Data(answer.utf8), fetchedAt: now)
        let sample = UsageSample(account: UUID(), snapshot: snapshot, at: now)
        evidence("then-rows.txt", "rows: \(rows(snapshot))\nhistory: \(sample.p)")

        XCTAssertEqual(snapshot.limits.map(\.percent), [50, 80])
        XCTAssertEqual(Set(snapshot.limits.map(\.label)).count, 2)
        XCTAssertTrue(snapshot.limits.last?.label.contains("Claude and GPT") == true)
        XCTAssertEqual(sample.p.values.sorted(), [50, 80])
        // After a relaunch the rows come from the history: same labels, so the graphs still find their lines.
        let restored = try XCTUnwrap(AppStore.lastKnownSnapshot(cache: nil, latest: sample, now: now))
        XCTAssertEqual(Set(restored.limits.map(\.label)), Set(snapshot.limits.map(\.label)))
    }
}
