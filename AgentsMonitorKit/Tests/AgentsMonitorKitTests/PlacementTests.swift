import XCTest
@testable import AgentsMonitorKit

final class PlacementTests: XCTestCase {
    private func decode(_ json: String) throws -> Account {
        try JSONDecoder().decode(Account.self, from: Data(json.utf8))
    }

    private let base = #""id":"11111111-1111-1111-1111-111111111111","name":"a","kind":{"remote":{}}"#

    func testLegacyDecode() throws {
        XCTAssertEqual(try decode("{\(base),\"showInMenuBar\":false}").placement, .popover)
        XCTAssertEqual(try decode("{\(base),\"showInMenuBar\":true}").placement, .menuBar)
        XCTAssertEqual(try decode("{\(base)}").placement, .menuBar)
        XCTAssertEqual(try decode("{\(base),\"placement\":\"hidden\",\"showInMenuBar\":true}").placement, .hidden)
    }

    func testEncodeWritesPlacementAndLegacyKey() throws {
        var account = try decode("{\(base)}")
        account.placement = .more
        let json = String(decoding: try JSONEncoder().encode(account), as: UTF8.self)
        XCTAssertTrue(json.contains("\"placement\":\"more\""))
        XCTAssertTrue(json.contains("\"showInMenuBar\":false"), "older versions read this key")
        XCTAssertEqual(try decode(json).placement, .more)
    }

    func testCheckboxesToLadder() {
        // (show, collapsed, menuBar) -> placement, all 8 combinations.
        let cases: [(Bool, Bool, Bool, Placement)] = [
            (false, false, false, .hidden), (false, true, false, .hidden), (false, false, true, .hidden), (false, true, true, .hidden),
            (true, false, false, .more), (true, true, false, .popover), (true, true, true, .menuBar),
            (true, false, true, .more),   // Collapsed off with Menu Bar on = more
        ]
        for (show, collapsed, menuBar, expected) in cases {
            XCTAssertEqual(Placement(show: show, collapsed: collapsed, menuBar: menuBar), expected, "\(show) \(collapsed) \(menuBar)")
        }
        for p in Placement.allCases {
            XCTAssertEqual(Placement(show: p.showsOnMore, collapsed: p.showsInPopover, menuBar: p.showsInMenuBar), p)
            XCTAssertTrue(!p.showsInMenuBar || p.showsInPopover, "menu bar implies collapsed")
            XCTAssertTrue(!p.showsInPopover || p.showsOnMore, "collapsed implies shown")
        }
    }

    func testCheckboxSetters() {
        func set(_ p: Placement, _ change: (inout Placement) -> Void) -> Placement { var p = p; change(&p); return p }
        XCTAssertEqual(set(.more) { $0.showsInMenuBar = true }, .menuBar, "Menu Bar on turns Collapsed on")
        XCTAssertEqual(set(.menuBar) { $0.showsInMenuBar = false }, .popover)
        XCTAssertEqual(set(.menuBar) { $0.showsInPopover = false }, .more)
        XCTAssertEqual(set(.more) { $0.showsInPopover = true }, .popover)
        XCTAssertEqual(set(.menuBar) { $0.showsOnMore = false }, .hidden)
        XCTAssertEqual(set(.hidden) { $0.showsOnMore = true }, .more)
        XCTAssertEqual(set(.hidden) { $0.showsInPopover = true }, .hidden, "boxes are disabled while hidden")
        XCTAssertEqual(set(.hidden) { $0.showsInMenuBar = true }, .hidden)
    }

    @MainActor func testProviderOpenRouter() {
        XCTAssertEqual(Provider.allCases.count, 4)
        XCTAssertTrue(AppStore.profileDirs(for: .openrouter).isEmpty)
    }

    private func limit(_ kind: String, _ percent: Int, model: String? = nil) -> LimitInfo {
        LimitInfo(kind: kind, group: nil, percent: percent, severity: .normal,
                  resetsAt: nil, modelDisplayName: model, isActive: true)
    }

    func testCompactLimitsAndTags() {
        let snap = UsageSnapshot(limits: [
            limit("code_review", 5), limit("weekly_scoped", 10, model: "Opus"),
            limit("weekly_scoped", 49, model: "Fable"), limit("weekly_all", 12), limit("session", 52),
        ], spend: nil)
        let picked = snap.compactLimits
        XCTAssertEqual(picked.map(\.kind), ["session", "weekly_all", "weekly_scoped"])
        XCTAssertEqual(picked.map(\.shortTag), ["5h", "7d", "F"])
        let codex = UsageSnapshot(limits: [limit("session", 1), limit("weekly_all", 2), limit("code_review", 3)], spend: nil)
        XCTAssertEqual(codex.compactLimits.map(\.shortTag), ["5h", "7d", "CR"])
        XCTAssertEqual(limit("foo_bar", 1).shortTag, "FB")
    }

