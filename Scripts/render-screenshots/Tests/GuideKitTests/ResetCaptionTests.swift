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
        XCTAssertEqual(resetCaption(limit(resetsIn: 2 * 3600 + 14 * 60 + 5), slot: 0, look: Look(), now: now), "2h 14m")
        XCTAssertEqual(resetCaption(limit(resetsIn: 12 * 60 + 5), slot: 0, look: Look(), now: now), "12m")
    }

    func test_weekSlotsAreDayAndTime() {
        let at = now.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(resetCaption(limit(resetsIn: 3 * 86_400), slot: 1, look: Look(), now: now), clockTime(at))
        XCTAssertEqual(resetCaption(limit(resetsIn: 3 * 86_400), slot: 2, look: Look(), now: now), clockTime(at))
    }

    func test_notStartedWhenUnknownOrPast() {
        XCTAssertEqual(resetCaption(limit(resetsIn: nil), slot: 1, look: Look(), now: now), "not started")
        XCTAssertEqual(resetCaption(limit(resetsIn: -60), slot: 0, look: Look(), now: now), "not started")
    }

    func test_formatAndPrefixFollowTheLook() {
        let week = limit(resetsIn: 3 * 86_400 + 2 * 3600 + 30)
        let at = now.addingTimeInterval(3 * 86_400 + 2 * 3600 + 30)
        var look = Look()
        look.resetFormat = .relative
        XCTAssertEqual(resetCaption(week, slot: 1, look: look, now: now), "3d 2h")
        look.resetFormat = .both
        look.resetPrefix = .resets
        XCTAssertEqual(resetCaption(week, slot: 1, look: look, now: now), "resets 3d 2h · \(clockTime(at))")
        look.resetFormat = .clock
        look.resetPrefix = .arrow
        XCTAssertEqual(resetCaption(limit(resetsIn: 600), slot: 0, look: look, now: now), "↻ " + clockTime(now.addingTimeInterval(600)))
    }
}
