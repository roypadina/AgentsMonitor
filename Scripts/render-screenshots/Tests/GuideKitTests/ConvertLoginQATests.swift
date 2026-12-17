import XCTest
import AgentsMonitorKit
@testable import render

/// CV: turning an own login into a Claude Code login of a chosen folder.
@MainActor
final class ConvertLoginQATests: QACase {
    private typealias Tab = AccountsTab

    /// CV-01: no login refuses, stale warns, live confirms plainly.
    func test_CV01_switchIsRefusedWarnedOrPlainlyConfirmedByStatus() {
        let statuses: [(String, ClaudeProfiles.LoginStatus)] = [("none", .none), ("stale", .stale), ("live", .live)]
        let got = statuses.map { Tab.convertPlan(status: $0.1) }
        evidence("given-statuses.txt", statuses.map(\.0).joined(separator: ", "))
        evidence("then-plans.txt", zip(statuses, got).map { "\($0.0.0): \($0.1)" }.joined(separator: "\n"))
        XCTAssertEqual(got[0], .refuse)
        XCTAssertEqual(got[1], .confirm(staleWarning: true))
        XCTAssertEqual(got[2], .confirm(staleWarning: false))
    }

    /// CV-02: same id and settings; the switch itself deletes nothing.
    func test_CV02_switchKeepsIdAndSettingsAndDeletesNothing() {
        let a = Account(name: "a@example.com", kind: .local(configDirPath: "/qa/home/.claude"))
        var x = Account(name: "Work", kind: .remote, desktopAlerts: false, ntfyTopicOverride: "qa-topic", placement: .popover)
        x.loginEmail = "x@example.com"
        let c = Account(name: "acct#3", kind: .remote)
        let before = [a, x, c]
        let moved = Tab.converted(x, toFolder: "/qa/home/.claude-work")
        let after = [a, moved, c]
        evidence("given-list.txt", describe(before) + "\nconvert Work to /qa/home/.claude-work")
        evidence("then-list-and-item.txt", describe(after) + "\nThe own Keychain item stays until the account is removed (AC-04).")
        XCTAssertEqual(moved.kind, .local(configDirPath: "/qa/home/.claude-work"))
        XCTAssertEqual(moved.id, x.id)
        var want = x; want.kind = .local(configDirPath: "/qa/home/.claude-work")
        XCTAssertEqual(moved, want, "name, placement, alerts, override, loginEmail kept")
        XCTAssertEqual(after[0], a); XCTAssertEqual(after[2], c)
    }

    /// CV-03 (DECISION PD-4 default A): a folder of another email still gets the plain confirm.
    func test_CV03_switchIsOfferedForAFolderOfAnotherEmail() {
        let plan = Tab.convertPlan(status: .live, accountEmail: "a@example.com", folderEmail: "b@example.com")
        evidence("given-input.txt", "own login loginEmail a@example.com; folder email b@example.com; status live; PD-4 default A")
        evidence("then-plan.txt", "\(plan)")
        XCTAssertEqual(plan, .confirm(staleWarning: false))
    }

    /// CV-04: the switch happens only after the folder's login read usage.
    func test_CV04_switchHappensOnlyAfterOneGoodRead() {
        let snap = UsageSnapshot(limits: [], spend: nil)
        let failing: [(String, AccountState)] = [("needsReauth", .needsReauth), ("keychainDenied", .keychainDenied), ("notLoggedIn", .notLoggedIn),
            ("rateLimited(60 s)", .rateLimited(until: Date().addingTimeInterval(60))), ("failed(HTTP 500)", .failed("HTTP 500"))]
        let got = failing.map { Tab.convertAfterProbe($0.1) }
        let ok = Tab.convertAfterProbe(.ok(snap))
        evidence("given-states.txt", failing.map(\.0).joined(separator: ", ") + "; ok(snapshot)")
        evidence("then-decisions.txt", zip(failing, got).map { "\($0.0.0): \($0.1)" }.joined(separator: "\n") + "\nok: \(ok)")
        XCTAssertTrue(ok, "a good read switches")
        XCTAssertEqual(got, [false, false, false, false, false], "a failing read keeps the own login")
    }

    /// CV-05: a last-good snapshot behind a failed read is not proof; only a good read is.
    func test_CV05_onlyAGoodReadSwitches() {
        let snap = UsageSnapshot(limits: [], spend: nil)
        let stale = Tab.convertAfterProbe(.stale(snap, error: "HTTP 500")), ok = Tab.convertAfterProbe(.ok(snap))
        evidence("given-states.txt", "stale(snapshot, error HTTP 500); ok(snapshot)")
        evidence("then-decisions.txt", "stale: \(stale)\nok: \(ok)")
        XCTAssertTrue(ok)
        XCTAssertFalse(stale, "the snapshot is from an earlier read, not through this login")
    }
}
