import AppKit
import AgentsMonitorKit
import PadinaDesignSystem
import SwiftUI
import XCTest
@testable import render

@MainActor
final class NoticeHistoryTests: XCTestCase {
    private final class Fixture {
        let folder: URL
        let suite = "notice-history-" + UUID().uuidString
        let defaults: UserDefaults
        let notices: MonitorNotices

        @MainActor init() {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            defaults = UserDefaults(suiteName: suite)!
            notices = MonitorNotices(folder: folder, defaults: defaults)
        }

        var url: URL { folder.appendingPathComponent("notices.jsonl") }

        deinit {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func alert(_ account: Account = Account(name: "Studio", kind: .remote), level: AlertLevel = .warning,
                       percent: Int = 82, key: String = "session|", reset: Date? = nil) -> AgentsMonitorKit.Alert {
        .init(accountId: account.id, accountName: account.name, key: key, title: "\(account.name) — Session",
              body: "\(percent)% used", level: level, gauge: AlertGauge(percent: percent, threshold: 80, resetsAt: reset))
    }

    private func steps(_ history: NoticeHistory, _ id: UUID) -> [NoticeStep] {
        history.loadNow().entries.first { $0.id == id }?.steps ?? []
    }

    func testLifecycleTable() throws {
        typealias Event = (AlertNotice, AgentsMonitorKit.Alert) -> Void
        let fixture = Fixture(), alerts = fixture.notices, sample = alert()
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        let cases: [(String, Event, [NoticeStep.What], NoticeStep.Who, String?)] = [
            ("toast", { $0.show(alert: $1, at: at, copy: nil) }, [.shown], .app, nil),
            ("banner", { notice, _ in notice.banner(accepted: true) }, [.shown], .app, "banner"),
            ("accepted banner without a visible toast", { notice, _ in
                notice.banner(accepted: true); notice.finish(.timedOut)
            }, [.shown], .app, "banner"),
            ("rejected banner", { notice, _ in notice.banner(accepted: false) }, [], .app, nil),
            ("return", { notice, sample in
                notice.show(alert: sample, at: at, copy: nil)
                notice.snooze(at: at, for: 900)
                notice.show(alert: sample, at: at, copy: nil)
            }, [.shown, .snoozed, .shownAgain], .app, nil),
            ("close", { notice, sample in
                notice.show(alert: sample, at: at, copy: nil); notice.finish(.closed, who: .you)
            }, [.shown, .closed], .you, nil),
            ("snooze", { notice, sample in
                notice.show(alert: sample, at: at, copy: nil); notice.snooze(at: at, for: 900)
            }, [.shown, .snoozed], .you, nil),
            ("back from a snooze without a display", { notice, sample in
                notice.show(alert: sample, at: at, copy: nil)
                notice.snooze(at: at, for: 900)
                notice.finish(.timedOut)
            }, [.shown, .snoozed, .timedOut], .app, "noScreen"),
            ("over", { notice, sample in
                notice.show(alert: sample, at: at, copy: nil)
                notice.snooze(at: at, for: 900)
                notice.finish(.resolved, code: "over")
            }, [.shown, .snoozed, .resolved], .app, "over"),
            ("timeout", { notice, sample in
                notice.show(alert: sample, at: at, copy: nil); notice.finish(.timedOut)
            }, [.shown, .timedOut], .app, nil),
            ("phone success", { notice, _ in notice.phone(sent: true) }, [.phoneSent], .app, nil),
            ("phone failure", { notice, _ in notice.phone(sent: false) }, [.phoneFailed], .app, nil),
            ("copied", { notice, sample in
                notice.show(alert: sample, at: at, copy: nil)
                let copy = AlertCopyAction(prompt: "made-up prompt", write: { _ in true }, announce: { _ in }, didCopy: notice.copied)
                copy.copy()
            }, [.shown, .acted], .you, "copied"),
            ("pasteboard refused", { notice, sample in
                notice.show(alert: sample, at: at, copy: nil)
                let copy = AlertCopyAction(prompt: "made-up prompt", write: { _ in false }, announce: { _ in }, didCopy: notice.copied)
                copy.copy()
            }, [.shown], .app, nil)
        ]
        for (name, run, expected, who, code) in cases {
            let notice = alerts.alert(sample, id: UUID(), toast: name != "banner", store: AppStore.shared)
            run(notice, sample)
            let recorded = steps(alerts.history, notice.id)
            XCTAssertEqual(recorded.map(\.what), expected, name)
            if let last = recorded.last {
                XCTAssertEqual(last.who, who, name)
                XCTAssertEqual(last.code, code, name)
            }
            if expected.contains(.snoozed) {
                XCTAssertEqual(recorded.first(where: { $0.what == .snoozed })?.until, at.addingTimeInterval(900))
            }
        }
        let loaded = alerts.history.loadNow().entries
        let missed = try XCTUnwrap(loaded.first { $0.outcome(showing: false) == .missed })
        XCTAssertEqual(missed.outcomeStep.map { NoticeWords.pill(.missed, step: $0) }, "Missed: closed by itself")
        XCTAssertTrue(loaded.filter { $0.steps.last?.code == "banner" }.allSatisfy { $0.outcome(showing: false) == .quiet })
        XCTAssertEqual(MonitorNotices.words(NoticeStep(what: .shown, who: .app, code: "banner")), "Shown as a macOS notification")
        XCTAssertEqual(MonitorNotices.words(NoticeStep(what: .resolved, who: .app, code: "over")), "It did not come back after the snooze")
    }

    func testBannerComesBeforeThePhoneWhileTheToastWaitsForADisplay() {
        let fixture = Fixture(), notices = fixture.notices
        let waiting = notices.alert(alert(), id: UUID(), toast: true, store: .shared)
        waiting.banner(accepted: true)
        waiting.phone(sent: true)
        waiting.finish(.timedOut)
        XCTAssertEqual(steps(notices.history, waiting.id).map(\.what), [.shown, .phoneSent])
        XCTAssertEqual(steps(notices.history, waiting.id).first?.code, "banner")
        let usual = notices.alert(alert(), id: UUID(), toast: true, store: .shared)
        usual.banner(accepted: true)
        usual.show(alert: alert(), at: Date(), copy: nil)
        usual.phone(sent: true)
        XCTAssertEqual(steps(notices.history, usual.id).map(\.code), [nil, nil])
    }

    func testAPrivateTopicInANameStaysOutAndAReturnCarriesTheNewName() throws {
        let fixture = Fixture(), notices = fixture.notices, store = AppStore.shared
        let saved = (store.accounts, store.settings)
        defer { (store.accounts, store.settings) = saved }
        store.settings = AgentsMonitorKit.Settings()
        let old = Account(name: "Studio made-up-topic-4711", kind: .remote, ntfyEnabled: true, ntfyTopicOverride: "made-up-topic-4711")
        store.accounts = [old]
        let notice = notices.alert(alert(old), id: UUID(), toast: true, store: store)
        notice.show(alert: alert(old), at: Date(), copy: nil)
        XCTAssertEqual(notices.history.loadNow().entries.first?.title, "Studio [removed] — Session")
        notice.snooze(at: Date(), for: 900)
        try notices.history.clear()
        var renamed = old
        renamed.name = "Workshop"
        notice.show(alert: alert(renamed, percent: 91), at: Date(), copy: nil)
        let back = try XCTUnwrap(notices.history.loadNow().entries.first)
        XCTAssertEqual([back.title, back.place], ["Workshop — Session", "91% used"])
        XCTAssertFalse(try String(contentsOf: fixture.url, encoding: .utf8).contains("made-up-topic-4711"))
    }

    func testWarningSnoozesBesideNewCriticalAndResolvesOnNextWake() async throws {
        let fixture = Fixture(), notices = fixture.notices
        let store = AppStore.shared, original = (store.accounts, store.states, store.settings)
        let savedPresent = ToastPanel.present
        ToastPanel.present = { _ in }
        defer {
            ToastPanel.currentAlertIDs.forEach { ToastPanel.dismissRow($0.uuidString) }
            ToastPanel.present = savedPresent
            (store.accounts, store.states, store.settings) = original
        }
        let account = Account(name: "Studio", kind: .remote)
        let reset = Date(timeIntervalSinceNow: 600)
        func use(_ percent: Int) {
            let limit = LimitInfo(kind: "session", group: nil, percent: percent, severity: .normal, resetsAt: reset,
                                  modelDisplayName: nil, isActive: true)
            store.states = [account.id: .ok(UsageSnapshot(limits: [limit], spend: nil))]
        }
        store.accounts = [account]
        store.settings = AgentsMonitorKit.Settings()
        use(82)
        let warning = alert(account, reset: reset)
        let first = notices.alert(warning, id: UUID(), toast: true, store: store)
        let firstPresentation = ToastPanel.show(warning, sound: false, notice: first)
        try await wait { first.isShowing }
        ToastPanel.snooze(firstPresentation, for: 0.15)
        XCTAssertFalse(first.isShowing)

        use(96)
        let critical = alert(account, level: .critical, percent: 96, reset: reset)
        let second = notices.alert(critical, id: UUID(), toast: true, store: store)
        let secondPresentation = ToastPanel.show(critical, sound: false, notice: second)
        try await wait { second.isShowing && first.isShowing }
        let current = ToastPanel.currentAlertIDs
        let returned = try XCTUnwrap(current.first { $0 != secondPresentation })
        XCTAssertNotEqual(firstPresentation, returned)
        XCTAssertEqual(steps(notices.history, first.id).map(\.what), [.shown, .snoozed, .shownAgain])
        XCTAssertEqual(steps(notices.history, second.id).map(\.what), [.shown])
        XCTAssertEqual(notices.history.loadNow().entries.count, 2)

        ToastPanel.snooze(returned, for: 0.05)
        use(61)
        try await wait { self.steps(notices.history, first.id).last?.what == .resolved }
        XCTAssertEqual(steps(notices.history, first.id).last?.code, "over")
        ToastPanel.dismissRow(secondPresentation.uuidString)
        XCTAssertEqual(steps(notices.history, second.id).map(\.what), [.shown, .closed])
    }

    func testGroupTimerAndNoScreen() async throws {
        let fixture = Fixture(), notices = fixture.notices, sample = alert(), store = AppStore.shared
        let saved = (ToastPanel.present, ToastPanel.visibleFrame)
        ToastPanel.present = { _ in }
        defer {
            ToastPanel.currentAlertIDs.forEach { ToastPanel.dismissRow($0.uuidString) }
            (ToastPanel.present, ToastPanel.visibleFrame) = saved
        }
        let first = notices.alert(sample, id: UUID(), toast: true, store: store)
        let second = notices.alert(sample, id: UUID(), toast: true, store: store)
        ToastPanel.show(sample, sound: false, notice: first)
        ToastPanel.show(sample, sound: false, notice: second)
        try await wait { first.isShowing && second.isShowing }
        XCTAssertEqual(ToastPanel.currentAlertIDs.count, 2)
        try await wait(seconds: 6) { ToastPanel.currentAlertIDs.isEmpty }
        for notice in [first, second] {
            XCTAssertEqual(steps(notices.history, notice.id).map(\.what), [.shown, .timedOut])
        }

        ToastPanel.visibleFrame = { nil }
        let hidden = notices.alert(sample, id: UUID(), toast: true, store: store)
        ToastPanel.show(sample, sound: false, notice: hidden)
        try await wait { ToastPanel.currentAlertIDs.count == 1 }
        XCTAssertNil(ToastPanel.panel)
        try await wait(seconds: 6) { ToastPanel.currentAlertIDs.isEmpty }
        XCTAssertTrue(steps(notices.history, hidden.id).isEmpty)
    }

    func testPreviewHidesWithoutClosingOrShowingAgain() async throws {
        let fixture = Fixture(), notices = fixture.notices, sample = alert()
        let saved = ToastPanel.present
        ToastPanel.present = { _ in }
        defer {
            ToastPanel.currentAlertIDs.forEach { ToastPanel.dismissRow($0.uuidString) }
            ToastPanel.present = saved
        }
        let notice = notices.alert(sample, id: UUID(), toast: true, store: AppStore.shared)
        let first = ToastPanel.show(sample, sound: false, notice: notice)
        try await wait { notice.isShowing }
        ToastPanel.showPreview(.warning, style: .hairline, sound: false)
        XCTAssertEqual(ToastPanel.currentAlertIDs, [first])
        XCTAssertFalse(notice.isShowing)
        XCTAssertEqual(steps(notices.history, notice.id).map(\.what), [.shown])
        ToastPanel.show(sample, sound: false) // Ends the preview and reveals the original toast, with no new history.
        try await wait { notice.isShowing }
        XCTAssertEqual(notices.history.loadNow().entries.count, 1)
        XCTAssertEqual(steps(notices.history, notice.id).map(\.what), [.shown])
    }

    func testFanoutTracksActualResultsAndKeepsPrivateFieldsOut() async throws {
        let fixture = Fixture(), notices = fixture.notices, store = AppStore.shared
        let settings = store.settings
        defer { store.settings = settings }
        store.settings = AgentsMonitorKit.Settings()
        store.settings.ntfyServer = "https://example.com"
        let topic = "TOPIC_MARKER"
        let token = "TOKEN_MARKER"
        let errorText = "ERROR_MARKER"
        let email = "EMAIL_MARKER@example.invalid"
        var account = Account(name: "Studio", kind: .remote, ntfyEnabled: true, ntfyTopicOverride: topic)
        account.loginEmail = email
        let sample = alert(account, key: token)
        let error = NSError(domain: errorText, code: 42)
        var toastIDs: [UUID] = []
        var sends = 0
        let channels = Notifier.Channels(banner: { _, callback in callback?(true) },
                                         phone: { _, _, actualTopic, callback in
            XCTAssertEqual(actualTopic, topic)
            sends += 1
            Task {
                let sent = await Notifier.phoneSucceeded(primary: {
                    // The failed transport's error may repeat its authorization value.
                    let failure = NSError(domain: error.domain, code: error.code,
                                          userInfo: [NSLocalizedDescriptionKey: token])
                    return try? Result<Int, NSError>.failure(failure).get()
                }, fallback: { 202 })
                callback?(sent)
            }
        }, toast: { sample, notice in
            if let notice {
                toastIDs.append(notice.id)
                notice.show(alert: sample, at: Date(), copy: nil)
            }
        })
        XCTAssertEqual(Notifier.deliver([sample], account: account, channels: channels, notices: notices), 1)
        let id = try XCTUnwrap(toastIDs.first)
        try await wait { self.steps(notices.history, id).count == 2 }
        XCTAssertEqual(steps(notices.history, id).map(\.what), [.shown, .phoneSent])
        XCTAssertNil(steps(notices.history, id).first?.code)
        XCTAssertEqual(notices.history.loadNow().entries.count, 1)
        let contents = try String(contentsOf: fixture.url, encoding: .utf8)
        for marker in [topic, token, errorText, email] { XCTAssertFalse(contents.contains(marker)) }
        XCTAssertTrue(contents.contains("82% used"))
        XCTAssertTrue(contents.contains("Studio"))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: fixture.url.path)[.posixPermissions] as? Int, 0o600)

