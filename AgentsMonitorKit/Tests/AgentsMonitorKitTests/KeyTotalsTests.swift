import XCTest
@testable import AgentsMonitorKit

private func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

/// 31 UTC days ending on `end`'s day, $1 actual each; the last day also has `lastEstimate`.
private func series(through end: Date, lastEstimate: Double = 0) -> [AnthropicDaySpend] {
    let today = OpenRouter.utcCalendar.startOfDay(for: end)
    return (0...30).reversed().map { back in
        AnthropicDaySpend(day: today.addingTimeInterval(-Double(back) * 86400), actualUSD: 1,
                          estimatedUSD: back == 0 ? lastEstimate : 0)
    }
}

private func anKey(_ id: String, _ daily: [AnthropicDaySpend]) -> AnthropicKeySpend {
    AnthropicKeySpend(id: id, name: id, hint: nil, actualUSD: 30, estimatedUSD: 0, active: true, daily: daily)
}

private func line(_ provider: KeyProvider, _ id: String, placement: Placement = .more, counted: Bool = true,
                  _ amount: Double? = 1, stale: Bool = false) -> KeyLine {
    KeyLine(ref: KeyRef(provider, id), name: id, placement: placement, counted: counted,
            today: amount, week: amount.map { $0 * 2 }, month: amount.map { $0 * 3 }, stale: stale)
}

private let bothOK = SpendSources(openRouter: .ok(stale: false), anthropic: .ok(stale: false))

final class KeyTotalsTests: XCTestCase {
    // MARK: AnthropicKeySpend.spend(in:now:)

    func testAnthropicCalendarWindows() throws {
        let now = utc("2026-12-31T10:00:00Z")   // Thursday, the 31st
        let key = anKey("a", series(through: now, lastEstimate: 0.5))
        XCTAssertEqual(try XCTUnwrap(key.spend(in: .utcDay, now: now)), 1.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(key.spend(in: .utcWeek, now: now)), 4.5, accuracy: 1e-9, "Mon 28 to Thu 31")
        XCTAssertEqual(try XCTUnwrap(key.spend(in: .utcMonth, now: now)), 31.5, accuracy: 1e-9, "the whole month fits in 31 days")
    }

    func testAnthropicMondayWeekStart() {
        let monday = utc("2026-12-07T08:00:00Z")
        XCTAssertEqual(anKey("a", series(through: monday)).spend(in: .utcWeek, now: monday), 1)
        let sunday = utc("2026-12-06T23:00:00Z")   // week Mon 30 Nov to Sun 6 Dec crosses the month
        XCTAssertEqual(anKey("a", series(through: sunday)).spend(in: .utcWeek, now: sunday), 7)
        XCTAssertEqual(anKey("a", series(through: sunday)).spend(in: .utcMonth, now: sunday), 6)
    }

    func testAnthropicNilCases() {
        let now = utc("2026-12-10T05:00:00Z")
        XCTAssertNil(anKey("a", []).spend(in: .utcDay, now: now))
        XCTAssertNil(anKey("a", series(through: now)).spend(in: .last24h, now: now))
        XCTAssertNil(anKey("a", series(through: now)).spend(in: .lastHour, now: now))
    }

    // MARK: lines