    func testAttentionLimit() {
        let thresholds = AlertThresholds(warning: 80, critical: 95)
        let none: (LimitInfo) -> Date? = { _ in nil }
        let calm = UsageSnapshot(limits: [limit("session", 52), limit("weekly_all", 12)], spend: nil)
        XCTAssertNil(calm.attentionLimit(thresholds: thresholds, projectedFull: none))

        // Server grade alone, and the user's thresholds alone, both count.
        let graded = LimitInfo(kind: "session", group: nil, percent: 60, severity: .warning,
                               resetsAt: nil, modelDisplayName: nil, isActive: true)
        XCTAssertEqual(UsageSnapshot(limits: [graded], spend: nil)
            .attentionLimit(thresholds: thresholds, projectedFull: none)?.severity, .warning)
        let local = UsageSnapshot(limits: [limit("session", 10), limit("weekly_all", 85)], spend: nil)
        XCTAssertEqual(local.attentionLimit(thresholds: thresholds, projectedFull: none)?.limit.kind, "weekly_all")

        // Blocked beats a higher severity elsewhere; critical beats warning.
        let mixed = UsageSnapshot(limits: [limit("session", 98), limit("weekly_all", 100), limit("weekly_scoped", 85, model: "Fable")], spend: nil)
        XCTAssertEqual(mixed.attentionLimit(thresholds: thresholds, projectedFull: none)?.limit.kind, "weekly_all")
        let noBlock = UsageSnapshot(limits: [limit("session", 85), limit("weekly_all", 96)], spend: nil)
        XCTAssertEqual(noBlock.attentionLimit(thresholds: thresholds, projectedFull: none)?.limit.kind, "weekly_all")

        // Pace alone puts a calm limit on line 2, carrying the projection.
        let full = Date(timeIntervalSince1970: 1_000_000)
        let paced = calm.attentionLimit(thresholds: thresholds) { $0.kind == "session" ? full : nil }
        XCTAssertEqual(paced?.limit.kind, "session")
        XCTAssertEqual(paced?.severity, .normal)
        XCTAssertEqual(paced?.full, full)
    }

    func testShortCountdown() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(shortCountdown(to: now, now: now), "0m")
        XCTAssertEqual(shortCountdown(to: now.addingTimeInterval(59), now: now), "0m")
        XCTAssertEqual(shortCountdown(to: now.addingTimeInterval(3 * 3600 + 5 * 60), now: now), "3h 5m")
    }

    func testTheNameColumnTakesOnlyTheRoomTheBarsCanSpare() {
        var look = Look()
        XCTAssertEqual(look.nameColumn(widest: 60), 120)
        XCTAssertEqual(look.nameColumn(widest: 130.2), 131)
        XCTAssertEqual(look.nameColumn(widest: 400), 138)
        look.popoverWidth = 420
        XCTAssertEqual(look.nameColumn(widest: 400), 120)
        look.popoverWidth = 560
        look.resetPlacement = .inline
        XCTAssertEqual(look.nameColumn(widest: 400), 120)
    }

    @MainActor func testMoveAccounts() {
        let store = madeUpStore()
        store.accounts = ["a", "b", "c"].map { Account(name: $0, kind: .remote) }
        store.moveAccounts(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(store.accounts.map(\.name), ["b", "c", "a"])
        store.moveAccounts(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        XCTAssertEqual(store.accounts.map(\.name), ["a", "b", "c"])
        store.moveAccounts(fromOffsets: [1], toOffset: 3)   // Move Down (i + 2)
        XCTAssertEqual(store.accounts.map(\.name), ["a", "c", "b"])
        store.moveAccounts(fromOffsets: [1], toOffset: 0)   // Move Up (i - 1)
        XCTAssertEqual(store.accounts.map(\.name), ["c", "a", "b"])
    }

    @MainActor func testRenameAccount() {
        let store = madeUpStore()
        store.accounts = [Account(name: "old", kind: .remote)]
        let id = store.accounts[0].id
        store.renameAccount(id, to: "  Work \n")
        XCTAssertEqual(store.accounts[0].name, "Work")
        store.renameAccount(id, to: "   ")
        XCTAssertEqual(store.accounts[0].name, "Work")
        store.renameAccount(UUID(), to: "Other")
        XCTAssertEqual(store.accounts[0].name, "Work")
    }
}
