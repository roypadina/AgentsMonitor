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
}
