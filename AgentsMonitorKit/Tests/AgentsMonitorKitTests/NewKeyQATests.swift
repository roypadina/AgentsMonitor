import Foundation
import XCTest
@testable import AgentsMonitorKit

/// NK: keys a command changed, and editors that were open meanwhile.
@MainActor
final class NewKeyQATests: QACase {
    private func poll(_ store: AppStore, _ ids: [String]) {
        var fetch = OpenRouterFetch()
        fetch.listing = ids.map { OpenRouterKeyUsage(id: $0, name: $0, label: "sk-or-v1-x...\($0)",
                                                     usageDaily: 1, usageWeekly: 1, usageMonthly: 1) }
        store.applyOpenRouter(fetch, now: Date())
    }

    /// New keys start hidden and not counted; `known` were listed first, `later` appear afterwards.
    private func store(known: [String], later: [String]) throws -> QALive {
        let live = try QALive(self)
        live.store.settings.openRouter.managementKeyConfigured = true
        live.store.settings.newKeys = NewKeyDefaults(placement: .hidden, counted: false)
        live.store.save()
        poll(live.store, known)
        poll(live.store, known + later)
        XCTAssertEqual(live.store.openRouterKeys.map(\.id), known + later, "HARNESS: keys were not listed")
        return live
    }

    private func ref(_ live: QALive, _ id: String) throws -> String {
        try XCTUnwrap(live.host.state().keys.first { $0.ref.id == id }?.ref.string, "HARNESS: \(id) is not in the state")
    }

    private func key(_ store: AppStore, _ id: String) throws -> OpenRouterKeyConfig {
        try XCTUnwrap(store.openRouterKeys.first { $0.id == id }, "\(id) is gone")
    }

    private func describe(_ store: AppStore) -> String {
        store.openRouterKeys.map { "\($0.id) name=\($0.nickname ?? "-") \($0.placement) counted=\($0.counted)" }
            .joined(separator: "\n") + "\nmentioned: \(store.keyMemory.newHidden.map(\.id))"
    }

    private func ok(_ live: QALive, _ args: [String]) async {
        let answer = await live.run(args)
        XCTAssertEqual(answer.exit, 0, "HARNESS: \(args.joined(separator: " ")): \(answer.err)")
    }

    func test_NK01_aChangedKeyKeepsNameAndSwitchesWhenItReturns() async throws {
        let live = try store(known: ["kid-a", "kid-b"], later: ["kid-c"])
        let c = try ref(live, "kid-c")
        await ok(live, ["keys", "rename", c, "ci"])
        await ok(live, ["keys", "set", c, "--show-in", "icon", "--counted", "on"])
        let known = [try key(live.store, "kid-a"), try key(live.store, "kid-b")].map { "\($0.placement) \($0.counted)" }
        evidence("given-keys.txt", describe(live.store))

        poll(live.store, ["kid-a", "kid-b"])
        XCTAssertEqual(live.store.openRouterKeys.map(\.id), ["kid-a", "kid-b"], "HARNESS: kid-c did not go missing")
        let next = live.restarted()
        poll(next, ["kid-a", "kid-b", "kid-c"])
        let back = try key(next, "kid-c")
        XCTAssertEqual(back.nickname, "ci")
        XCTAssertEqual(back.placement, .menuBar)
        XCTAssertTrue(back.counted)
        XCTAssertFalse(next.keyMemory.newHidden.contains(KeyRef(.openRouter, "kid-c")))
        XCTAssertEqual(try ["kid-a", "kid-b"].map { try key(next, $0) }.map { "\($0.placement) \($0.counted)" }, known)

        poll(next, ["kid-a", "kid-b", "kid-c", "kid-d"])
        XCTAssertEqual(try key(next, "kid-d").placement, .hidden)
        XCTAssertFalse(try key(next, "kid-d").counted)
        XCTAssertTrue(next.keyMemory.newHidden.contains(KeyRef(.openRouter, "kid-d")))
        evidence("then-keys.txt", describe(next))
    }