        XCTAssertEqual(Notifier.deliver([sample], account: account, counted: false, channels: channels, notices: notices), 1)
        XCTAssertEqual(sends, 2, "The Settings test still sends")
        XCTAssertEqual(toastIDs, [id], "The Settings test has no history identity")
        account.desktopAlerts = false
        account.ntfyEnabled = false
        XCTAssertEqual(Notifier.deliver([sample], account: account, channels: channels, notices: notices), 0)
        XCTAssertEqual(try String(contentsOf: fixture.url, encoding: .utf8), contents)
    }

    func testSpendAndBalanceAndMaskedProviderLabel() throws {
        let fixture = Fixture(), notices = fixture.notices, store = AppStore.shared
        let saved = (store.openRouterKeys, store.spendRules)
        defer { (store.openRouterKeys, store.spendRules) = saved }
        let key = OpenRouterKeyConfig(id: "HASH_MARKER", source: .managed, lastLabel: "sk-or-v1-MASKED_MARKER")
        let cap = SpendRule(kind: .capRemaining, scope: .key(key.id))
        let balance = SpendRule(kind: .balance)
        store.openRouterKeys = [key]
        store.spendRules = [cap, balance]
        for (rule, target, title, kind) in [(cap, key.id, "OpenRouter — \(key.displayName) cap", "spend"),
                                            (balance, "balance", "OpenRouter — balance", "balance")] {
            let alert = AgentsMonitorKit.Alert(accountId: OpenRouter.alertAccountId, accountName: "OpenRouter",
                                               key: "or|\(rule.id.uuidString)|\(target)", title: title,
                                               body: "$8.70 left · below $10.00", level: .warning)
            let notice = notices.alert(alert, id: UUID(), toast: false, store: store)
            notice.banner(accepted: true)
            let entry = try XCTUnwrap(notices.history.loadNow().entries.first { $0.id == notice.id })
            XCTAssertEqual(entry.kind, kind)
            XCTAssertEqual(entry.title, kind == "spend" ? "OpenRouter — key cap" : title)
            XCTAssertEqual(entry.place, alert.body)
        }
        let file = try String(contentsOf: fixture.url, encoding: .utf8)
        for marker in ["HASH_MARKER", "MASKED_MARKER", cap.id.uuidString, balance.id.uuidString] {
            XCTAssertFalse(file.contains(marker))
        }
    }