    func testLinesBothProviders() throws {
        let configs = [OpenRouterKeyConfig(id: "h1", source: .managed, nickname: "ci", placement: .popover),
                       OpenRouterKeyConfig(id: "p", source: .pasted, counted: false),
                       OpenRouterKeyConfig(id: "new", source: .managed)]
        var failed = OpenRouterKeyUsage(id: "p", label: "sk-or-v1-ppp...999", usageDaily: 9)
        failed.error = "Key rejected"
        let or = OpenRouterSnapshot(keys: [OpenRouterKeyUsage(id: "h1", label: "l", usageDaily: 1, usageWeekly: 2, usageMonthly: 3), failed])
        // A past poll: windows must be cut at its fetchedAt (2025-03-12, a Wednesday), never at the wall clock.
        let fetched = utc("2025-03-12T10:00:00Z")
        let an = AnthropicSpendSnapshot(keys: [anKey("apikey_A", series(through: fetched)), anKey("apikey_B", [])],
                                        costThrough: fetched, usageThrough: nil, fetchedAt: fetched)
        let lines = SpendTotals.lines(openRouter: configs, state: .ok(or), anthropic: .ok(an),
                                      prefs: ["apikey_A": KeyPrefs(placement: .hidden, counted: false)])
        XCTAssertEqual(lines.map(\.ref.string), ["or:h1", "or:p", "or:new", "an:apikey_A", "an:apikey_B"])
        XCTAssertEqual(lines[0].name, "ci")
        XCTAssertEqual(lines[0].placement, .popover)
        XCTAssertEqual([lines[0].today, lines[0].week, lines[0].month], [1, 2, 3])
        XCTAssertFalse(lines[1].isRead, "a key with an error has no amounts")
        XCTAssertFalse(lines[1].counted)
        XCTAssertFalse(lines[2].isRead, "a config not in the snapshot yet is unread")
        XCTAssertEqual([lines[3].today, lines[3].week, lines[3].month], [1, 3, 12])
        XCTAssertEqual(lines[3].placement, .hidden)
        XCTAssertFalse(lines[3].counted)
        XCTAssertFalse(lines[4].isRead, "no per-day cost")
        XCTAssertEqual(lines[4].placement, .more)
        XCTAssertTrue(lines[4].counted)
        XCTAssertFalse(lines.contains { $0.stale })
    }

    func testLinesStaleAndNoSnapshot() {
        let configs = [OpenRouterKeyConfig(id: "h1", source: .managed)]
        let or = OpenRouterSnapshot(keys: [OpenRouterKeyUsage(id: "h1", label: "l", usageDaily: 1)])
        let now = utc("2026-12-10T05:00:00Z")
        let an = AnthropicSpendSnapshot(keys: [anKey("a", series(through: now))], costThrough: now, usageThrough: nil, fetchedAt: now)
        let stale = SpendTotals.lines(openRouter: configs, state: .stale(or, error: "offline"),
                                      anthropic: .failed("offline", last: an), prefs: [:])
        XCTAssertEqual(stale.map(\.stale), [true, true])
        XCTAssertTrue(SpendTotals.lines(openRouter: configs, state: .idle, anthropic: .loading, prefs: [:]).isEmpty)
        XCTAssertTrue(SpendTotals.lines(openRouter: configs, state: .failed("x"), anthropic: .failed("x", last: nil), prefs: [:]).isEmpty)
        XCTAssertTrue(SpendTotals.lines(openRouter: [], state: .ok(or), anthropic: .off, prefs: [:]).isEmpty)
    }

    // MARK: sources

    func testSources() {
        let or = OpenRouterSnapshot(keys: [])
        let an = AnthropicSpendSnapshot(keys: [], costThrough: Date(), usageThrough: nil, fetchedAt: Date())
        func s(_ o: OpenRouterState, _ configured: Bool = true, _ a: AnthropicSpendState = .off) -> SpendSources {
            SpendTotals.sources(openRouterState: o, configured: configured, anthropicState: a)
        }
        XCTAssertEqual(s(.ok(or), false).openRouter, .off)
        XCTAssertEqual(s(.idle).openRouter, .notLoaded)
        XCTAssertEqual(s(.failed("x")).openRouter, .notLoaded)
        XCTAssertEqual(s(.ok(or)).openRouter, .ok(stale: false))
        XCTAssertEqual(s(.stale(or, error: "x")).openRouter, .ok(stale: true))
        XCTAssertEqual(s(.idle, true, .off).anthropic, .off)
        XCTAssertEqual(s(.idle, true, .loading).anthropic, .notLoaded)
        XCTAssertEqual(s(.idle, true, .failed("x", last: nil)).anthropic, .notLoaded)
        XCTAssertEqual(s(.idle, true, .ok(an)).anthropic, .ok(stale: false))
        XCTAssertEqual(s(.idle, true, .failed("x", last: an)).anthropic, .ok(stale: true))
    }