    func test_NK02_anOpenRuleSheetKeepsTheCommandsChange() async throws {
        let live = try QALive(self)
        live.store.settings.commandsMayChangeProtected = true
        live.store.spendRules = [SpendRule(threshold: 10, level: .warning)]
        let opened = live.store.spendRules[0]
        await ok(live, ["rules", "edit", opened.id.uuidString, "--amount", "20"])
        XCTAssertEqual(live.store.spendRules[0].threshold, 20, "HARNESS: the command did not edit the rule")

        var draft = opened
        draft.level = .critical
        XCTAssertTrue(live.store.saveSpendRule(draft, editedFrom: opened, isNew: false))
        let saved = live.store.spendRules[0]
        XCTAssertEqual(saved.level, .critical)
        evidence("then-rule.txt", "amount=\(saved.threshold) level=\(saved.level)")
        XCTAssertEqual(saved.threshold, 20)

        // Both changed one field: the sheet wins.
        draft.threshold = 30
        XCTAssertTrue(live.store.saveSpendRule(draft, editedFrom: opened, isNew: false))
        XCTAssertEqual(live.store.spendRules[0].threshold, 30)

        // Changes that don't fit together: the command picks all keys, the sheet picks cap left.
        var before = live.store.spendRules[0]
        before.scope = .eachKey
        live.store.spendRules[0].scope = .allKeys
        var cap = before
        cap.kind = .capRemaining
        XCTAssertTrue(live.store.saveSpendRule(cap, editedFrom: before, isNew: false))
        XCTAssertEqual(live.store.spendRules[0].kind, .capRemaining)
        XCTAssertEqual(live.store.spendRules[0].scope, .eachKey)

        // The command picks percent, the sheet leaves cap left.
        before = live.store.spendRules[0]
        live.store.spendRules[0].unit = .percent
        var spend = before
        spend.kind = .spend
        XCTAssertTrue(live.store.saveSpendRule(spend, editedFrom: before, isNew: false))
        XCTAssertEqual(live.store.spendRules[0].kind, .spend)
        XCTAssertEqual(live.store.spendRules[0].unit, .usd)

        // The command turns a cap alert into spend over all keys, the sheet picks percent: the sheet's cap alert stays whole.
        before = live.store.spendRules[0]
        (before.kind, before.scope, before.unit) = (.capRemaining, .eachKey, .usd)
        (live.store.spendRules[0].kind, live.store.spendRules[0].scope, live.store.spendRules[0].unit) = (.spend, .allKeys, .usd)
        var percent = before
        percent.unit = .percent
        XCTAssertTrue(live.store.saveSpendRule(percent, editedFrom: before, isNew: false))
        XCTAssertEqual(live.store.spendRules[0].kind, .capRemaining)
        XCTAssertEqual(live.store.spendRules[0].scope, .eachKey)
        XCTAssertEqual(live.store.spendRules[0].unit, .percent)

        // The command picks percent, the sheet changes a dollar amount: never "20%".
        before = live.store.spendRules[0]
        before.unit = .usd
        live.store.spendRules[0] = before
        live.store.spendRules[0].unit = .percent
        var amount = before
        amount.threshold = before.threshold + 5
        XCTAssertTrue(live.store.saveSpendRule(amount, editedFrom: before, isNew: false))
        XCTAssertEqual(live.store.spendRules[0].unit, .usd)
        XCTAssertEqual(live.store.spendRules[0].threshold, amount.threshold)
    }

    func test_NK03_anUnchangedNameFieldKeepsTheCommandsRename() async throws {
        let live = try store(known: ["kid-a"], later: [])
        live.store.setNickname("old", forKey: "kid-a")
        let opened = "old"
        await ok(live, ["keys", "rename", try ref(live, "kid-a"), "new"])
        XCTAssertEqual(try key(live.store, "kid-a").nickname, "new", "HARNESS: the command did not rename")

        live.store.setNickname(opened, forKey: "kid-a", editedFrom: opened)
        let confirmed = try key(live.store, "kid-a").nickname
        live.store.setNickname("typed", forKey: "kid-a", editedFrom: opened)
        XCTAssertEqual(try key(live.store, "kid-a").nickname, "typed", "a typed name wins")
        evidence("then-names.txt", "confirmed unchanged: \(confirmed ?? "-"); typed: typed")
        XCTAssertEqual(confirmed, "new")

        // The account rename sheet is the same kind of field.
        live.store.accounts = [live.folderAccount("old", ".claude-old")]
        let account = live.store.accounts[0].id
        await ok(live, ["accounts", "rename", account.uuidString, "new"])
        XCTAssertEqual(live.store.accounts[0].name, "new", "HARNESS: the command did not rename the account")
        live.store.renameAccount(account, to: "old", editedFrom: "old")
        XCTAssertEqual(live.store.accounts[0].name, "new")
        live.store.renameAccount(account, to: "typed", editedFrom: "old")
        XCTAssertEqual(live.store.accounts[0].name, "typed", "a typed name wins")
    }

    func test_NK04_aHiddenKeySetToHiddenIsStillMentioned() async throws {
        let live = try store(known: ["kid-a"], later: ["kid-b", "kid-c"])
        XCTAssertEqual(live.store.keyMemory.newHidden.map(\.id), ["kid-b", "kid-c"], "HARNESS: both should be mentioned")
        await ok(live, ["keys", "set", try ref(live, "kid-b"), "--show-in", "hidden"])
        await ok(live, ["keys", "set", try ref(live, "kid-c"), "--show-in", "panel"])
        XCTAssertEqual(try key(live.store, "kid-c").placement, .popover, "HARNESS: panel is the popover")
        XCTAssertEqual(live.store.keyMemory.newHidden.map(\.id), ["kid-b"])
        evidence("then-keys.txt", describe(live.store))
    }
}
