import XCTest
import Foundation
@testable import AgentsMonitorKit

private func loadFixtureData(_ name: String) throws -> Data {
    let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

/// Well before both fixtures' `resets_at` timestamps (2026-08-10/12), so nothing gets nulled.
private let fixtureFetchedAt = ISO8601DateFormatter().date(from: "2026-08-01T00:00:00Z")!

// MARK: - 1. Parsing

final class ParsingTests: XCTestCase {
    func testFixtureWithSpend() throws {
        let data = try loadFixtureData("usage_with_spend")
        let snapshot = try UsageSnapshot.decode(data, fetchedAt: fixtureFetchedAt)

        XCTAssertEqual(snapshot.limits.count, 3)
        XCTAssertEqual(snapshot.limits[0].kind, "session")
        XCTAssertEqual(snapshot.limits[0].percent, 18)
        XCTAssertEqual(snapshot.limits[0].severity, .normal)
        XCTAssertEqual(snapshot.limits[1].kind, "weekly_all")
        XCTAssertEqual(snapshot.limits[1].percent, 81)
        XCTAssertEqual(snapshot.limits[1].severity, .warning)
        XCTAssertEqual(snapshot.limits[2].kind, "weekly_scoped")
        XCTAssertEqual(snapshot.limits[2].percent, 95)
        XCTAssertEqual(snapshot.limits[2].severity, .critical)
        XCTAssertEqual(snapshot.limits[2].modelDisplayName, "Fable")
        XCTAssertNotNil(snapshot.limits[2].resetsAt)

        XCTAssertEqual(snapshot.worstPercent, 95)
        XCTAssertEqual(snapshot.worstSeverity, .critical)

        XCTAssertEqual(snapshot.spend?.usedFormatted, "$728.60")
        XCTAssertEqual(snapshot.spend?.limitFormatted, "$800.00")
    }

    func testFixtureTeamNoSpend() throws {
        let data = try loadFixtureData("usage_team_no_spend")
        let snapshot = try UsageSnapshot.decode(data, fetchedAt: fixtureFetchedAt)

        XCTAssertEqual(snapshot.limits.count, 3)
        XCTAssertEqual(snapshot.worstPercent, 13)

        XCTAssertNil(snapshot.spend?.limitMinor)
        XCTAssertEqual(snapshot.spend?.isAlertable, false)
    }
}

// MARK: - 2. Tolerant decoding

final class TolerantDecodingTests: XCTestCase {
    func testFallbackWindowsWhenLimitsArrayRemoved() throws {
        let data = try loadFixtureData("usage_with_spend")
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        dict.removeValue(forKey: "limits")
        let strippedData = try JSONSerialization.data(withJSONObject: dict)

        let snapshot = try UsageSnapshot.decode(strippedData, fetchedAt: fixtureFetchedAt)

        XCTAssertFalse(snapshot.limits.isEmpty)
        XCTAssertTrue(snapshot.limits.contains { $0.kind == "five_hour" })
    }

    func testUtilizationClampsTo100() throws {
        let json: [String: Any] = ["five_hour": ["utilization": 150, "resets_at": NSNull()]]
        let data = try JSONSerialization.data(withJSONObject: json)

        let snapshot = try UsageSnapshot.decode(data)

        XCTAssertEqual(snapshot.limits.first?.percent, 100)
    }

    func testWindowWithPastResetsAtIsNulled() throws {
        let json: [String: Any] = ["five_hour": ["utilization": 10, "resets_at": "2000-01-01T00:00:00.000000+00:00"]]
        let data = try JSONSerialization.data(withJSONObject: json)

        let snapshot = try UsageSnapshot.decode(data)   // fetchedAt defaults to now, well after 2000

        XCTAssertNil(snapshot.limits.first?.resetsAt)
    }
}

// MARK: - 3. Derivation

final class DerivationTests: XCTestCase {
    func testDefaultClaudeDirUsesUnsuffixedService() {
        XCTAssertEqual(
            KeychainService.serviceName(forConfigDir: "/Users/example/.claude", home: "/Users/example"),
            "Claude Code-credentials")
    }

    func testVerifiedHashedDir() {
        // sha256("/Users/example/.claude-work2")[0..8] == "774cf416".
        XCTAssertEqual(
            KeychainService.serviceName(forConfigDir: "/Users/example/.claude-work2", home: "/Users/example"),
            "Claude Code-credentials-774cf416")
    }

    func testTrailingSlashNormalizationOnHashedDir() {
        XCTAssertEqual(
            KeychainService.serviceName(forConfigDir: "/Users/example/.claude-work2/", home: "/Users/example"),
            "Claude Code-credentials-774cf416")
    }

    func testTrailingSlashNormalizationOnDefaultDir() {
        XCTAssertEqual(
            KeychainService.serviceName(forConfigDir: "/Users/example/.claude/", home: "/Users/example"),
            "Claude Code-credentials")
    }

    func testDefaultDirChecksHashedAndUnsuffixedItems() {
        // Verified live 2026-09-26: CLAUDE_CONFIG_DIR=~/.claude writes "...-402b469b" and
        // leaves the unsuffixed item to expire.
        XCTAssertEqual(
            KeychainService.serviceNames(forConfigDir: "/Users/example/.claude", home: "/Users/example"),
            ["Claude Code-credentials-402b469b", "Claude Code-credentials"])
        XCTAssertEqual(
            KeychainService.serviceNames(forConfigDir: "/Users/example/.claude-work2", home: "/Users/example"),
            ["Claude Code-credentials-774cf416"])
    }

    func testFreshestPayloadWins() {
        func payload(_ expiresAt: Int64) -> Data {
            Data(#"{"claudeAiOauth":{"accessToken":"t\#(expiresAt)","expiresAt":\#(expiresAt)}}"#.utf8)
        }
        let stale = payload(1_758_000_000_000), live = payload(1_759_000_000_000)
        XCTAssertEqual(CredentialStore.freshest([stale, live]), live)
        XCTAssertEqual(CredentialStore.freshest([live, stale]), live)
        XCTAssertNil(CredentialStore.freshest([]))
    }
}

// MARK: - 4. AlertEngine

final class AlertEngineTests: XCTestCase {
    private func account() -> Account {
        Account(name: "Test Account", kind: .local(configDirPath: "/tmp/does-not-matter"))
    }

    private func snapshot(percent: Int, severity: Severity, resetsAt: Date?) -> AccountState {
        let limit = LimitInfo(kind: "session", group: "session", percent: percent, severity: severity,
                               resetsAt: resetsAt, modelDisplayName: nil, isActive: true)
        return .ok(UsageSnapshot(limits: [limit], spend: nil))
    }

    func testLimitTransitionSequence() {
        var engine = AlertEngine()   // default thresholds: warning 80, critical 95
        let acct = account()
        let windowA = Date(timeIntervalSince1970: 1_000_000)
        let windowB = Date(timeIntervalSince1970: 2_000_000)

        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 10, severity: .normal, resetsAt: windowA)).count, 0, "normal -> no alert")
        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 85, severity: .normal, resetsAt: windowA)).count, 1, "rise to warning")
        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 85, severity: .normal, resetsAt: windowA)).count, 0, "repeat")
        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 97, severity: .normal, resetsAt: windowA)).count, 1, "rise to critical")
        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 10, severity: .normal, resetsAt: windowA)).count, 0, "drop re-arms, no fire on the drop itself")
        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 85, severity: .normal, resetsAt: windowA)).count, 1, "rise again after re-arm")
        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 85, severity: .normal, resetsAt: windowB)).count, 1, "window roll at same level")
    }

    /// Regression: Codex's local 75% "warning" grade used to override a higher user threshold.
    func testCodexAlertsFollowUserThresholdsOnly() {
        var engine = AlertEngine(thresholds: AlertThresholds(warning: 90, critical: 98))
        let codex = Account(name: "codex", kind: .local(configDirPath: "/tmp/.codex"), provider: .codex)
        let window = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(engine.evaluate(account: codex, state: snapshot(percent: 80, severity: .warning, resetsAt: window)).count, 0, "below the user's 90%")
        XCTAssertEqual(engine.evaluate(account: codex, state: snapshot(percent: 91, severity: .warning, resetsAt: window)).count, 1, "at the user's threshold")

        var claudeEngine = AlertEngine(thresholds: AlertThresholds(warning: 90, critical: 98))
        XCTAssertEqual(claudeEngine.evaluate(account: account(), state: snapshot(percent: 80, severity: .warning, resetsAt: window)).count, 1, "Claude: server grade still alerts")
    }

    func testUsageSessionHasNoCache() {
        XCTAssertNil(UsageClient.noCacheSession.configuration.urlCache)
        XCTAssertEqual(UsageClient.noCacheSession.configuration.requestCachePolicy, .reloadIgnoringLocalCacheData)
    }

    /// Regression: the server recomputes `resets_at` per request (±1s jitter). Exact Date
    /// equality treated every poll as a window roll — 351 phone pushes in 12h.
    func testWindowJitterDoesNotReAlert() {
        var engine = AlertEngine()
        let acct = account()
        let base = Date(timeIntervalSince1970: 1_000_000)

        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 85, severity: .warning, resetsAt: base)).count, 1, "first crossing fires")
        for jitter in [0.4, -0.9, 1.1, -1.8, 60.0] {
            XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 85, severity: .warning, resetsAt: base.addingTimeInterval(jitter))).count, 0,
                           "jitter \(jitter)s must not re-alert")
        }
        // Drift can't accumulate: first-seen window date is kept while the window is unchanged.
        var walked = base
        for _ in 0..<200 {
            walked = walked.addingTimeInterval(1.0)   // +200s total, far past tolerance
            _ = engine.evaluate(account: acct, state: snapshot(percent: 85, severity: .warning, resetsAt: base.addingTimeInterval(60)))
        }
        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 85, severity: .warning, resetsAt: base.addingTimeInterval(60))).count, 0)

        // A REAL roll (7 days later) at the same level fires exactly once.
        let rolled = base.addingTimeInterval(7 * 24 * 3600)
        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 85, severity: .warning, resetsAt: rolled)).count, 1, "true window roll fires")
        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 85, severity: .warning, resetsAt: rolled.addingTimeInterval(0.5))).count, 0)
    }

    func testMemoryPersistsAcrossRelaunch() {
        var engine = AlertEngine()
        let acct = account()
        let window = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(engine.evaluate(account: acct, state: snapshot(percent: 97, severity: .critical, resetsAt: window)).count, 1)

        // "Relaunch": new engine restored from the snapshot must stay silent on the same state.
        var reborn = AlertEngine()
        reborn.restoreMemory(from: engine.memorySnapshot!)
        XCTAssertEqual(reborn.evaluate(account: acct, state: snapshot(percent: 97, severity: .critical, resetsAt: window.addingTimeInterval(1))).count, 0,
                       "restored memory suppresses the relaunch burst")
        // But a fresh engine with NO memory would have fired — proving the restore did the work.
        var fresh = AlertEngine()
        XCTAssertEqual(fresh.evaluate(account: acct, state: snapshot(percent: 97, severity: .critical, resetsAt: window)).count, 1)
    }

    func testAuthStatesNeverAlert() {
        var engine = AlertEngine()
        let acct = account()

        // Auth failures are shown in the popover only — they were false alarms as notifications.
        for _ in 0..<5 {
            XCTAssertEqual(engine.evaluate(account: acct, state: .needsReauth).count, 0)
            XCTAssertEqual(engine.evaluate(account: acct, state: .needsCredentialsRepaste).count, 0)
        }
    }

    private func spendState(usedMinor: Int, limitMinor: Int? = 80_000, enabled: Bool = true) -> AccountState {
        let spend = SpendInfo(usedMinor: usedMinor, limitMinor: limitMinor, exponent: 2, currency: "USD",
                              percent: limitMinor.map { min(100, usedMinor * 100 / max($0, 1)) } ?? 0,
                              severity: .normal, enabled: enabled)
        return .ok(UsageSnapshot(limits: [], spend: spend))
    }

    private func burstAlerts(_ alerts: [Alert]) -> [Alert] { alerts.filter { $0.key == "spendBurst" } }

    func testExtraUsageBurstFiresOnceThenReArmsWhenSpendingPauses() {
        var engine = AlertEngine()
        let acct = account()
        let t0 = Date(timeIntervalSince1970: 1_000_000)

        // First sighting is only a baseline — adding an account must never alert on past spend.
        XCTAssertEqual(burstAlerts(engine.evaluate(account: acct, state: spendState(usedMinor: 5_000), now: t0)).count, 0)

        // Spend starts moving -> exactly one alert, carrying the delta.
        let fired = burstAlerts(engine.evaluate(account: acct, state: spendState(usedMinor: 5_250), now: t0.addingTimeInterval(180)))
        XCTAssertEqual(fired.count, 1)
        XCTAssertTrue(fired[0].body.contains("$2.50"), "delta formatted as money, got: \(fired[0].body)")
        XCTAssertTrue(fired[0].body.contains("$52.50"), "running monthly total, got: \(fired[0].body)")
        // The Meter's numbers: the monthly total against the cap, no tick. No cap → no gauge.
        XCTAssertEqual(fired[0].gauge, AlertGauge(percent: 6, threshold: nil, resetsAt: nil, value: "$52.50", limit: "$800.00", note: "$2.50 just used"))

        // Still burning through the same burst -> silent.
        XCTAssertEqual(burstAlerts(engine.evaluate(account: acct, state: spendState(usedMinor: 6_000), now: t0.addingTimeInterval(360))).count, 0)
        XCTAssertEqual(burstAlerts(engine.evaluate(account: acct, state: spendState(usedMinor: 9_000), now: t0.addingTimeInterval(900))).count, 0)

        // Flat spend -> no alerts, and no re-arm from flatness alone.
        XCTAssertEqual(burstAlerts(engine.evaluate(account: acct, state: spendState(usedMinor: 9_000), now: t0.addingTimeInterval(3_000))).count, 0)

        // After the idle window, the next increase is a new burst.
        XCTAssertEqual(burstAlerts(engine.evaluate(account: acct, state: spendState(usedMinor: 9_100), now: t0.addingTimeInterval(900 + AlertEngine.spendBurstIdle + 1))).count, 1)
    }

    @MainActor
    func testSnoozedSpendBurstRequiresTheOriginalActiveBurstAndUsesCurrentSpend() throws {
        let store = madeUpStore()
        let account = account()
        store.accounts = [account]
        let started = Date(timeIntervalSince1970: 1_000_000)
        let snoozed = started.addingTimeInterval(5)

        func poll(_ amount: Int, at date: Date, enabled: Bool = true) -> [Alert] {
            let state = spendState(usedMinor: amount, enabled: enabled)
            store.states[account.id] = state
            return burstAlerts(store.alertEngine.evaluate(account: account, state: state, now: date))
        }

        _ = poll(5_000, at: started.addingTimeInterval(-60))
        let alert = try XCTUnwrap(poll(5_250, at: started).first)
        let wake = snoozed.addingTimeInterval(900)
        XCTAssertTrue(poll(6_000, at: wake).isEmpty)
        let reminder = try XCTUnwrap(store.currentAlert(for: alert, since: snoozed, now: wake))
        XCTAssertEqual(reminder.gauge?.value, "$60.00")
        XCTAssertEqual(reminder.body, "$60.00 of $800.00 this month")

        let nextBurst = wake.addingTimeInterval(AlertEngine.spendBurstIdle + 1)
        let newAlert = try XCTUnwrap(poll(7_000, at: nextBurst).first)
        XCTAssertNil(store.currentAlert(for: alert, since: snoozed, now: nextBurst))
        _ = poll(7_000, at: nextBurst, enabled: false)
        XCTAssertNil(store.currentAlert(for: newAlert, since: nextBurst, now: nextBurst))
    }

    func testExtraUsageBurstIgnoresMonthlyResetAndRespectsToggle() {
        var engine = AlertEngine()
        let acct = account()
        let t0 = Date(timeIntervalSince1970: 2_000_000)

        _ = engine.evaluate(account: acct, state: spendState(usedMinor: 70_000), now: t0)
        // Monthly reset: spend drops. Re-baseline silently, and don't alert on the drop.
        XCTAssertEqual(burstAlerts(engine.evaluate(account: acct, state: spendState(usedMinor: 0), now: t0.addingTimeInterval(60))).count, 0)
        // Next real increase alerts against the NEW baseline, not the pre-reset one.
        let fired = burstAlerts(engine.evaluate(account: acct, state: spendState(usedMinor: 100), now: t0.addingTimeInterval(120)))
        XCTAssertEqual(fired.count, 1)
        XCTAssertTrue(fired[0].body.contains("$1.00"), "delta from post-reset baseline, got: \(fired[0].body)")

        // Toggle off -> no burst alerts at all.
        var off = AlertEngine()
        off.extraUsageAlerts = false
        _ = off.evaluate(account: acct, state: spendState(usedMinor: 100), now: t0)
        XCTAssertEqual(burstAlerts(off.evaluate(account: acct, state: spendState(usedMinor: 5_000), now: t0.addingTimeInterval(60))).count, 0)
    }

    func testApiCriticalOverridesLowPercentThreshold() {
        var engine = AlertEngine()
        let acct = account()

        let alerts = engine.evaluate(account: acct, state: snapshot(percent: 10, severity: .critical, resetsAt: Date()))

        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(alerts.first?.level, .critical)
        // The Meter's numbers: what is used and the tick at the level's threshold.
        XCTAssertEqual(alerts.first?.gauge?.percent, 10)
        XCTAssertEqual(alerts.first?.gauge?.threshold, 95)
    }

    func testSpendWithNilLimitNeverAlerts() {
        var engine = AlertEngine()
        let acct = account()
        let spend = SpendInfo(usedMinor: 100, limitMinor: nil, exponent: 2, currency: "USD",
                               percent: 0, severity: .normal, enabled: true)
        let snap = UsageSnapshot(limits: [], spend: spend)

        XCTAssertEqual(engine.evaluate(account: acct, state: .ok(snap)).count, 0)
    }
}

