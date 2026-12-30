import AppKit
import XCTest
import AgentsMonitorKit
@testable import render

final class FeedbackPromptTests: XCTestCase {
    private let day: TimeInterval = 86400
    private let install = Date(timeIntervalSince1970: 1_800_000_000)

    private func may(_ s: FeedbackPromptState, days: Double, uses: Int = 500, other: Date? = nil) -> Bool {
        s.mayAsk(now: install.addingTimeInterval(days * day), installDate: install, uses: uses, minUses: 200, otherCardShownAt: other)
    }

    func testFirstAskNeedsSevenDaysAndTheUses() {
        let s = FeedbackPromptState()
        XCTAssertFalse(may(s, days: 6.9))
        XCTAssertFalse(may(s, days: 8, uses: 199))
        XCTAssertTrue(may(s, days: 7, uses: 200))
    }

    func testSentBugHoldsTipAskUntilNewVersionOrThirtyDays() throws {
        var s = FeedbackPromptState()
        XCTAssertFalse(s.holdsSupportAsk(now: install, appVersion: "1.21.0"))
        s.recordBugSent(now: install, appVersion: "1.21.0")
        XCTAssertTrue(s.holdsSupportAsk(now: install.addingTimeInterval(29 * day), appVersion: "1.21.0"))
        XCTAssertFalse(s.holdsSupportAsk(now: install.addingTimeInterval(30 * day), appVersion: "1.21.0"))
        XCTAssertFalse(s.holdsSupportAsk(now: install.addingTimeInterval(day), appVersion: "1.21.1"))
        XCTAssertEqual(try JSONDecoder().decode(FeedbackPromptState.self, from: JSONEncoder().encode(s)), s)
        XCTAssertNil(try JSONDecoder().decode(FeedbackPromptState.self, from: Data("{}".utf8)).bugSentAt)
    }

    func testSixtyDaysBetweenAsksAndQuietAfterAnswers() {
        var s = FeedbackPromptState()
        let shown = install.addingTimeInterval(8 * day)
        s.recordShown(shown)
        s.record(.notNow, now: shown)
        XCTAssertFalse(may(s, days: 8 + 59))
        XCTAssertTrue(may(s, days: 8 + 60))
        s.record(.report(.bug), now: shown)
        XCTAssertFalse(may(s, days: 8 + 119))
        XCTAssertTrue(may(s, days: 8 + 120))
    }

    func testNeverIsForeverAndThreeAsksPerInstall() {
        var s = FeedbackPromptState()
        s.record(.never, now: install)
        XCTAssertFalse(may(s, days: 5000))
        s = FeedbackPromptState()
        for i in 0..<3 { s.recordShown(install.addingTimeInterval(Double(10 + i * 100) * day)) }
        XCTAssertFalse(may(s, days: 1000))
    }

    /// The Ko-fi card's own state (`SupportPromptState.shownAt`) is what keeps the feedback card 14 days away from it.
    func testFourteenDaysAwayFromTheKofiCard() {
        let other = install.addingTimeInterval(10 * day)
        XCTAssertFalse(may(FeedbackPromptState(), days: 23.9, other: other))
        XCTAssertTrue(may(FeedbackPromptState(), days: 24, other: other))
    }

    func testGitHubFallbackStaysShortForHebrewAndEmoji() {
        let app = FeedbackApp(name: "Agents Monitor", slug: "agentsmonitor", repo: "roypadina/AgentsMonitor")
        let url = FeedbackClient.githubURL(app, kind: .bug, title: "באג", details: String(repeating: "התראה 🔔 ", count: 600), diagnostics: ["v1"])
        XCTAssertLessThanOrEqual(url.absoluteString.utf8.count, 6000)
        XCTAssertTrue(url.absoluteString.contains("what-happened="))
    }

    func testGitHubFallbackPrefillsTheTemplateField() {
        let app = FeedbackApp(name: "Agents Monitor", slug: "agentsmonitor", repo: "roypadina/AgentsMonitor")
        let url = FeedbackClient.githubURL(app, kind: .feature, title: "Zoom & Meet", details: "x", diagnostics: ["v1"])
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.first { $0.name == "template" }?.value, "feature_request.yml")
        XCTAssertEqual(items.first { $0.name == "title" }?.value, "Zoom & Meet")
        XCTAssertEqual(items.first { $0.name == "problem" }?.value, "x\n\nv1")
    }
}

@MainActor
final class UsageDataTests: XCTestCase {
    func testNeverSendsOrCountsUnderXCTest() {
        XCTAssertTrue(UsageData.blocked)
    }

