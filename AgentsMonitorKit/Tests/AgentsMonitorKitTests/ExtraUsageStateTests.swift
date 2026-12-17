import XCTest
import Foundation
@testable import AgentsMonitorKit

/// Extra usage that is switched on but has run out of credit must not read as plain "Off".
final class ExtraUsageStateTests: XCTestCase {
    private let fetchedAt = ISO8601DateFormatter().date(from: "2026-08-10T13:58:00Z")!

    func testOutOfCreditsKeepsTheReason() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "usage_extra_out_of_credits", withExtension: "json",
                                                  subdirectory: "Fixtures"))
        let spend = try XCTUnwrap(UsageSnapshot.decode(Data(contentsOf: url), fetchedAt: fetchedAt).spend)
        XCTAssertFalse(spend.enabled)
        XCTAssertFalse(spend.isAlertable)
        XCTAssertEqual(spend.disabledReason, "out_of_credits")
        XCTAssertEqual(spend.statusLabel, "Off · out of credits")
    }

    func testLabels() {
        func spend(enabled: Bool, reason: String?) -> SpendInfo {
            SpendInfo(usedMinor: 1_234, limitMinor: nil, exponent: 2, currency: "USD", percent: 0,
                      severity: .normal, enabled: enabled, disabledReason: reason)
        }
        XCTAssertEqual(spend(enabled: true, reason: nil).statusLabel, "$12.34")
        // A reason only means something while it is off.
        XCTAssertEqual(spend(enabled: true, reason: "out_of_credits").statusLabel, "$12.34")
        XCTAssertNil(spend(enabled: true, reason: "out_of_credits").disabledReason)
        XCTAssertEqual(spend(enabled: false, reason: nil).statusLabel, "Off")
        XCTAssertEqual(spend(enabled: false, reason: "some_new_reason").statusLabel, "Off")
    }

    func testOlderFixtureWithoutReasonStillDecodes() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "usage_with_spend", withExtension: "json",
                                                  subdirectory: "Fixtures"))
        let spend = try XCTUnwrap(UsageSnapshot.decode(Data(contentsOf: url), fetchedAt: fetchedAt).spend)
        XCTAssertNil(spend.disabledReason)
    }
}

/// The poll after a window resets comes soon after the reset, not a whole interval later.
final class NextPollDelayTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testNoResetUsesTheInterval() {
        XCTAssertEqual(AppStore.nextPollDelay(pollSeconds: 600, resets: [], now: now), 600)
        XCTAssertEqual(AppStore.nextPollDelay(pollSeconds: 600, resets: [now.addingTimeInterval(-60)], now: now), 600)
    }

    func testResetBeforeTheNextPollPullsItIn() {
        // Reset in 5 min: poll 15 s after it.
        XCTAssertEqual(AppStore.nextPollDelay(pollSeconds: 600, resets: [now.addingTimeInterval(300), now.addingTimeInterval(9_000)],
                                              now: now), 315)
    }

    func testNeverSoonerThanTheSharedCacheFloor() {
        // Reset in 80 s: a read before the 180 s cache floor would get the same old body back.
        XCTAssertEqual(AppStore.nextPollDelay(pollSeconds: 600, resets: [now.addingTimeInterval(80)], now: now), 185)
    }

    func testResetAfterTheNextPollChangesNothing() {
        XCTAssertEqual(AppStore.nextPollDelay(pollSeconds: 600, resets: [now.addingTimeInterval(3_600)], now: now), 600)
        XCTAssertEqual(AppStore.nextPollDelay(pollSeconds: 120, resets: [now.addingTimeInterval(80)], now: now), 120)
    }
}