    func testPhoneFallbackAndFailure() async {
        var selected: [String] = []
        let recovered = await Notifier.phoneSucceeded(primary: { selected.append("primary"); return 429 },
                                                         fallback: { selected.append("fallback"); return 204 })
        XCTAssertTrue(recovered)
        XCTAssertEqual(selected, ["primary", "fallback"])
        let failed = await Notifier.phoneSucceeded(primary: { nil }, fallback: { 503 })
        XCTAssertFalse(failed)
        let success = await Notifier.phoneSucceeded(primary: { 202 }, fallback: { XCTFail("unexpected fallback"); return nil })
        XCTAssertTrue(success)
    }

    func testRestartRecordsInterruptionOnceAndTrims() async throws {
        let fixture = Fixture(), notices = fixture.notices
        let now = Date()
        let entries: [(String, [NoticeStep], Bool)] = [
            ("open", [.init(what: .shown, who: .app), .init(what: .acted, who: .you, code: "copied"),
                      .init(what: .phoneSent, who: .app)], true),
            ("snoozed", [.init(what: .shown, who: .app), .init(what: .snoozed, who: .you, until: now.addingTimeInterval(900))], true),
            ("banner", [.init(what: .shown, who: .app, code: "banner")], false),
            ("expired", [.init(at: now.addingTimeInterval(-8 * 86_400), what: .shown, who: .app)], false),
            ("closed", [.init(what: .shown, who: .app), .init(what: .closed, who: .you)], false),
            ("update", [.init(what: .snoozed, who: .you, until: now.addingTimeInterval(900))], false)
        ]
        for (title, steps, _) in entries {
            notices.history.begin(NoticeEntry(kind: title == "update" ? "update" : "limit", title: title, steps: steps))
        }
        notices.history.flush()
        let restarted = MonitorNotices(folder: fixture.folder, defaults: fixture.defaults)
        restarted.start(at: now)
        try await wait { restarted.history.loadNow().entries.flatMap(\.steps).filter { $0.what == .interrupted }.count == 2 }
        restarted.start(at: now.addingTimeInterval(10))
        try await Task.sleep(for: .milliseconds(60))
        let loaded = restarted.history.loadNow().entries
        XCTAssertEqual(loaded.count, 5)
        for (title, _, interrupted) in entries where title != "expired" {
            let entry = try XCTUnwrap(loaded.first { $0.title == title })
            let steps = entry.steps.filter { $0.what == .interrupted }
            XCTAssertEqual(steps.map(\.code), interrupted ? ["quit"] : [])
            if title == "snoozed" { XCTAssertEqual(entry.outcome(showing: false), .quiet) }
        }
    }