    // MARK: main

    func testMainCountsCountedKeysOnly() {
        let lines = [line(.openRouter, "a", 1), line(.openRouter, "b", counted: false, 100),
                     line(.anthropic, "c", placement: .hidden, 2), line(.anthropic, "d", nil)]
        let t = SpendTotals.main(lines, sources: bothOK)
        XCTAssertEqual([t.today, t.week, t.month], [3, 6, 9])
        XCTAssertEqual(t.keys, 2)
        XCTAssertEqual(t.hidden, 1, "a hidden counted key is summed")
        XCTAssertEqual(t.unread, 1)
        XCTAssertTrue(t.isPartial)
        XCTAssertFalse(t.isWaiting)
    }

    func testMainNotLoadedProviderAndStale() {
        let notLoaded = SpendTotals.main([line(.openRouter, "a")],
                                         sources: SpendSources(openRouter: .ok(stale: false), anthropic: .notLoaded))
        XCTAssertEqual(notLoaded.unread, 1, "never a silent one-provider sum")
        XCTAssertEqual(notLoaded.keys, 1)
        let off = SpendTotals.main([line(.openRouter, "a")], sources: SpendSources(openRouter: .ok(stale: false), anthropic: .off))
        XCTAssertFalse(off.isPartial)
        let stale = SpendTotals.main([line(.openRouter, "a", stale: true)], sources: bothOK)
        XCTAssertTrue(stale.stale)
        XCTAssertTrue(stale.isPartial)
        let waiting = SpendTotals.main([], sources: SpendSources(openRouter: .notLoaded, anthropic: .notLoaded))
        XCTAssertTrue(waiting.isWaiting)
        XCTAssertEqual(waiting.unread, 2)
    }

    // MARK: group

    func testGroupIgnoresCountedAndResolvesRefs() {
        let lines = [line(.openRouter, "a", counted: false, 1), line(.anthropic, "b", placement: .hidden, 2)]
        let g = SpendGroup(name: "Devs", members: [KeyRef(.openRouter, "a"), KeyRef(.anthropic, "b"),
                                                     KeyRef(.anthropic, "gone"), KeyRef(.openRouter, "gone")])
        let t = SpendTotals.group(g, lines: lines, sources: bothOK)
        XCTAssertEqual([t.today, t.week, t.month], [3, 6, 9])
        XCTAssertEqual(t.keys, 2)
        XCTAssertEqual(t.hidden, 1)
        XCTAssertEqual(t.missing, 2)
        XCTAssertFalse(t.isPartial, "deleted keys are not a read failure")

        let off = SpendTotals.group(g, lines: [line(.openRouter, "a")], sources: SpendSources(openRouter: .ok(stale: false), anthropic: .off))
        XCTAssertEqual(off.off, 2)
        XCTAssertEqual(off.missing, 1)
        XCTAssertFalse(off.isPartial)

        let unread = SpendTotals.group(g, lines: [line(.openRouter, "a")],
                                       sources: SpendSources(openRouter: .ok(stale: false), anthropic: .notLoaded))
        XCTAssertEqual(unread.unread, 2, "a provider with no numbers yet never says 'no longer in the list'")
        XCTAssertTrue(unread.isPartial)
        XCTAssertFalse(unread.isWaiting)
    }