    /// The report is the whole list of what is ever sent: this pins its keys and the settings snapshot's keys and values.
    /// The settings keys must equal the relay config for slug `agentsmonitor`.
    func testReportHoldsOnlyTheDocumentedKeys() throws {
        let store = AppStore()
        store.accounts = [
            Account(name: "secret-name@example.org", kind: .local(configDirPath: "/Users/someone/.claude-secret"), ntfyEnabled: true,
                    ntfyTopicOverride: "secret-topic"),
            Account(name: "Codex private", kind: .remote, provider: .codex),
        ]
        store.settings.ntfyServer = "https://ntfy.example.org"
        store.settings.alertStyles = ["warning": "secret-style"]
        store.spendGroups = [SpendGroup(name: "secret-total", members: [KeyRef(.openRouter, "secret-hash"), KeyRef(.anthropic, "apikey_secret")])]
        let settings = UsageData.usageSettings(store)
        let report = UsageData.report(installDate: Date(timeIntervalSinceNow: -10 * 86400), settings: settings,
                                      counts: ["alerts": 3], now: Date())
        XCTAssertEqual(Set(report.keys), ["app", "install", "day", "version", "build", "os", "arch", "lang",
                                          "installAge", "settings", "counts", "otherApps"])
        XCTAssertEqual(Set(settings.keys), ["claudeAccounts", "codexAccounts", "geminiAccounts", "remoteAccounts", "pollSeconds", "alertsOn", "warningAlerts",
                                            "criticalAlerts", "extraUsageAlerts", "defaultThresholds", "toast", "sound", "macAlerts",
                                            "phoneAlerts", "phoneSelfHosted", "styleWarning", "styleCritical", "groupAlwaysExpanded",
                                            "numberFollows", "numberSource", "numberVisible", "marks", "menuBarSpend", "defaultLook", "providerBadge",
                                            "providerColors", "openRouterKeys", "openRouterManagement", "anthropicApi", "newKeyPlacement", "newKeysCounted", "commandsProtected", "launchAtLogin",
                                            "cardOrder", "barStyle", "barColor", "resetPlacement", "resetFormat", "resetPrefix",
                                            "captionColor", "chevron", "markStyle", "markColor", "markSource", "markBlocked",
                                            "markFollowed", "numberGlyph", "markProviderGap", "providerStripe", "providerLogo",
                                            "dimBlocked", "barLabels", "popoverGlyph", "expandOne", "detailEmail", "detailLimits",
                                            "detailResetDate", "detailPace", "detailSparklines", "detailExtraUsage", "popoverWidth",
                                            "cardGap", "cardPadding", "cardRadius", "nameWidth", "barThickness", "percentSize",
                                            "captionSize", "markSize", "markGap", "warnFrom", "blockedAt", "placeMenuBar",
                                            "placePopover", "placeMore", "placeHidden", "macAlertsOff", "phoneAlertsOn", "orBalance",
                                            "orDesktopAlerts", "orPhoneAlerts", "orKeysInMenu", "orKeysInPopover", "spendRules",
                                            "spendRulesOn", "anthropicCollapsed", "anthropicPins", "orKeysHidden", "orKeysUncounted",
                                            "anthropicKeysHidden", "anthropicKeysUncounted", "customTotals", "customTotalsPinned",
                                            "customTotalsMixed", "anthropicPeriod", "openRouterCollapsed", "totalsCollapsed"])
        XCTAssertEqual(settings["claudeAccounts"], "1-2")
        XCTAssertEqual(settings["remoteAccounts"], "1-2")
        XCTAssertEqual(settings["phoneAlerts"], "true")
        XCTAssertEqual(settings["phoneSelfHosted"], "true")
        XCTAssertEqual(settings["styleWarning"], "other")  // an unknown style name never leaves the Mac
        XCTAssertEqual(report["installAge"] as? String, "8-30")
        XCTAssertEqual(settings["customTotals"], "1-2")
        XCTAssertEqual(settings["customTotalsMixed"], "true")
        XCTAssertEqual(settings["anthropicPeriod"], "last30Days")
        let text = String(data: try JSONSerialization.data(withJSONObject: report), encoding: .utf8)!
        for secret in ["secret-name", "secret-topic", "secret-style", "example.org", "someone", "Codex private", "secret-total", "secret-hash", "apikey_secret"] {
            XCTAssertFalse(text.contains(secret), secret)
        }
        // The relay accepts only [A-Za-z0-9+.-]{1,16} as a value.
        XCTAssertTrue(settings.values.allSatisfy { $0.range(of: #"^[A-Za-z0-9+.-]{1,16}$"#, options: .regularExpression) != nil })
    }

    func testBuckets() {
        XCTAssertEqual(UsageData.bucket(0), "0")
        XCTAssertEqual(UsageData.bucket(4), "3-5")
        XCTAssertEqual(UsageData.bucket(50), "11+")
    }
}


final class UsageDataWelcomeTests: XCTestCase {
    @MainActor func testWelcomeHoldsSendChecksUntilCloseAndKeepsOptOut() async {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let defaults = UserDefaults.standard
        let keys = ["usageDataEnabled", "usageDataInstallID", "usageDataCounts", "usageDataSentDay",
                    UsageData.lastReportKey, "usageDataRunning"]
        let saved = keys.compactMap { key in defaults.object(forKey: key).map { (key, $0) } }
        let endpoint = UsageData.endpoint
        defer {
            UsageData.endpoint = endpoint
            for key in keys { defaults.removeObject(forKey: key) }
            for (key, value) in saved { defaults.set(value, forKey: key) }
        }

        var endpointChecks = 0
        UsageData.endpoint = { endpointChecks += 1; return "" }  // no relay can be reached
        UsageData.holdUntilClosed(window)
        UsageData.sendIfDue(installDate: nil, settings: [:])
        XCTAssertTrue(UsageData.awaitingWelcome)
        XCTAssertEqual(endpointChecks, 0)

        UsageData.enabled = false
        window.close()
        XCTAssertFalse(UsageData.awaitingWelcome)
        UsageData.sendIfDue(installDate: nil, settings: [:])
        XCTAssertGreaterThan(endpointChecks, 0)
        XCTAssertEqual(defaults.object(forKey: "usageDataEnabled") as? Bool, false)

        let reopened = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        reopened.isReleasedWhenClosed = false
        UsageData.holdUntilClosed(reopened)
        XCTAssertFalse(UsageData.enabled)
        reopened.close()
        XCTAssertFalse(UsageData.awaitingWelcome)
    }
}