// MARK: - 5. Credentials

final class CredentialsTests: XCTestCase {
    func testExpiresAtAcceptsBothMillisecondsAndSeconds() {
        let seconds = Date().timeIntervalSince1970 + 3600
        let milliseconds = seconds * 1000

        XCTAssertEqual(CredentialStore.expiresAtSeconds(rawExpiresAt: milliseconds), seconds, accuracy: 0.001)
        XCTAssertEqual(CredentialStore.expiresAtSeconds(rawExpiresAt: seconds), seconds, accuracy: 0.001)
    }

    func testMergeCredentialsPreservesUnknownKeysAndWritesMillisecondExpiry() throws {
        let original: [String: Any] = [
            "claudeAiOauth": [
                "accessToken": "old-access",
                "refreshToken": "old-refresh",
                "expiresAt": 1_000,
                "subscriptionType": "max",
                "scopes": ["user:inference"],
            ] as [String: Any],
        ]
        let originalData = try JSONSerialization.data(withJSONObject: original)
        let refreshed = CredentialStore.RefreshResponse(access_token: "new-access", refresh_token: "new-refresh",
                                                          expires_in: 3600, token_type: "Bearer")
        let now = Date()

        let mergedData = try XCTUnwrap(CredentialStore.mergeCredentials(cliJSON: originalData, refreshed: refreshed, now: now))

        XCTAssertFalse(String(data: mergedData, encoding: .utf8)?.contains("\n") ?? true, "emits no newline")

        let mergedRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: mergedData) as? [String: Any])
        let oauth = try XCTUnwrap(mergedRoot["claudeAiOauth"] as? [String: Any])
        XCTAssertEqual(oauth["accessToken"] as? String, "new-access")
        XCTAssertEqual(oauth["refreshToken"] as? String, "new-refresh")
        XCTAssertEqual(oauth["subscriptionType"] as? String, "max", "preserves unknown claudeAiOauth keys")
        XCTAssertEqual(oauth["scopes"] as? [String], ["user:inference"], "preserves unknown claudeAiOauth keys")

        let expectedExpiresAtMs = Int64(now.timeIntervalSince1970 * 1000) + Int64(3600 * 1000)
        XCTAssertEqual((oauth["expiresAt"] as? NSNumber)?.int64Value, expectedExpiresAtMs)
    }

    /// A 429 used to replace the state outright, blanking an account that was at 3% and reading
    /// like a plan limit. The last snapshot must survive as `.stale`.
    func testThrottleKeepsLastSnapshot() {
        let snapshot = UsageSnapshot(limits: [LimitInfo(kind: "weekly_all", group: "weekly", percent: 3,
                                                        severity: .normal, resetsAt: nil,
                                                        modelDisplayName: nil, isActive: true)],
                                     spend: nil)
        let until = Date(timeIntervalSince1970: 1_800_000_000)

        guard case .stale(let kept, let error) = AppStore.preservingSnapshot(.rateLimited(until: until),
                                                                            last: snapshot) else {
            return XCTFail("throttle with a known snapshot must render as .stale")
        }
        XCTAssertEqual(kept.limits.first?.percent, 3)
        XCTAssertTrue(error.contains("throttled"), "wording must not read as a plan limit: \(error)")

        guard case .stale(_, let failedError) = AppStore.preservingSnapshot(.failed("boom"), last: snapshot) else {
            return XCTFail("a failed poll with a known snapshot must render as .stale")
        }
        XCTAssertTrue(failedError.contains("boom"))
    }

    /// Auth states stay bare: AlertEngine keys its auth alerts off them, and stale bars would
    /// hide the one thing the user must act on.
    func testAuthStatesAreNotSoftenedToStale() {
        let snapshot = UsageSnapshot(limits: [], spend: nil)
        XCTAssertEqual(AppStore.preservingSnapshot(.needsReauth, last: snapshot), .needsReauth)
        XCTAssertEqual(AppStore.preservingSnapshot(.notLoggedIn, last: snapshot), .notLoggedIn)
        XCTAssertEqual(AppStore.preservingSnapshot(.rateLimited(until: Date(timeIntervalSince1970: 1)), last: nil),
                       .rateLimited(until: Date(timeIntervalSince1970: 1)),
                       "no snapshot yet -> nothing to preserve")
    }

    func testBackoffLadderWalksAndResetsOnSuccess() {
        var ladder = BackoffLadder()

        XCTAssertEqual(ladder.advance(), 3 * 60)
        XCTAssertEqual(ladder.advance(), 6 * 60)
        XCTAssertEqual(ladder.advance(), 12 * 60)
        XCTAssertEqual(ladder.advance(), 15 * 60)
        XCTAssertEqual(ladder.advance(), 15 * 60, "holds at the top rung")

        ladder.reset()
        XCTAssertEqual(ladder.advance(), 3 * 60, "any 2xx resets to rung 0")
    }
}