    func testGroupEdgeCases() {
        XCTAssertEqual(SpendTotals.group(SpendGroup(name: "Empty"), lines: [line(.openRouter, "a")], sources: bothOK), SpendTotal())
        let shared = KeyRef(.openRouter, "a")
        let lines = [line(.openRouter, "a", 1)]
        let g1 = SpendTotals.group(SpendGroup(name: "1", members: [shared]), lines: lines, sources: bothOK)
        let g2 = SpendTotals.group(SpendGroup(name: "2", members: [shared]), lines: lines, sources: bothOK)
        XCTAssertEqual(g1.month, 3)
        XCTAssertEqual(g2.month, 3, "a key may sit in several totals")
        XCTAssertEqual(SpendTotals.main(lines, sources: bothOK).month, 3, "the main Total sums keys, never groups")
        let waiting = SpendTotals.group(SpendGroup(name: "w", members: [KeyRef(.anthropic, "x")]), lines: [],
                                        sources: SpendSources(openRouter: .off, anthropic: .notLoaded))
        XCTAssertTrue(waiting.isWaiting)
        let broken = KeyRef(.openRouter, "revoked")
        let failed = SpendTotals.group(SpendGroup(name: "f", members: [broken]), lines: [line(.openRouter, "revoked", nil)], sources: bothOK)
        XCTAssertFalse(failed.isWaiting, "a key that errors in a good poll is not 'checking' forever")
        XCTAssertTrue(failed.isPartial)
        XCTAssertFalse(SpendTotals.main([line(.openRouter, "revoked", nil)], sources: bothOK).isWaiting)
    }

    // MARK: breakdown

    func testBreakdown() {
        let lines = [line(.openRouter, "small", 1), line(.anthropic, "big", 5), line(.anthropic, "unread", nil),
                     line(.anthropic, "h1", placement: .hidden, 2), line(.openRouter, "h2", placement: .hidden, 1),
                     line(.anthropic, "other", 50)]
        let g = SpendGroup(name: "g", members: ["small", "big", "unread", "h1", "h2"].map {
            KeyRef($0 == "small" || $0 == "h2" ? .openRouter : .anthropic, $0)
        })
        let b = SpendTotals.breakdown(g, lines: lines)
        XCTAssertEqual(b.rows.map(\.name), ["big", "small", "unread"])
        XCTAssertEqual(b.hiddenCount, 2)
        XCTAssertEqual(b.hiddenMonth, 9)
    }

    // MARK: KeyVisibility

    func testVisibilityRows() {
        let lines = Placement.allCases.map { line(.openRouter, $0.rawValue, placement: $0) }
        let collapsed = KeyVisibility.rows(lines, collapsed: true)
        XCTAssertEqual(collapsed.shown.map(\.name), ["menuBar", "popover"])
        XCTAssertEqual(collapsed.more, 1)
        XCTAssertEqual(collapsed.hidden, 1)
        let expanded = KeyVisibility.rows(lines, collapsed: false)
        XCTAssertEqual(expanded.shown.map(\.name), ["menuBar", "popover", "more"])
        XCTAssertEqual(expanded.more, 0)
        XCTAssertEqual(expanded.hidden, 1)
    }

    // MARK: countedDaily

    func testCountedDaily() {
        let now = utc("2026-12-10T05:00:00Z")
        let keys = [anKey("a", series(through: now, lastEstimate: 0.5)), anKey("b", series(through: now)),
                    anKey("off", series(through: now))]
        let daily = SpendTotals.countedDaily(keys, prefs: ["off": KeyPrefs(counted: false)])
        XCTAssertEqual(daily.count, 31)
        XCTAssertEqual(daily.last?.actualUSD, 2)
        XCTAssertEqual(daily.last?.estimatedUSD, 0.5)
        XCTAssertEqual(daily.first?.day, utc("2026-11-10T00:00:00Z"))
        XCTAssertTrue(SpendTotals.countedDaily(keys + [anKey("empty", [])], prefs: [:]).isEmpty)
        XCTAssertFalse(SpendTotals.countedDaily(keys + [anKey("empty", [])], prefs: ["empty": KeyPrefs(counted: false)]).isEmpty,
                       "an uncounted key without a series does not matter")
    }

    // MARK: Migration

    func testFromPins() {
        XCTAssertTrue(KeyPrefsMigration.fromPins("").isEmpty)
        XCTAssertEqual(KeyPrefsMigration.fromPins("apikey_1 apikey_2"),
                       ["apikey_1": KeyPrefs(placement: .popover), "apikey_2": KeyPrefs(placement: .popover)])
    }

