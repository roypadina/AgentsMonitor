import XCTest
import AgentsMonitorKit
@testable import render

final class ResetCaptionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func limit(resetsIn: TimeInterval?) -> LimitInfo {
        LimitInfo(kind: "session", group: nil, percent: 50, severity: .normal,
                  resetsAt: resetsIn.map { now.addingTimeInterval($0) }, modelDisplayName: nil, isActive: true, windowSeconds: nil)
    }

    func test_sessionSlotIsACountdown() {
        XCTAssertEqual(resetCaption(limit(resetsIn: 2 * 3600 + 14 * 60 + 5), slot: 0, now: now), "2h 14m")
        XCTAssertEqual(resetCaption(limit(resetsIn: 12 * 60 + 5), slot: 0, now: now), "12m")
    }

    func test_weekSlotsAreDayAndTime() {
        let at = now.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(resetCaption(limit(resetsIn: 3 * 86_400), slot: 1, now: now), clockTime(at))
        XCTAssertEqual(resetCaption(limit(resetsIn: 3 * 86_400), slot: 2, now: now), clockTime(at))
    }

    func test_nothingWhenUnknownOrPast() {
        XCTAssertNil(resetCaption(nil, slot: 0, now: now))
        XCTAssertNil(resetCaption(limit(resetsIn: nil), slot: 1, now: now))
        XCTAssertNil(resetCaption(limit(resetsIn: -60), slot: 0, now: now))
    }
}
