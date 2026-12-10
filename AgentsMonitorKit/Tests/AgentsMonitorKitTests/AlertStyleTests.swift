import XCTest
@testable import AgentsMonitorKit

/// Pure encode/decode on `Settings`: never AppStore.shared, never save(), no network.
final class AlertStyleTests: XCTestCase {
    private func decode(_ json: String) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    }

    // The style names and defaults live in the app (render tests: ToastStyleTests); the Kit keeps raw strings.
    func testLevelMapsToCase() {
        XCTAssertEqual(AlertCase(.warning), .warning)
        XCTAssertEqual(AlertCase(.none), .warning)
        XCTAssertEqual(AlertCase(.critical), .critical)
    }

    func testMissingKeyIsEmpty() throws {
        let old = """
        {"pollSeconds":300,"thresholds":{"warning":70,"critical":90},"ntfyServer":"https://ntfy.example",
         "ntfyDefaultTopic":"my-topic","showPercentInMenuBar":false,"toastEnabled":false,"soundEnabled":false}
        """
        for s in [try decode("{}"), try decode(old)] {
            XCTAssertEqual(s.alertStyles, [:])
        }
    }

    func testAlertStylesDropUnknownCases() throws {
        let s = try decode(#"{"alertStyles":{"warning":"island","critical":"classic","bogus":"capsule"}}"#)
        XCTAssertEqual(s.alertStyles, ["warning": "island", "critical": "classic"])  // the app maps "classic" to the default
    }

    func testWrongTypeKeepsTheOtherSettings() throws {
        for json in [#"{"alertStyles":"island","ntfyDefaultTopic":"t","alertStyles2":1}"#,
                     #"{"alertStyles":{"warning":5},"ntfyDefaultTopic":"t"}"#] {
            let s = try decode(json)
            XCTAssertEqual(s.alertStyles, [:], json)
            XCTAssertEqual(s.ntfyDefaultTopic, "t", json)
        }
    }

    func testRoundTripWritesAnObject() throws {
        var s = Settings()
        s.alertStyles["critical"] = "island"
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: data), s)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(object?["alertStyles"] as? [String: String], ["critical": "island"])
    }

    /// "Alerts in a group": an older blob has no key → Click to expand; Always expanded survives a save.
    func testGroupAlwaysExpanded() throws {
        XCTAssertFalse(try decode("{}").groupAlwaysExpanded)
        XCTAssertFalse(try decode(#"{"toastEnabled":false}"#).groupAlwaysExpanded)
        var s = Settings()
        s.groupAlwaysExpanded = true
        let back = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s))
        XCTAssertTrue(back.groupAlwaysExpanded)
    }
}