    @MainActor func testMigrationRunsOnce() throws {
        let domain = "KeyTotalsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set("apikey_1 apikey_2", forKey: AppStore.legacyAnthropicPinsKey)
        let store = AppStore()
        store.anthropicKeyPrefs = AppStore.loadAnthropicKeyPrefs(defaults)
        XCTAssertEqual(store.anthropicKeyPrefs.count, 2)
        store.anthropicKeyPrefs = [:]                   // the user unpins everything
        store.saveKeyTotals(defaults)
        defaults.set("apikey_3", forKey: AppStore.legacyAnthropicPinsKey)
        XCTAssertTrue(AppStore.loadAnthropicKeyPrefs(defaults).isEmpty, "the old pins never come back")
        XCTAssertEqual(defaults.string(forKey: AppStore.legacyAnthropicPinsKey), "apikey_3", "old key left in place")
    }

    @MainActor func testKeyTotalsPersistence() throws {
        let domain = "KeyTotalsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        XCTAssertEqual(AppStore.loadAnthropicPeriod(defaults), .last30Days)
        XCTAssertTrue(AppStore.loadSpendGroups(defaults).isEmpty)
        let store = AppStore()
        store.anthropicPeriod = .calendar
        store.spendGroups = [SpendGroup(name: "Devs", members: [KeyRef(.openRouter, "pasted:X")])]
        store.anthropicKeyPrefs = ["apikey_1": KeyPrefs(counted: false)]
        store.saveKeyTotals(defaults)
        XCTAssertEqual(defaults.string(forKey: AppStore.anthropicPeriodKey), "calendar")
        XCTAssertEqual(AppStore.loadAnthropicPeriod(defaults), .calendar)
        XCTAssertEqual(AppStore.loadSpendGroups(defaults), store.spendGroups)
        XCTAssertEqual(AppStore.loadAnthropicKeyPrefs(defaults), store.anthropicKeyPrefs)
        defaults.set("weekly", forKey: AppStore.anthropicPeriodKey)
        XCTAssertEqual(AppStore.loadAnthropicPeriod(defaults), .last30Days, "unknown value = default")
    }

    // MARK: Codable