// MARK: - 6. Settings forward-compatibility

final class SettingsCodableTests: XCTestCase {
    /// A blob written by v1.0.0 (no `extraUsageAlerts` key) must still decode, keeping the user's
    /// ntfy topic and thresholds. Strict decoding would throw and silently reset everything.
    func testOldSettingsBlobDecodesWithoutLosingUserValues() throws {
        let old = """
        {"pollSeconds":300,"thresholds":{"warning":70,"critical":90},"ntfyServer":"https://ntfy.example",
         "ntfyDefaultTopic":"my-topic","showPercentInMenuBar":false,"toastEnabled":false,"soundEnabled":false}
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(Settings.self, from: old)
        XCTAssertEqual(decoded.pollSeconds, 300)
        XCTAssertEqual(decoded.thresholds.warning, 70)
        XCTAssertEqual(decoded.ntfyDefaultTopic, "my-topic")
        XCTAssertFalse(decoded.soundEnabled)
        XCTAssertTrue(decoded.extraUsageAlerts, "new field falls back to its default")
    }

    func testAlertSwitchesFilterByLevel() {
        func alert(_ key: String, _ level: AlertLevel) -> Alert {
            Alert(accountId: UUID(), accountName: "a", key: key, title: "t", body: "b", level: level)
        }
        var s = Settings()
        XCTAssertTrue(s.allows(alert("five_hour", .warning)))
        s.warningAlerts = false
        XCTAssertFalse(s.allows(alert("five_hour", .warning)))
        XCTAssertTrue(s.allows(alert("five_hour", .critical)))
        XCTAssertTrue(s.allows(alert("spendBurst", .warning)), "extra usage has its own switch")
        s.alertsEnabled = false
        XCTAssertFalse(s.allows(alert("five_hour", .critical)))
        XCTAssertFalse(s.allows(alert("spendBurst", .warning)))
    }

    func testEmptyObjectDecodesToDefaults() throws {
        let decoded = try JSONDecoder().decode(Settings.self, from: "{}".data(using: .utf8)!)
        XCTAssertEqual(decoded, Settings())
    }
}

// MARK: - 7. Menu bar text

@MainActor
final class MenuBarTextTests: XCTestCase {
    /// percents: [session, weekly_all, weekly_scoped] per account; nil account = no snapshot.
    private func store(names: [String], limits: [[Int]?], spendMinor: [Int?]? = nil) -> AppStore {
        let store = madeUpStore()
        store.accounts = names.map { Account(name: $0, kind: .local(configDirPath: "/tmp/\($0)")) }
        for (index, pair) in zip(store.accounts, limits).enumerated() {
            let (account, percents) = pair
            guard let percents else { store.states[account.id] = .notLoggedIn; continue }
            let kinds = ["session", "weekly_all", "weekly_scoped"]
            let infos = zip(kinds, percents).map { kind, percent in
                LimitInfo(kind: kind, group: nil, percent: percent, severity: .normal,
                          resetsAt: nil, modelDisplayName: kind == "weekly_scoped" ? "Fable" : nil,
                          isActive: true)
            }
            let spend = (spendMinor?[index]).map {
                SpendInfo(usedMinor: $0, limitMinor: 80_000, exponent: 2, currency: "USD",
                          percent: $0 * 100 / 80_000, severity: .normal, enabled: true)
            }
            store.states[account.id] = .ok(UsageSnapshot(limits: infos, spend: spend))
        }
        return store
    }

    func testDefaultNumberFollowsTheAccountWithTheMostRoom() {
        let s = store(names: ["claude", "claude2"], limits: [[37, 85, 100], [10, 28, 12]])
        // Higher of session and week: claude 85, claude2 28 -> the number is claude2's; no per-account tags.
        XCTAssertEqual(s.menuBarText, "28%")
        XCTAssertEqual(s.menuBarModel.numberAccount, "claude2")
        XCTAssertEqual(s.menuBarModel.marks.map(\.percent), [85, 28], "a mark for every account, higher of session and week")
        XCTAssertEqual(s.menuBarModel.marks.map(\.followed), [false, true])
    }

    func testNumberFollowsWorstLocalOrAChosenAccount() {
        let s = store(names: ["claude", "claude2"], limits: [[37, 85, 100], [10, 28, 12]])
        s.settings.look.numberFollows = NumberFollow.worst
        XCTAssertEqual(s.menuBarText, "85%")
        s.settings.look.numberFollows = NumberFollow.local
        XCTAssertEqual(s.menuBarText, "85%", "the first local Claude account")
        s.settings.look.numberFollows = s.accounts[1].id.uuidString
        XCTAssertEqual(s.menuBarText, "28%")
        s.settings.look.numberFollows = UUID().uuidString
        XCTAssertEqual(s.menuBarText, "28%", "a removed account falls back to the most room")
    }

    func testNumberSourceSelectsTheRequestedLimit() {
        let s = store(names: ["claude"], limits: [[37, 85, 100]])
        s.settings.look.numberSource = .session
        XCTAssertEqual(s.menuBarText, "37%")
        s.settings.look.numberSource = .week
        XCTAssertEqual(s.menuBarText, "85%")
        s.settings.look.numberSource = .all
        XCTAssertEqual(s.menuBarText, "100%", "worst of all three counts the per-model window")
        s.settings.look.numberSource = .higher
        XCTAssertEqual(s.menuBarText, "85%", "the per-model window does not block work")
    }

    func testNumberVisibility() {
        let s = store(names: ["claude"], limits: [[37, 60, 10]])
        s.settings.look.numberVisible = .fromWarn
        XCTAssertEqual(s.menuBarText, "", "60% is under the 75% warn line")
        s.settings.look.warnFrom = 60
        XCTAssertEqual(s.menuBarText, "60%")
        s.settings.look.numberVisible = .never
        XCTAssertEqual(s.menuBarText, "")
        XCTAssertEqual(s.menuBarModel.marks.count, 1, "marks stay when the number is hidden")
    }

    func testExtraUsageTotalAppendedWhenEnabled() {
        let s = store(names: ["claude", "claude2"], limits: [[37, 85, 100], [10, 28, 12]],
                      spendMinor: [73_859, 0])
        s.settings.menuBarShowSpend = true
        // Zero spend adds nothing — an account that has not paid shows no money.
        XCTAssertEqual(s.menuBarText, "28% · $739")
    }

    func testOnlyMenuBarAccountsCount() {
        let s = store(names: ["claude", "claude2"], limits: [[37, 85, 100], [10, 28, 12]])
        s.accounts[1].showInMenuBar = false
        XCTAssertEqual(s.menuBarText, "85%")
        XCTAssertEqual(s.menuBarModel.marks.count, 1)
    }

    func testMarkScopeAndSource() {
        let s = store(names: ["claude", "claude2"], limits: [[37, 85, 100], [100, 28, 12]])
        XCTAssertFalse(s.isBlocked(s.accounts[0].id))
        XCTAssertTrue(s.isBlocked(s.accounts[1].id))
        s.settings.look.markSource = .session
        XCTAssertEqual(s.menuBarModel.marks.map(\.percent), [37, 100])
        s.settings.look.markScope = .none
        XCTAssertTrue(s.menuBarModel.marks.isEmpty)
        XCTAssertEqual(s.menuBarText, "85%", "the number stays without marks")
    }

    func testClaudeOnlyMarksSkipCodex() {
        let s = store(names: ["claude", "codex"], limits: [[10, 20, 0], [5, 5, 0]])
        s.accounts[1].provider = .codex
        s.settings.look.markScope = .claude
        XCTAssertEqual(s.menuBarModel.marks.map(\.name), ["claude"])
    }

    func testAccountsWithoutDataAreSkipped() {
        let s = store(names: ["claude", "claude2"], limits: [nil, [10, 28, 12]])
        XCTAssertEqual(s.menuBarText, "28%")
        XCTAssertEqual(s.menuBarModel.marks.count, 1, "no snapshot -> no mark yet")
        XCTAssertEqual(store(names: ["claude"], limits: [nil]).menuBarText, "")
    }

    func testLevelUsesTheDisplayThresholdsAndServerWarnings() {
        let look = Look()
        XCTAssertEqual(look.level(74), 0)
        XCTAssertEqual(look.level(75), 1)
        XCTAssertEqual(look.level(99), 1)
        XCTAssertEqual(look.level(100), 2)
        XCTAssertEqual(look.level(10, severity: .warning), 1)
    }
}

final class LookCodableTests: XCTestCase {
    func testOldMenuBarSwitchesCarryOver() throws {
        let old = #"{"showPercentInMenuBar":false,"menuBarBlockedDot":false,"menuBarMetric":"weekly"}"#
        let decoded = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.look.numberVisible, .never)
        XCTAssertEqual(decoded.look.markScope, MarkScope.none)
        XCTAssertEqual(decoded.look.numberSource, .week)
        XCTAssertEqual(decoded.look.popoverWidth, 500, "everything else at the tuned defaults")
    }

    func testRoundTripAndUnknownValuesFallBack() throws {
        var s = Settings()
        s.look.barStyle = .segmented
        s.look.numberFollows = NumberFollow.worst
        let back = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.look, s.look)
        let odd = #"{"look":{"barStyle":"zigzag","popoverWidth":420}}"#
        let decoded = try JSONDecoder().decode(Settings.self, from: Data(odd.utf8))
        XCTAssertEqual(decoded.look.barStyle, .outlined, "an unknown case falls back to its default")
        XCTAssertEqual(decoded.look.popoverWidth, 420)
    }
}

// MARK: - 8. Account forward-compatibility

final class AccountCodableTests: XCTestCase {
    /// An accounts blob from an older version must survive: a strict throw drops the whole list,
    /// and remote accounts cannot be rediscovered — the user would have to repaste credentials.
    func testOldAccountBlobDecodesWithDefaults() throws {
        let old = """
        [{"id":"F9C7F579-8D7E-4636-9066-89392CFB45DC","name":"claude",
          "kind":{"local":{"configDirPath":"/Users/x/.claude"}},"desktopAlerts":true,"ntfyEnabled":true}]
        """.data(using: .utf8)!

        let accounts = try JSONDecoder().decode([Account].self, from: old)
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts[0].name, "claude")
        XCTAssertTrue(accounts[0].ntfyEnabled)
        XCTAssertTrue(accounts[0].showInMenuBar, "new field defaults to shown")
    }
}

// MARK: - 9. Legacy defaults migration (rename to Agents Monitor)

@MainActor
final class LegacyDefaultsMigrationTests: XCTestCase {
    private let newDomain = "com.roy.agentsmonitor.tests.new.\(UUID().uuidString)"
    private let oldDomain = "com.roy.agentsmonitor.tests.old.\(UUID().uuidString)"

    private func freshDomains() -> (new: UserDefaults, old: UserDefaults) {
        let new = UserDefaults(suiteName: newDomain)!
        let old = UserDefaults(suiteName: oldDomain)!
        new.removePersistentDomain(forName: newDomain)
        old.removePersistentDomain(forName: oldDomain)
        return (new, old)
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: newDomain)
        UserDefaults.standard.removePersistentDomain(forName: oldDomain)
        super.tearDown()
    }

    func testMigratesAccountsSettingsAndAlertMemory() {
        let (new, old) = freshDomains()
        old.set(Data("accounts".utf8), forKey: "ClaudeMonitor.accounts")
        old.set(Data("settings".utf8), forKey: "ClaudeMonitor.settings")
        old.set(Data("memory".utf8), forKey: "ClaudeMonitor.alertMemory")

        AppStore.migrateLegacyDefaults(into: new, legacy: old)

        XCTAssertEqual(new.data(forKey: "AgentsMonitor.accounts"), Data("accounts".utf8))
        XCTAssertEqual(new.data(forKey: "AgentsMonitor.settings"), Data("settings".utf8))
        XCTAssertEqual(new.data(forKey: "AgentsMonitor.alertMemory"), Data("memory".utf8))
    }

    /// Running twice must not clobber what the app has since written under the new names.
    func testDoesNotOverwriteExistingDefaults() {
        let (new, old) = freshDomains()
        old.set(Data("old".utf8), forKey: "ClaudeMonitor.accounts")
        old.set(Data("old".utf8), forKey: "ClaudeMonitor.settings")
        new.set(Data("current".utf8), forKey: "AgentsMonitor.accounts")
        new.set(Data("current".utf8), forKey: "AgentsMonitor.settings")

        AppStore.migrateLegacyDefaults(into: new, legacy: old)

        XCTAssertEqual(new.data(forKey: "AgentsMonitor.accounts"), Data("current".utf8))
    }

    func testNoLegacyDomainIsANoOp() {
        let (new, _) = freshDomains()
        AppStore.migrateLegacyDefaults(into: new, legacy: nil)
        XCTAssertNil(new.data(forKey: "AgentsMonitor.accounts"))
    }
}

// MARK: - 10. Codex

/// Before the fixture's `reset_at` timestamps (2026-09-04 / 2026-09-06), so nothing gets nulled.
private let codexFetchedAt = Date(timeIntervalSince1970: 1_788_500_000)

final class CodexParsingTests: XCTestCase {
    /// The two Codex windows must land on the same `kind` values the rest of the app keys off,
    /// or the menu-bar metrics, the blocked dot and pacing all silently skip Codex accounts.
    func testTeamFixtureMapsOntoSessionAndWeekly() throws {
        let data = try loadFixtureData("codex_usage_team")
        let snapshot = try UsageSnapshot.decodeCodex(data, fetchedAt: codexFetchedAt)

        XCTAssertEqual(snapshot.limits.count, 2, "code_review_rate_limit is null here")
        XCTAssertEqual(snapshot.limits[0].kind, "session")
        XCTAssertEqual(snapshot.limits[0].percent, 40)
        XCTAssertEqual(snapshot.limits[0].label, "Session")
        XCTAssertEqual(snapshot.limits[0].windowLength, 18000)
        XCTAssertEqual(snapshot.limits[0].severity, .normal)

        XCTAssertEqual(snapshot.limits[1].kind, "weekly_all")
        XCTAssertEqual(snapshot.limits[1].percent, 96)
        XCTAssertEqual(snapshot.limits[1].label, "Week")
        XCTAssertEqual(snapshot.limits[1].windowLength, 604800)
        XCTAssertEqual(snapshot.limits[1].severity, .critical, "graded locally: OpenAI sends no severity")

        XCTAssertEqual(snapshot.limits[1].resetsAt, Date(timeIntervalSince1970: 1_788_774_876))
        XCTAssertNil(snapshot.spend, "credits/spend_control are a remaining balance, not an amount spent")
        XCTAssertEqual(snapshot.worstPercent, 96)
        XCTAssertEqual(snapshot.blockingPercent, 96, "both Codex windows can actually stop you")
    }

    func testCountdownUsedWhenNoAbsoluteReset() throws {
        let data = Data("""
        {"rate_limit":{"primary_window":{"used_percent":80,"limit_window_seconds":18000,"reset_after_seconds":600}}}
        """.utf8)
        let snapshot = try UsageSnapshot.decodeCodex(data, fetchedAt: codexFetchedAt)

        XCTAssertEqual(snapshot.limits.count, 1)
        XCTAssertEqual(snapshot.limits[0].severity, .warning)
        XCTAssertEqual(snapshot.limits[0].resetsAt, codexFetchedAt.addingTimeInterval(600))
    }

    /// A window whose reset time has already passed is stale — the Claude path nulls it, and the
    /// pacing tick would otherwise be computed from a window that no longer exists.
    func testPastResetIsNulled() throws {
        let data = Data("""
        {"rate_limit":{"primary_window":{"used_percent":10,"limit_window_seconds":18000,"reset_at":1000}}}
        """.utf8)
        let snapshot = try UsageSnapshot.decodeCodex(data, fetchedAt: codexFetchedAt)
        XCTAssertNil(snapshot.limits[0].resetsAt)
    }

    func testEmptyPayloadYieldsNoLimits() throws {
        let snapshot = try UsageSnapshot.decodeCodex(Data("{}".utf8), fetchedAt: codexFetchedAt)
        XCTAssertTrue(snapshot.limits.isEmpty)
        XCTAssertEqual(snapshot.worstPercent, 0)
    }

    func testCodeReviewWindowDecodesWhenPresent() throws {
        let data = Data("""
        {"rate_limit":{},"code_review_rate_limit":{"used_percent":5,"limit_window_seconds":3600,"reset_at":1788774876}}
        """.utf8)
        let snapshot = try UsageSnapshot.decodeCodex(data, fetchedAt: codexFetchedAt)
        XCTAssertEqual(snapshot.limits.map(\.kind), ["code_review"])
        XCTAssertEqual(snapshot.limits[0].windowLength, 3600)
        XCTAssertNil(snapshot.blockingPercent, "a code-review cap is not a session or weekly block")
    }

    /// The new look's card sizes reach a saved look that still has the old defaults, once; a chosen size stays.
    func testOldDefaultCardSizesMoveToTheNewLook() throws {
        func look(_ json: String) throws -> Look { try JSONDecoder().decode(Look.self, from: Data(json.utf8)) }
        let old = try look(#"{"cardGap":8,"cardPadding":9,"cardRadius":8,"popoverWidth":340}"#)
        XCTAssertEqual([old.cardGap, old.cardPadding, old.cardRadius, old.popoverWidth], [6, 11, 15, 420])
        let chosen = try look(#"{"cardGap":3,"cardPadding":9,"cardRadius":0}"#)
        XCTAssertEqual([chosen.cardGap, chosen.cardPadding, chosen.cardRadius], [3, 11, 0])
        var again = old
        again.cardRadius = 8
        XCTAssertEqual(try JSONDecoder().decode(Look.self, from: JSONEncoder().encode(again)).cardRadius, 8, "chosen after the move")
    }

    /// Pro and Business Premium have no 5-hour limit: their weekly one comes in `primary_window`.
    func testWeeklyOnlyPlanIsAWeekNotASession() throws {
        let data = Data("""
        {"rate_limit":{"primary_window":{"used_percent":37,"limit_window_seconds":604800,"reset_at":1788774876},"secondary_window":null}}
        """.utf8)
        let snapshot = try UsageSnapshot.decodeCodex(data, fetchedAt: codexFetchedAt)
        XCTAssertEqual(snapshot.limits.map(\.kind), ["weekly_all"])
        XCTAssertEqual(snapshot.limits[0].label, "Week")
        XCTAssertEqual(snapshot.limits[0].shortTag, "7d")
        XCTAssertEqual(snapshot.blockingPercent, 37)
    }

    func testMonthlyWindowBlocksAndSurvivesHistory() throws {
        let data = Data("""
        {"rate_limit":{"primary_window":{"used_percent":100,"limit_window_seconds":2592000,"reset_at":1788774876}}}
        """.utf8)
        let snapshot = try UsageSnapshot.decodeCodex(data, fetchedAt: codexFetchedAt)
        XCTAssertEqual(snapshot.limits.map(\.label), ["Month"])
        XCTAssertEqual(snapshot.blockingPercent, 100)
        XCTAssertEqual(snapshot.compactLimits.map(\.shortTag), ["30d"])
        let back = UsageSnapshot(sample: UsageSample(account: UUID(), snapshot: snapshot, at: codexFetchedAt))
        XCTAssertEqual(back.limits.map(\.kind), ["monthly"])
    }

    /// Without a length the place decides, and two windows of one kind never make twin rows.
    func testWindowWithoutLengthAndTwinWindows() throws {
        let bare = try UsageSnapshot.decodeCodex(Data("""
        {"rate_limit":{"primary_window":{"used_percent":1},"secondary_window":{"used_percent":2}}}
        """.utf8), fetchedAt: codexFetchedAt)
        XCTAssertEqual(bare.limits.map(\.kind), ["session", "weekly_all"])
        let twins = try UsageSnapshot.decodeCodex(Data("""
        {"rate_limit":{"primary_window":{"used_percent":10,"limit_window_seconds":604800},"secondary_window":{"used_percent":60,"limit_window_seconds":604800}}}
        """.utf8), fetchedAt: codexFetchedAt)
        XCTAssertEqual(twins.limits.map(\.percent), [60])
    }

    /// "Session" chosen for the menu bar: a weekly-only Codex account shows its week instead of vanishing.
    @MainActor
    func testMenuBarSessionFallsBackToTheOnlyWindow() {
        let store = madeUpStore()
        let codex = Account(name: "x", kind: .local(configDirPath: "/tmp/x"), provider: .codex)
        store.accounts = [codex]
        store.settings.look.numberSource = .session
        store.settings.look.markSource = .session
        store.states[codex.id] = .ok(UsageSnapshot(limits: [
            LimitInfo(kind: "weekly_all", group: nil, percent: 37, severity: .normal, resetsAt: nil, modelDisplayName: nil, isActive: true)
        ], spend: nil))
        XCTAssertEqual(store.menuBarModel.number, 37)
        XCTAssertEqual(store.menuBarModel.marks.map(\.percent), [37])
    }

    func testInvalidPayloadThrows() {
        XCTAssertThrowsError(try UsageSnapshot.decodeCodex(Data("[]".utf8)))
    }
}

final class CodexAuthFileTests: XCTestCase {
    private var dir: String!

    override func setUpWithError() throws {
        dir = NSTemporaryDirectory() + "codex-auth-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: dir)
    }

    private func write(_ json: String) throws {
        try Data(json.utf8).write(to: URL(fileURLWithPath: CodexAuthFile.path(configDir: dir)))
    }

    /// Payload shaped like a real `~/.codex/auth.json`, with an `id_token` carrying the claims
    /// the account label is read from.
    private func authJSON(email: String) -> String {
        let claims = Data(#"{"email":"\#(email)","name":"Someone"}"#.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return """
        {"auth_mode":"chatgpt","OPENAI_API_KEY":null,
         "tokens":{"id_token":"header.\(claims).signature","access_token":"at-123",
                   "refresh_token":"rt-123","account_id":"acct-1"},
         "last_refresh":"2026-09-03T15:03:40.463592Z"}
        """
    }

    func testReadsTokenAccountIdAndEmail() throws {
        try write(authJSON(email: "someone@example.com"))
        XCTAssertEqual(try CodexAuthFile.accessToken(configDir: dir), "at-123")
        XCTAssertEqual(CodexAuthFile.accountId(configDir: dir), "acct-1")
        XCTAssertEqual(CodexAuthFile.email(configDir: dir), "someone@example.com")
    }

    func testMissingFileIsNotFound() {
        XCTAssertFalse(CodexAuthFile.exists(configDir: dir))
        XCTAssertThrowsError(try CodexAuthFile.accessToken(configDir: dir)) { error in
            XCTAssertEqual(error as? CredentialError, .notFound)
        }
    }

    /// An api-key login has no `tokens` block and no ChatGPT usage behind it — it must read as
    /// "not logged in" rather than as a broken account.
    func testApiKeyOnlyLoginIsNotFound() throws {
        try write(#"{"auth_mode":"apikey","OPENAI_API_KEY":"sk-test"}"#)
        XCTAssertThrowsError(try CodexAuthFile.accessToken(configDir: dir)) { error in
            XCTAssertEqual(error as? CredentialError, .notFound)
        }
    }

    func testTokensWithoutAccessTokenIsBadPayload() throws {
        try write(#"{"auth_mode":"chatgpt","tokens":{"refresh_token":"rt-1"}}"#)
        XCTAssertThrowsError(try CodexAuthFile.accessToken(configDir: dir)) { error in
            XCTAssertEqual(error as? CredentialError, .badPayload)
        }
    }

    func testUnparseableFileIsBadPayload() throws {
        try write("not json")
        XCTAssertThrowsError(try CodexAuthFile.accessToken(configDir: dir)) { error in
            XCTAssertEqual(error as? CredentialError, .badPayload)
        }
    }

    func testGarbageJWTYieldsNoEmail() throws {
        try write(#"{"tokens":{"access_token":"at","id_token":"nonsense"}}"#)
        XCTAssertNil(CodexAuthFile.email(configDir: dir))
    }
}

@MainActor
final class ProviderDiscoveryTests: XCTestCase {
    /// `~/.codex` first, then any other `~/.codex*` profile dir; files sharing the prefix and
    /// non-existent dirs are excluded.
    func testProfileDirsGlobsPrefixedDirectoriesOnly() throws {
        let home = NSTemporaryDirectory() + "home-\(UUID().uuidString)"
        let fm = FileManager.default
        for name in [".codex", ".codex-work", ".claude"] {
            try fm.createDirectory(atPath: "\(home)/\(name)", withIntermediateDirectories: true)
        }
        try Data("{}".utf8).write(to: URL(fileURLWithPath: "\(home)/.codex.json"))
        defer { try? fm.removeItem(atPath: home) }

        let dirs = AppStore.profileDirs(for: .codex, home: home)
        XCTAssertEqual(dirs, ["\(home)/.codex", "\(home)/.codex-work"])
        XCTAssertEqual(AppStore.profileDirs(for: .claude, home: home), ["\(home)/.claude"])
    }

    func testCodexAccountRejectsDirWithoutLogin() throws {
        let dir = NSTemporaryDirectory() + "empty-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        XCTAssertNil(AppStore.codexAccount(configDir: dir))
    }
}

// MARK: - 11. Account provider forward-compatibility

final class AccountProviderTests: XCTestCase {
    /// Accounts saved before Codex support existed carry no provider — they are all Claude, and
    /// defaulting them wrong would point the Claude poller at the wrong endpoint.
    func testBlobWithoutProviderDecodesAsClaude() throws {
        let old = """
        [{"id":"F9C7F579-8D7E-4636-9066-89392CFB45DC","name":"claude",
          "kind":{"local":{"configDirPath":"/Users/x/.claude"}},"desktopAlerts":true,"ntfyEnabled":true}]
        """.data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode([Account].self, from: old)[0].provider, .claude)
    }

    func testProviderRoundTrips() throws {
        let account = Account(name: "codex", kind: .local(configDirPath: "/Users/x/.codex"), provider: .codex)
        let decoded = try JSONDecoder().decode([Account].self, from: JSONEncoder().encode([account]))
        XCTAssertEqual(decoded[0].provider, .codex)
    }
}

// MARK: - 12. Provider presentation

#if canImport(AppKit)
import AppKit
#endif

final class ProviderPresentationTests: XCTestCase {
    #if canImport(AppKit)
    /// A misspelled SF Symbol renders as *nothing* — no crash, no warning, just a blank badge.
    /// This is the only way that mistake surfaces before someone notices the icon is missing.
    func testEveryProviderIconExists() {
        for provider in Provider.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: provider.iconSystemName, accessibilityDescription: nil),
                            "\(provider.rawValue) icon '\(provider.iconSystemName)' is not an SF Symbol on this OS")
        }
    }
    #endif

    /// The badge is there to tell providers apart, so their colors have to be far apart. Compares
    /// in RGB rather than by eye: adjacent hues would defeat the point of color-coding at all.
    func testProviderTintsAreDistinct() {
        let tints = Provider.allCases.map(\.tintRGB)
        for (i, a) in tints.enumerated() {
            for b in tints[(i + 1)...] {
                let distance = ((a.red - b.red) * (a.red - b.red)
                    + (a.green - b.green) * (a.green - b.green)
                    + (a.blue - b.blue) * (a.blue - b.blue)).squareRoot()
                XCTAssertGreaterThan(distance, 0.35, "provider tints are too close to tell apart")
            }
        }
        for tint in tints {
            for component in [tint.red, tint.green, tint.blue] {
                XCTAssertTrue((0...1).contains(component), "tint component out of sRGB range")
            }
        }
    }

    func testBadgeStyleParts() {
        XCTAssertEqual(ProviderBadgeStyle.iconAndName.showsIcon, true)
        XCTAssertEqual(ProviderBadgeStyle.iconAndName.showsName, true)
        XCTAssertEqual(ProviderBadgeStyle.icon.showsIcon, true)
        XCTAssertEqual(ProviderBadgeStyle.icon.showsName, false)
        XCTAssertEqual(ProviderBadgeStyle.name.showsIcon, false)
        XCTAssertEqual(ProviderBadgeStyle.name.showsName, true)
        XCTAssertEqual(ProviderBadgeStyle.hidden.showsIcon, false)
        XCTAssertEqual(ProviderBadgeStyle.hidden.showsName, false)
    }

    /// Settings written before the badge existed must default to showing it, not to hidden —
    /// a silent downgrade to "no badge" would look like the feature never shipped.
    func testOldSettingsBlobDefaultsToShowingTheBadge() throws {
        let old = Data(#"{"pollSeconds":300,"toastEnabled":true}"#.utf8)
        let settings = try JSONDecoder().decode(Settings.self, from: old)
        XCTAssertEqual(settings.providerBadge, .iconAndName)
        XCTAssertTrue(settings.providerColors)
    }
}

// MARK: - Shared usage cache

final class SharedUsageCacheTests: XCTestCase {
    typealias C = SharedUsageCache
    let now = Date(timeIntervalSince1970: 1_000_000)

    func testFileNameMatchesClaudeUsageScript() {
        let dir = URL(fileURLWithPath: "/tmp/x")
        XCTAssertEqual(C.file(configDir: "/Users/r/.claude-work2/", in: dir, home: "/Users/r").lastPathComponent, ".claude-work2.usage.json")
        XCTAssertEqual(C.file(configDir: "/Users/r/.claude", in: dir, home: "/Users/r").lastPathComponent, ".claude.usage.json")
    }

    func testFreshBodyIsReusedStaleBodyRefetched() {
        let t = now.timeIntervalSince1970
        XCTAssertEqual(C.decide(.init(fetched_at: t - 60, body: "B", throttled_until: 0), now: now), .use("B"))
        XCTAssertEqual(C.decide(.init(fetched_at: t - 200, body: "B", throttled_until: 0), now: now), .fetch)
        XCTAssertEqual(C.decide(nil, now: now), .fetch)
    }

    func testThrottleParksEveryReader() {
        let t = now.timeIntervalSince1970
        XCTAssertEqual(C.decide(.init(fetched_at: t - 5000, body: "B", throttled_until: t + 10), now: now), .lastKnown)
        XCTAssertEqual(C.decide(.init(fetched_at: nil, body: nil, throttled_until: t + 10), now: now), .throttled)
        XCTAssertEqual(C.decide(.init(fetched_at: nil, body: nil, throttled_until: t - 1), now: now), .fetch)
    }

    func testRoundTripAndLock() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = C.file(configDir: "/x/.claude3", in: dir)
        let entry = C.Entry(fetched_at: 1, body: "{}", throttled_until: 2)
        C.write(entry, to: url)
        XCTAssertEqual(C.read(url), entry)
        // The Python side reads this file too: keys must stay snake_case.
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["fetched_at", "body", "throttled_until"])
        XCTAssertTrue(C.tryLock(url))
        XCTAssertFalse(C.tryLock(url))
        XCTAssertTrue(C.tryLock(url, now: Date().addingTimeInterval(60)))   // stale lock is broken
        C.unlock(url)
        XCTAssertTrue(C.tryLock(url))
        C.unlock(url)
    }
}

// MARK: - History, burn rate

final class HistoryTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("am-history-\(UUID().uuidString)/history.jsonl")
    }

    private func snapshot(session: Int, week: Int, fable: Int) -> UsageSnapshot {
        UsageSnapshot(limits: [
            LimitInfo(kind: "session", group: "session", percent: session, severity: .normal,
                      resetsAt: nil, modelDisplayName: nil, isActive: true),
            LimitInfo(kind: "weekly_all", group: "weekly", percent: week, severity: .normal,
                      resetsAt: nil, modelDisplayName: nil, isActive: true),
            LimitInfo(kind: "weekly_scoped", group: "weekly", percent: fable, severity: .normal,
                      resetsAt: nil, modelDisplayName: "Fable", isActive: false),
        ], spend: nil)
    }

    func testSamplesRoundTripAndPrune() {
        let history = UsageHistory(url: tempURL())
        let id = UUID()
        let old = UsageSample(account: id, snapshot: snapshot(session: 1, week: 2, fable: 3),
                              at: Date(timeIntervalSince1970: 1_000))
        let new = UsageSample(account: id, snapshot: snapshot(session: 24, week: 21, fable: 11),
                              at: Date(timeIntervalSince1970: 2_000))
        history.append([old])
        history.append([new])

        XCTAssertEqual(history.load(since: .distantPast), [old, new])
        XCTAssertEqual(new.p, ["Session": 24, "Week": 21, "Week · Fable": 11])
        XCTAssertEqual(history.load(since: Date(timeIntervalSince1970: 1_500)), [new])

        history.prune(before: Date(timeIntervalSince1970: 1_500))
        XCTAssertEqual(history.load(since: .distantPast), [new])
    }

    func testExtraUsagePerDayAndMonth() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_796_947_200 + 12 * 3600)  // 2026-12-10 12:00 UTC
        let d = 86400.0
        func sample(_ age: Double, _ spend: Int?) -> UsageSample {
            let snap = UsageSnapshot(limits: [], spend: spend.map {
                SpendInfo(usedMinor: $0, limitMinor: 10_000, exponent: 2, currency: "USD", percent: 0, severity: .normal, enabled: true)
            })
            return UsageSample(account: UUID(), snapshot: snap, at: now.addingTimeInterval(-age))
        }
        let samples = [
            sample(12 * d, 9_000),   // 2026-11-28: no baseline, counts nowhere
            sample(11 * d, 9_500),   // +500 on 11-29
            sample(10 * d, 300),     // 11-30: counter reset, the new 300 is that day's spend
            sample(1 * d, 1_300),    // +1000 yesterday
            sample(1 * d - 60, nil), // extra usage off: skipped
            sample(0, 1_450),        // +150 today
        ]
        let days = extraUsagePerDay(samples, days: 12, now: now, calendar: cal)
        XCTAssertEqual(days, [500, 300, 0, 0, 0, 0, 0, 0, 0, 0, 1_000, 150])
        XCTAssertEqual(extraUsagePerDay([sample(0, 4_000)], days: 3, now: now, calendar: cal), [0, 0, 0])
        XCTAssertEqual(extraUsagePerMonth(samples, calendar: cal).map(\.minor), [9_500, 1_450])
    }

    func testMissingFileLoadsEmpty() {
        XCTAssertEqual(UsageHistory(url: tempURL()).load(since: .distantPast), [])
    }

    func testProjectedFull() {
        let now = Date(timeIntervalSince1970: 100_000)
        func session(_ percent: Int, resetsIn hours: Double) -> LimitInfo {
            LimitInfo(kind: "session", group: "session", percent: percent, severity: .normal,
                      resetsAt: now.addingTimeInterval(hours * 3600), modelDisplayName: nil, isActive: true)
        }
        // 20%/h over the last hour, 60% left -> full in 3h, before a reset 4h out.
        let rising = [(date: now.addingTimeInterval(-3600), percent: 20), (date: now, percent: 40)]
        let full = projectedFull(rising, limit: session(40, resetsIn: 4), now: now)
        XCTAssertEqual(full?.timeIntervalSince(now) ?? 0, 3 * 3600, accuracy: 1)
        // Same pace, but the window resets first.
        XCTAssertNil(projectedFull(rising, limit: session(40, resetsIn: 2), now: now))
        // Flat, too little history, or samples from before the reset: no projection.
        XCTAssertNil(projectedFull([(now.addingTimeInterval(-3600), 40), (now, 40)], limit: session(40, resetsIn: 4), now: now))
        XCTAssertNil(projectedFull([(now.addingTimeInterval(-300), 30), (now, 40)], limit: session(40, resetsIn: 4), now: now))
        XCTAssertNil(projectedFull([(now.addingTimeInterval(-3 * 3600), 0), (now.addingTimeInterval(-2 * 3600), 90)],
                                   limit: session(10, resetsIn: 4.5), now: now))
    }
}

// MARK: - ntfy auth, footer, fallback

final class NtfyTests: XCTestCase {
    private let server = URL(string: "https://ntfy.example.test")!

    func testAuthHeaderOnlyToSameOrigin() {
        let same = URL(string: "https://NTFY.example.test:443/other")!
        XCTAssertEqual(Ntfy.authorization(token: "tk", target: same, server: server), "Bearer tk")
        XCTAssertNil(Ntfy.authorization(token: "tk", target: URL(string: "https://ntfy.sh")!, server: server))
        XCTAssertNil(Ntfy.authorization(token: "tk", target: URL(string: "http://ntfy.example.test")!, server: server))
        XCTAssertNil(Ntfy.authorization(token: "tk", target: URL(string: "https://ntfy.example.test:8443")!, server: server))
        XCTAssertNil(Ntfy.authorization(token: nil, target: server, server: server))
        XCTAssertNil(Ntfy.authorization(token: "", target: server, server: server))
    }

    func testFooterAndFirstTag() {
        XCTAssertEqual(Ntfy.tags(["warning"]), ["agents-monitor", "warning"])
        let body = Ntfy.body("Session at 90%", flow: "session-limit", event: "20261025-101500-7f3a", host: "MacBook")
        XCTAssertEqual(body, """
        Session at 90%

        sender: agents-monitor@MacBook
        flow: session-limit
        event: 20261025-101500-7f3a
        log: Console: subsystem com.roy.agentsmonitor
        """)
        XCTAssertEqual(Ntfy.shortHost("MacBook.local"), "MacBook")
    }

    func testEventIdFormat() {
        let id = Ntfy.eventId()
        XCTAssertNotNil(id.range(of: #"^\d{8}-\d{6}-[0-9a-f]{4}$"#, options: .regularExpression))
        XCTAssertEqual(Ntfy.eventId(random: 0xAB).suffix(5), "-00ab")
    }

    func testFlowFromAlertKey() {
        XCTAssertEqual(Ntfy.flow(forAlertKey: "session|"), "session-limit")
        XCTAssertEqual(Ntfy.flow(forAlertKey: "weekly_all|"), "weekly-limit")
        XCTAssertEqual(Ntfy.flow(forAlertKey: "weekly_scoped|Fable"), "weekly-model-limit")
        XCTAssertEqual(Ntfy.flow(forAlertKey: "spendBurst"), "extra-usage")
        XCTAssertEqual(Ntfy.flow(forAlertKey: "test"), "test")
    }

    func testFallbackDecision() {
        XCTAssertFalse(Ntfy.shouldFallback(status: 200, hasFallback: true))
        XCTAssertFalse(Ntfy.shouldFallback(status: 204, hasFallback: true))
        XCTAssertTrue(Ntfy.shouldFallback(status: 401, hasFallback: true))
        XCTAssertTrue(Ntfy.shouldFallback(status: 500, hasFallback: true))
        XCTAssertTrue(Ntfy.shouldFallback(status: nil, hasFallback: true))
        XCTAssertFalse(Ntfy.shouldFallback(status: 500, hasFallback: false))
        XCTAssertFalse(Ntfy.shouldFallback(status: nil, hasFallback: false))
    }

    func testSplitTopicURL() throws {
        let parts = try XCTUnwrap(Ntfy.splitTopicURL("https://ntfy.sh/some-topic"))
        XCTAssertEqual(parts.server.absoluteString, "https://ntfy.sh")
        XCTAssertEqual(parts.topic, "some-topic")
        XCTAssertNil(Ntfy.splitTopicURL("https://ntfy.sh"))
        XCTAssertNil(Ntfy.splitTopicURL("not a url"))
        // Fallback on a different origin than the server never gets the token.
        XCTAssertNil(Ntfy.authorization(token: "tk", target: parts.server, server: server))
    }

    /// Secrets live in the Keychain: they must never appear in the persisted settings blob, and a
    /// pre-token blob must keep decoding.
    func testSettingsHoldNoSecretsAndOldBlobDecodes() throws {
        let encoded = String(decoding: try JSONEncoder().encode(Settings()), as: UTF8.self).lowercased()
        XCTAssertFalse(encoded.contains("token"))
        XCTAssertFalse(encoded.contains("fallback"))
        let old = #"{"ntfyServer":"https://ntfy.sh","ntfyDefaultTopic":"t"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(Settings.self, from: old)
        XCTAssertEqual(decoded.ntfyServer, "https://ntfy.sh")
        XCTAssertEqual(decoded.ntfyDefaultTopic, "t")
    }
}

// MARK: - Poll errors and last known numbers

final class PollErrorTests: XCTestCase {
    /// The row used to read `transport("The request timed out.")`.
    func testUsageErrorsReadAsPlainWords() {
        XCTAssertEqual(UsageError.unreachable(URLError(.timedOut)).message(company: "Anthropic"),
                       "Can't reach Anthropic: timed out")
        XCTAssertEqual(UsageError.unreachable(URLError(.notConnectedToInternet)).message(company: "OpenAI"),
                       "Can't reach OpenAI: no internet connection")
        XCTAssertEqual(UsageError.unauthorized.message(company: "Anthropic"), "Anthropic rejected the login")
        XCTAssertEqual(UsageError.rateLimited.message(company: "Anthropic"), "Anthropic is limiting usage checks")
        XCTAssertEqual(UsageError.http(503).message(company: "OpenAI"), "OpenAI's servers are having problems")
        XCTAssertEqual(UsageError.http(404).message(company: "OpenAI"), "OpenAI didn't accept the usage check")
        XCTAssertEqual(UsageError.decode("keyNotFound(...)").message(company: "Anthropic"),
                       "Anthropic sent usage data this version can't read")
        XCTAssertEqual(Provider.claude.company, "Anthropic")
        XCTAssertEqual(Provider.codex.company, "OpenAI")
    }

    func testFailedPollKeepsSnapshotWithTheMessageAsIs() {
        let snapshot = UsageSnapshot(limits: [], spend: nil)
        XCTAssertEqual(AppStore.preservingSnapshot(.failed("Can't reach Anthropic: timed out"), last: snapshot),
                       .stale(snapshot, error: "Can't reach Anthropic: timed out"))
    }

    private let sample = UsageSample(
        account: UUID(),
        snapshot: UsageSnapshot(limits: [
            LimitInfo(kind: "weekly_scoped", group: "weekly", percent: 40, severity: .normal,
                      resetsAt: nil, modelDisplayName: "Fable", isActive: true),
            LimitInfo(kind: "weekly_all", group: "weekly", percent: 82, severity: .warning,
                      resetsAt: nil, modelDisplayName: nil, isActive: true),
            LimitInfo(kind: "session", group: "session", percent: 12, severity: .normal,
                      resetsAt: nil, modelDisplayName: nil, isActive: true),
        ], spend: nil),
        at: Date(timeIntervalSince1970: 1_800_000_000))

    func testHistorySampleBecomesRowsInDisplayOrder() throws {
        let snapshot = try XCTUnwrap(AppStore.lastKnownSnapshot(cache: nil, latest: sample, now: soon))
        XCTAssertEqual(snapshot.limits.map(\.label), ["Session", "Week", "Week · Fable"])
        XCTAssertEqual(snapshot.limits.map(\.percent), [12, 82, 40])
        XCTAssertEqual(snapshot.limits[1].severity, .warning)
        XCTAssertEqual(snapshot.fetchedAt, sample.date)
        XCTAssertNil(AppStore.lastKnownSnapshot(cache: nil, latest: nil), "no history, no cache: nothing to show")
    }

    private var soon: Date { sample.date.addingTimeInterval(60) }

    /// A window that reset since the reading is back near 0%; its old number must not come back.
    func testSeedDropsWindowsThatResetSince() throws {
        let later = sample.date.addingTimeInterval(6 * 3600)   // past the 5h session, inside the week
        let seeded = try XCTUnwrap(AppStore.lastKnownSnapshot(cache: nil, latest: sample, now: later))
        XCTAssertEqual(seeded.limits.map(\.label), ["Week", "Week · Fable"])
        XCTAssertNil(AppStore.lastKnownSnapshot(cache: nil, latest: sample, now: sample.date.addingTimeInterval(8 * 86400)),
                     "older than a week: every window has reset")

        let body = #"{"five_hour":{"utilization":90,"resets_at":"2027-01-15T10:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2027-01-20T10:00:00Z"}}"#
        let fetched = ISO8601DateFormatter().date(from: "2027-01-15T08:00:00Z")!
        let cache = SharedUsageCache.Entry(fetched_at: fetched.timeIntervalSince1970, body: body, throttled_until: 0)
        let fromCache = try XCTUnwrap(AppStore.lastKnownSnapshot(cache: cache, latest: nil,
                                                                 now: fetched.addingTimeInterval(3 * 3600)))
        XCTAssertEqual(fromCache.limits.map(\.label), ["Week"], "the session reset at 10:00, now is 11:00")
    }

    /// Samples keep reset times, so a week that reset an hour after the sample is dropped too.
    func testSampleResetTimesDropAWeekThatResetSince() throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let week = LimitInfo(kind: "weekly_all", group: nil, percent: 90, severity: .warning,
                             resetsAt: at.addingTimeInterval(3600), modelDisplayName: nil, isActive: true)
        let session = LimitInfo(kind: "session", group: nil, percent: 10, severity: .normal,
                                resetsAt: at.addingTimeInterval(4 * 3600), modelDisplayName: nil, isActive: true)
        let line = try JSONEncoder().encode(UsageSample(account: UUID(),
                                                        snapshot: UsageSnapshot(limits: [week, session], spend: nil), at: at))
        let stored = try JSONDecoder().decode(UsageSample.self, from: line)
        let seeded = try XCTUnwrap(AppStore.lastKnownSnapshot(cache: nil, latest: stored, now: at.addingTimeInterval(2 * 3600)))
        XCTAssertEqual(seeded.limits.map(\.label), ["Session"])
        XCTAssertEqual(seeded.limits.first?.resetsAt, session.resetsAt)

        let old = #"{"t":1800000000,"id":"\#(UUID().uuidString)","p":{"Week":90}}"#   // pre-1.7.2 line
        XCTAssertNil(try JSONDecoder().decode(UsageSample.self, from: Data(old.utf8)).r)
    }

    /// The menu bar cannot show an age, so old stale numbers leave it; fresh stale ones stay.
    func testMenuBarIgnoresOldStaleNumbers() {
        let snapshot = UsageSnapshot(limits: [], spend: nil, fetchedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let state = AccountState.stale(snapshot, error: "x")
        XCTAssertNotNil(AppStore.menuBarSnapshot(state, now: snapshot.fetchedAt.addingTimeInterval(600)))
        XCTAssertNil(AppStore.menuBarSnapshot(state, now: snapshot.fetchedAt.addingTimeInterval(2 * 3600)))
        XCTAssertNotNil(AppStore.menuBarSnapshot(.ok(snapshot), now: snapshot.fetchedAt.addingTimeInterval(86400)))
    }

    func testUndecodableCacheFallsBackToHistory() throws {
        let broken = SharedUsageCache.Entry(fetched_at: sample.t + 60, body: "not json", throttled_until: 0)
        let seeded = try XCTUnwrap(AppStore.lastKnownSnapshot(cache: broken, latest: sample, now: soon))
        XCTAssertEqual(seeded.limits.count, 3)
    }

    /// Codex's code-review window is stored by its label and must come back as the same kind.
    func testCodexCodeReviewLabelRoundTrips() {
        let limit = LimitInfo(kind: "code_review", group: nil, percent: 5, severity: .normal,
                              resetsAt: nil, modelDisplayName: nil, isActive: true)
        let back = UsageSnapshot(sample: UsageSample(account: UUID(), snapshot: UsageSnapshot(limits: [limit], spend: nil)))
        XCTAssertEqual(back.limits.map(\.kind), ["code_review"])
        XCTAssertEqual(back.limits.map(\.label), [limit.label])
    }

    func testUnmappedTransportErrorReadsMidSentence() {
        let error = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "The network did a thing."])
        XCTAssertEqual(UsageError.unreachable(error).message(company: "OpenAI"), "Can't reach OpenAI: the network did a thing")
    }

    func testNewerCacheBodyWinsOverHistory() throws {
        let body = String(decoding: try loadFixtureData("usage_with_spend"), as: UTF8.self)
        let newer = SharedUsageCache.Entry(fetched_at: sample.t + 60, body: body, throttled_until: 0)
        let fromCache = try XCTUnwrap(AppStore.lastKnownSnapshot(cache: newer, latest: sample, now: soon))
        XCTAssertNotNil(fromCache.spend, "the cache body keeps the full detail")
        XCTAssertEqual(fromCache.fetchedAt, Date(timeIntervalSince1970: sample.t + 60))

        let older = SharedUsageCache.Entry(fetched_at: sample.t - 60, body: body, throttled_until: 0)
        XCTAssertNil(try XCTUnwrap(AppStore.lastKnownSnapshot(cache: older, latest: sample, now: soon)).spend)
        let throttledOnly = SharedUsageCache.Entry(fetched_at: nil, body: nil, throttled_until: sample.t)
        XCTAssertNotNil(AppStore.lastKnownSnapshot(cache: throttledOnly, latest: sample, now: soon))
    }

    /// Seeded numbers carry no reset times, so judging them would re-alert as a new window.
    func testStaleStateNeverAlerts() {
        var engine = AlertEngine()
        let account = Account(name: "Test", kind: .local(configDirPath: "/tmp/x"))
        let snapshot = UsageSnapshot(sample: sample)
        XCTAssertTrue(engine.evaluate(account: account, state: .stale(snapshot, error: "x")).isEmpty)
        XCTAssertFalse(engine.evaluate(account: account, state: .ok(snapshot)).isEmpty)
    }

    func testClaudeEmailReadsOauthAccount() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(KeychainService.claudeEmail(configDir: dir.path, home: dir.path))
        try Data(#"{"oauthAccount":{"emailAddress":"a@b.com"}}"#.utf8)
            .write(to: dir.appendingPathComponent(".claude.json"))
        XCTAssertEqual(KeychainService.claudeEmail(configDir: dir.path, home: dir.path), "a@b.com")
    }

    func testClaudeEmailFallsBackToHomeFileForDefaultDir() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = home.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data(#"{"oauthAccount":{"emailAddress":"c@d.com"}}"#.utf8)
            .write(to: home.appendingPathComponent(".claude.json"))
        XCTAssertEqual(KeychainService.claudeEmail(configDir: dir.path, home: home.path), "c@d.com")
        XCTAssertNil(KeychainService.claudeEmail(configDir: home.appendingPathComponent(".claude-x").path, home: home.path))
    }
}