    func testUpdateUsesOneVersionAndWhatsNewIsOnlyOfferedWhileCurrent() throws {
        let fixture = Fixture(), notices = fixture.notices
        let now = Date(), until = now.addingTimeInterval(86_400)
        notices.recordUpdate("2.0", .shown, at: now)
        notices.recordUpdate("2.0", .later(until: until), at: now)
        notices.recordUpdate("2.0", .shown, at: until)
        notices.recordUpdate("2.0", .closed, at: until)
        notices.recordUpdate("2.0", .openedWhatsNew, at: until)
        let entries = notices.history.loadNow().entries
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.steps.map(\.what), [.shown, .snoozed, .shownAgain, .closed, .acted])
        XCTAssertEqual(entry.steps.map(\.code), ["updateShown", "updateLater", "updateShown", "updateClosed", "updateOpened"])
        var offered: String? = "2.0"
        var opens = 0
        let app = NoticeHistoryApp(live: {
            MonitorNotices.updateActions($0, offered: offered, canOpen: true, showing: false) { opens += 1 }
        })
        XCTAssertTrue(app.invoke("whatsNew", for: entry))
        offered = "2.1"
        XCTAssertFalse(app.invoke("whatsNew", for: entry))
        XCTAssertEqual(opens, 1)
    }

    func testCopyRevalidatesAtClickAndNeverActsOnAnotherEntry() throws {
        let fixture = Fixture(), notices = fixture.notices, store = AppStore.shared
        let saved = (store.accounts, store.settings, store.states)
        defer { (store.accounts, store.settings, store.states) = saved }
        let account = Account(name: "Studio", kind: .remote)
        store.accounts = [account]
        store.settings = AgentsMonitorKit.Settings()
        func use(_ percent: Int) {
            store.states = [account.id: .ok(UsageSnapshot(limits: [
                LimitInfo(kind: "session", group: nil, percent: percent, severity: .normal, resetsAt: nil,
                          modelDisplayName: nil, isActive: true)
            ], spend: nil))]
        }
        use(84)
        let sample = alert(account), notice = notices.alert(sample, id: UUID(), toast: true, store: store)
        var writes = 0
        let copy = AlertCopyAction(prompt: "made-up prompt", write: { _ in writes += 1; return true },
                                   announce: { _ in }, didCopy: notice.copied)
        notice.show(alert: sample, at: Date(), copy: copy)
        notice.finish(.closed, who: .you)
        let entry = try XCTUnwrap(notices.history.loadNow().entries.first)
        let app = NoticeHistoryApp(live: { notices.live($0, store: store) })
        XCTAssertEqual(app.live(entry).buttons.map(\.title), ["Copy for Agent"])
        XCTAssertTrue(app.invoke("copy", for: entry))
        XCTAssertEqual(steps(notices.history, entry.id).last?.code, "copied")
        var different = entry
        different.id = UUID()
        XCTAssertFalse(app.invoke("copy", for: different))
        use(60)
        XCTAssertFalse(app.invoke("copy", for: entry))
        XCTAssertNil(app.live(entry).why)
        let nextRun = MonitorNotices(folder: fixture.folder, defaults: fixture.defaults)
        use(84)
        XCTAssertTrue(nextRun.live(entry, store: store).buttons.isEmpty)
        XCTAssertEqual(writes, 1)
    }

    func testUnwritableFolderDaysAndUsageSnapshot() throws {
        let fixture = Fixture(), notices = fixture.notices, store = AppStore.shared
        let now = Date()
        let bad = fixture.folder.appendingPathComponent("file-instead-of-folder")
        try FileManager.default.createDirectory(at: fixture.folder, withIntermediateDirectories: true)
        try Data("blocked".utf8).write(to: bad)
        let blocked = MonitorNotices(folder: bad, defaults: fixture.defaults)
        let sample = alert()
        var delivered = 0
        let channels = Notifier.Channels(banner: { _, completion in completion?(true) },
                                         phone: { _, _, _, _ in XCTFail("unexpected phone") },
                                         toast: { sample, notice in
            delivered += 1
            notice?.show(alert: sample, at: now, copy: nil)
        })
        let account = Account(name: "Studio", kind: .remote)
        XCTAssertEqual(Notifier.deliver([sample], account: account, channels: channels, notices: blocked), 1)
        XCTAssertEqual(delivered, 1)
        XCTAssertNotNil(blocked.history.loadNow().problem)
        XCTAssertNotNil(blocked.setDays(2))
        XCTAssertEqual(blocked.days, 7)

        XCTAssertEqual([nil, true, "4", 2.5, Double.infinity].map(MonitorNotices.days(from:)), [7, 7, 7, 7, 7])
        XCTAssertEqual([-7, 366, 3].map { MonitorNotices.days(from: $0) }, [1, 365, 3])
        let usage = fixture.folder.appendingPathComponent("history.jsonl")
        let usageBytes = Data("{\"sample\":7}\n".utf8)
        try usageBytes.write(to: usage)
        let before = UsageData.usageSettings(store)
        notices.history.present(NoticeEntry(kind: "limit", title: "safe title"), at: now.addingTimeInterval(-3 * 86_400))
        XCTAssertEqual(notices.history.count(olderThanDays: 2, now: now), 1)
        XCTAssertNil(notices.setDays(2, at: now))
        XCTAssertEqual(fixture.defaults.integer(forKey: "historyDays"), 2)
        XCTAssertTrue(notices.history.loadNow().entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: usage), usageBytes)
        XCTAssertEqual(UsageData.usageSettings(store), before)
        XCTAssertNil(before["historyDays"])
    }

    private func wait(seconds: TimeInterval = 2, until predicate: () -> Bool) async throws {
        let end = Date(timeIntervalSinceNow: seconds)
        while !predicate(), Date() < end { try await Task.sleep(for: .milliseconds(15)) }
        XCTAssertTrue(predicate(), "Timed out waiting for the history event")
    }
}