    func testKeyRefCoding() throws {
        let refs = [KeyRef(.openRouter, "pasted:6F1C-AB"), KeyRef(.anthropic, "apikey_01"), KeyRef(.openRouter, "abc123")]
        let data = try JSONEncoder().encode(refs)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"["or:pasted:6F1C-AB","an:apikey_01","or:abc123"]"#)
        XCTAssertEqual(try JSONDecoder().decode([KeyRef].self, from: data), refs)
        XCTAssertNil(KeyRef(string: "xx:id"))
        XCTAssertNil(KeyRef(string: "or:"))
        XCTAssertNil(KeyRef(string: "noColon"))
        XCTAssertThrowsError(try JSONDecoder().decode(KeyRef.self, from: Data(#""zz:1""#.utf8)))
    }

    func testKeyPrefsCoding() throws {
        func decode(_ json: String) throws -> KeyPrefs { try JSONDecoder().decode(KeyPrefs.self, from: Data(json.utf8)) }
        let prefs = KeyPrefs(placement: .hidden, counted: false)
        XCTAssertEqual(try JSONDecoder().decode(KeyPrefs.self, from: JSONEncoder().encode(prefs)), prefs)
        XCTAssertEqual(try decode("{}"), KeyPrefs())
        XCTAssertEqual(try decode(#"{"placement":"popover","future":1}"#), KeyPrefs(placement: .popover))
        XCTAssertEqual(try decode(#"{"placement":"menuBar"}"#).placement, .popover, "no menu-bar level for Anthropic")
        XCTAssertEqual(try decode(#"{"placement":"sideways","counted":false}"#), KeyPrefs(counted: false))
        XCTAssertEqual(KeyPrefs(placement: .menuBar).placement, .popover)
    }

    func testSpendGroupCoding() throws {
        let g = SpendGroup(name: "Devs", members: [KeyRef(.anthropic, "apikey_1"), KeyRef(.openRouter, "pasted:U")],
                           showsWhenCollapsed: false)
        XCTAssertEqual(try JSONDecoder().decode(SpendGroup.self, from: JSONEncoder().encode(g)), g)
        let lenient = try JSONDecoder().decode(SpendGroup.self, from: Data(#"{"name":"X","members":["an:k","zz:k",7]}"#.utf8))
        XCTAssertEqual(lenient.name, "X")
        XCTAssertTrue(lenient.members.isEmpty, "a non-string member makes the list unreadable, never the group")
        let partly = try JSONDecoder().decode(SpendGroup.self, from: Data(#"{"name":"X","members":["an:k","zz:k"]}"#.utf8))
        XCTAssertEqual(partly.members, [KeyRef(.anthropic, "k")])
        XCTAssertTrue(partly.showsWhenCollapsed)
    }

    @MainActor func testAnthropicPeriod() throws {
        let store = AppStore()
        XCTAssertEqual(store.anthropicPeriod, .last30Days)
        XCTAssertEqual(AnthropicPeriod.allCases, [.last30Days, .calendar])
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(AnthropicPeriod.calendar), as: UTF8.self), #""calendar""#)
        XCTAssertEqual(try JSONDecoder().decode(AnthropicPeriod.self, from: Data(#""last30Days""#.utf8)), .last30Days)
    }

    // MARK: Store

    @MainActor func testStoreSetters() {
        let store = AppStore()
        store.openRouterKeys = [OpenRouterKeyConfig(id: "h1", source: .managed)]
        store.setCounted(false, forKey: "h1")
        XCTAssertFalse(store.openRouterKeys[0].counted)
        store.setAnthropicPlacement(.menuBar, forKey: "a")
        XCTAssertEqual(store.anthropicPrefs("a").placement, .popover)
        store.setAnthropicCounted(false, forKey: "a")
        XCTAssertEqual(store.anthropicKeyPrefs["a"], KeyPrefs(placement: .popover, counted: false))
        store.setPlacement(.more, for: [KeyRef(.anthropic, "a"), KeyRef(.openRouter, "h1")])
        store.setCounted(true, for: [KeyRef(.anthropic, "a"), KeyRef(.openRouter, "h1")])
        XCTAssertNil(store.anthropicKeyPrefs["a"], "back to defaults = no entry")
        XCTAssertTrue(store.openRouterKeys[0].counted)
        XCTAssertEqual(store.openRouterKeys[0].placement, .more)
    }

    @MainActor func testStoreGroups() {
        let store = AppStore()
        let id = store.addSpendGroup()
        XCTAssertEqual(store.spendGroups.map(\.name), ["New Total"])
        store.renameSpendGroup(id, to: "  Devs ")
        store.renameSpendGroup(id, to: "  ")
        XCTAssertEqual(store.spendGroups[0].name, "Devs")
        let a = KeyRef(.anthropic, "a")
        store.setSpendGroupMembers(id, [a, KeyRef(.openRouter, "h"), a])
        XCTAssertEqual(store.spendGroups[0].members, [a, KeyRef(.openRouter, "h")])
        store.setShowsWhenCollapsed(false, forGroup: id)
        XCTAssertFalse(store.spendGroups[0].showsWhenCollapsed)
        store.removeSpendGroup(id)
        XCTAssertTrue(store.spendGroups.isEmpty)
    }

    @MainActor func testStoreTotals() {
        let store = AppStore()
        store.openRouterKeys = [OpenRouterKeyConfig(id: "h1", source: .managed), OpenRouterKeyConfig(id: "h2", source: .managed, counted: false)]
        store.setOpenRouterStateForTesting(.ok(OpenRouterSnapshot(keys: [
            OpenRouterKeyUsage(id: "h1", label: "l", usageDaily: 1, usageWeekly: 2, usageMonthly: 3),
            OpenRouterKeyUsage(id: "h2", label: "l", usageDaily: 10, usageWeekly: 20, usageMonthly: 30)])))
        store.spendGroups = [SpendGroup(name: "g", members: [KeyRef(.openRouter, "h2"), KeyRef(.anthropic, "x")])]
        XCTAssertEqual(store.spendSources, SpendSources(openRouter: .ok(stale: false), anthropic: .off))
        XCTAssertEqual(store.keyLines.count, 2)
        XCTAssertEqual(store.mainSpendTotal.month, 3)
        XCTAssertEqual(store.spendGroupTotals.first?.total.month, 30)
        XCTAssertEqual(store.spendGroupTotals.first?.total.off, 1)
    }
}

/// A key is new once: the setting for new keys never touches a key the app has seen.
final class NewKeyTests: XCTestCase {
    private let hidden = NewKeyDefaults(placement: .hidden, counted: false)

    private func listed(_ memory: inout KeyMemory, _ old: [OpenRouterKeyConfig], _ ids: [String], new: NewKeyDefaults) -> [OpenRouterKeyConfig] {
        let merged = AppStoreMerge.merged(old, ids)
        return memory.settle(merged, old: old, new: new)
    }

    func testTheFirstListIsNotNewAndLaterKeysAre() {
        var memory = KeyMemory()
        var keys = listed(&memory, [], ["a", "b"], new: hidden)
        XCTAssertEqual(keys.map(\.placement), [.more, .more])
        XCTAssertTrue(memory.newHidden.isEmpty)
        keys = listed(&memory, keys, ["a", "b", "c"], new: hidden)
        XCTAssertEqual(keys.map(\.placement), [.more, .more, .hidden])
        XCTAssertEqual(keys.map(\.counted), [true, true, false])
        XCTAssertEqual(memory.newHidden, [KeyRef(.openRouter, "c")])
        // The app's own default is as before.
        keys = listed(&memory, keys, ["a", "b", "c", "d"], new: NewKeyDefaults())
        XCTAssertEqual(keys.last?.placement, .more)
        XCTAssertEqual(keys.last?.counted, true)
    }

    func testAnEmptyFirstListCountsAsAList() {
        var memory = KeyMemory()
        XCTAssertEqual(listed(&memory, [], [], new: hidden), [])
        XCTAssertEqual(listed(&memory, [], ["a"], new: hidden).first?.placement, .hidden)
    }

    func testAKeyThatWasAwayKeepsItsChoicesAlsoAfterARestart() throws {
        var memory = KeyMemory()
        var keys = listed(&memory, [], ["a", "b"], new: hidden)
        (keys[1].placement, keys[1].counted, keys[1].nickname) = (.menuBar, false, "ci")
        keys = listed(&memory, keys, ["a"], new: hidden)
        XCTAssertNil(memory.openRouterAway.first?.lastLabel)
        memory = try JSONDecoder().decode(KeyMemory.self, from: JSONEncoder().encode(memory))
        keys = listed(&memory, keys, ["a", "b"], new: hidden)
        XCTAssertEqual([keys[1].placement], [.menuBar])
        XCTAssertFalse(keys[1].counted)
        XCTAssertEqual(keys[1].nickname, "ci")
        XCTAssertTrue(memory.newHidden.isEmpty && memory.openRouterAway.isEmpty)
    }

    func testAnthropicKeys() {
        var memory = KeyMemory(), prefs = ["b": KeyPrefs(placement: .popover)]
        memory.settle(["a", "b"], prefs: &prefs, new: hidden)
        XCTAssertEqual(prefs, ["b": KeyPrefs(placement: .popover)], "the first list is not new")
        memory.settle(["b"], prefs: &prefs, new: hidden)
        memory.settle(["a", "b", "c"], prefs: &prefs, new: hidden)
        XCTAssertEqual(prefs, ["b": KeyPrefs(placement: .popover), "c": KeyPrefs(placement: .hidden, counted: false)])
        XCTAssertEqual(memory.newHidden, [KeyRef(.anthropic, "c")])
        memory.settle(["d"], prefs: &prefs, new: NewKeyDefaults(placement: .menuBar))
        XCTAssertEqual(prefs["d"]?.placement, .popover, "Anthropic keys have no menu bar")
    }

    @MainActor func testTheStoreSaysWhichKeysStartedHidden() throws {
        let store = AppStore()
        store.keyMemory = KeyMemory()
        store.openRouterKeys = []
        store.anthropicSpend = .off
        store.settings.openRouter.managementKeyConfigured = true
        store.settings.newKeys = hidden
        func poll(_ ids: [String]?) {
            var fetch = OpenRouterFetch()
            fetch.listing = ids?.map { OpenRouterKeyUsage(id: $0, name: $0, label: "sk-or-v1-x...\($0)", usageDaily: 1, usageWeekly: 1, usageMonthly: 1) }
            if ids == nil { fetch.managementError = "Can't reach OpenRouter" }
            store.applyOpenRouter(fetch, now: Date())
        }
        poll(["a"])
        poll(nil)
        poll(["a", "b", "c"])
        XCTAssertEqual(store.newHiddenKeys().map(\.name), ["b", "c"])
        XCTAssertEqual(store.mainSpendTotal.keys, 1)
        XCTAssertEqual(AppStore.loadKeyMemory(managed: false), store.keyMemory)
        store.setPlacement(.popover, forKey: "b")
        XCTAssertEqual(store.newHiddenKeys().map(\.name), ["c"])
        store.showNewKeys()
        XCTAssertTrue(store.newHiddenKeys().isEmpty)
        XCTAssertEqual(store.openRouterKeys.last?.placement, .more)
        XCTAssertEqual(store.openRouterKeys.last?.counted, true)
        poll(["a", "b", "c", "d"])
        store.keepNewKeysHidden()
        XCTAssertTrue(store.newHiddenKeys().isEmpty)
        XCTAssertEqual(store.openRouterKeys.last?.placement, .hidden)
        // Disconnected and connected again: no key is new, and each has what it had.
        store.keyMemory.leave(store.openRouterKeys)
        store.openRouterKeys = []
        poll(["d", "a", "b"])
        XCTAssertEqual(store.openRouterKeys.map(\.placement), [.hidden, .more, .popover])
        XCTAssertTrue(store.newHiddenKeys().isEmpty)
    }

    func testTheFileTakesTheSettingAlongAndAnEarlierFileLeavesItAlone() throws {
        var settings = Settings()
        settings.newKeys = hidden
        let text = try AccountFile.export(accounts: [], settings: settings).text
        // The file as it was before this setting, with its own check.
        let start = try XCTUnwrap(text.range(of: "    \"newKeys\": {")), end = try XCTUnwrap(text.range(of: "    },\n", range: start.upperBound..<text.endIndex))
        var old = text.replacingCharacters(in: start.lowerBound..<end.upperBound, with: "")
        let check = try XCTUnwrap(old.range(of: #""check": "[0-9a-f]{16}""#, options: .regularExpression))
        old.replaceSubrange(check, with: "\"check\": \"\"")
        let hash = old.utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        old = old.replacingOccurrences(of: "\"check\": \"\"", with: "\"check\": \"" + String(format: "%016llx", hash) + "\"")
        let plan = AccountImportPlan(file: try AccountFile.read(Data(old.utf8)), accounts: [], settings: settings, home: "/tmp/made-up", folderFacts: [:], choices: .init(takeSettings: true))
        XCTAssertEqual(plan.materialize().settings, settings)
        XCTAssertEqual(try AccountFile.read(Data(text.utf8)).settings["newKeys.placement"], "hidden")
        XCTAssertEqual(try AccountFile.read(Data(text.utf8)).settings["newKeys.counted"], "false")
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: Data("{}".utf8)).newKeys, NewKeyDefaults())
    }
}

private enum AppStoreMerge {
    static func merged(_ old: [OpenRouterKeyConfig], _ ids: [String]) -> [OpenRouterKeyConfig] {
        old.filter { ids.contains($0.id) } + ids.filter { id in !old.contains { $0.id == id } }
            .map { OpenRouterKeyConfig(id: $0, source: .managed, lastName: $0, lastLabel: "sk-or-v1-x...\($0)") }
    }
}
