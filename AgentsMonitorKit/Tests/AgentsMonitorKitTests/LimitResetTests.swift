import XCTest
@testable import AgentsMonitorKit

/// claude.ai "Limit resets" (`cedar_ember` with `?cedar_ember=1`), recorded 2026-12-14 and stripped of account data.
final class LimitResetTests: XCTestCase {
    func testRecordedReplyKeepsOnlyGrantsWithResetsLeft() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "usage_limit_resets", withExtension: "json", subdirectory: "Fixtures"))
        let snapshot = try UsageSnapshot.decode(Data(contentsOf: url))
        XCTAssertEqual(snapshot.resets.count, 1)
        let reset = try XCTUnwrap(snapshot.resets.first)
        XCTAssertEqual(reset.id, "launch-2610-fable-6mo")
        XCTAssertEqual(reset.left, 1)
        XCTAssertTrue(reset.usableNow)
        XCTAssertEqual(reset.expiresAt, ISO8601DateFormatter().date(from: "2027-03-09T07:59:00Z"))
        XCTAssertFalse(snapshot.limits.isEmpty, "usage windows still decode next to the resets block")
    }

    func testPausedGrantIsNotUsableAndSoonestExpiryComesFirst() {
        let resets = parseResets(["grants": [
            ["id": "late", "resets_left": 1, "usable_now": true, "ends_at": "2027-06-01T00:00:00+00:00"],
            ["id": "paused", "resets_left": 2, "usable_now": true, "paused": true, "ends_at": "2027-01-01T00:00:00+00:00"],
        ]])
        XCTAssertEqual(resets.map(\.id), ["paused", "late"])
        XCTAssertFalse(resets[0].usableNow)
        XCTAssertEqual(resets[0].label, "Limit reset")
    }

    func testMissingOrMalformedBlockIsEmptyNotAnError() throws {
        XCTAssertEqual(parseResets(nil), [])
        XCTAssertEqual(parseResets(NSNull()), [])
        XCTAssertEqual(parseResets(["grants": [["id": 3, "resets_left": "x"]]]), [])
        let snapshot = try UsageSnapshot.decode(Data(#"{"five_hour":{"utilization":10,"resets_at":null},"cedar_ember":"weird"}"#.utf8))
        XCTAssertEqual(snapshot.resets, [])
    }
}
