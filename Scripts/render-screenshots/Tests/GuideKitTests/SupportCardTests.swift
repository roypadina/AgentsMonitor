import XCTest
@testable import render

final class SupportCardTests: XCTestCase {
    /// The card's title leads with alerts sent when there are any, singular for one; otherwise usage checks.
    func test_headline() {
        XCTAssertEqual(SupportPromptView.headline(usageChecks: 2_500, alertsSent: 0, since: nil), "2,500 usage checks")
        XCTAssertEqual(SupportPromptView.headline(usageChecks: 2_500, alertsSent: 1, since: nil), "1 alert sent")
        XCTAssertEqual(SupportPromptView.headline(usageChecks: 2_500, alertsSent: 12, since: nil), "12 alerts sent")
        XCTAssertTrue(SupportPromptView.headline(usageChecks: 1, alertsSent: 3, since: Date(timeIntervalSince1970: 0)).hasPrefix("3 alerts sent since "))
    }

    /// The quiet hour after an alert survives a relaunch: the time is saved, not held in memory. A throwaway suite, never
    /// the app's defaults.
    @MainActor func test_lastAlertSurvivesRelaunch() throws {
        let suite = "test.agentsmonitor.lastAlert.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(SupportPrompt.lastAlert(in: d), .distantPast)
        let at = Date(timeIntervalSince1970: 1_000_000)
        SupportPrompt.noteAlert(at, in: d)
        XCTAssertEqual(SupportPrompt.lastAlert(in: try XCTUnwrap(UserDefaults(suiteName: suite))), at)  // a fresh instance, as after a relaunch
    }
}
