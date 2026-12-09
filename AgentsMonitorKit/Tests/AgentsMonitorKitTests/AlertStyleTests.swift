import XCTest
@testable import AgentsMonitorKit

/// Pure encode/decode on `Settings`: never AppStore.shared, never save(), no network.
final class AlertStyleTests: XCTestCase {
    private func decode(_ json: String) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    }

    func testLevelMapsToCaseAndDefaultLadder() {
        XCTAssertEqual(AlertCase(.warning), .warning)
        XCTAssertEqual(AlertCase(.none), .warning)
        XCTAssertEqual(AlertCase(.critical), .critical)
        XCTAssertEqual(AlertCase.warning.defaultStyle, .capsule)
        XCTAssertEqual(AlertCase.critical.defaultStyle, .hairline)
    }

    func testMissingKeyUsesTheLadder() throws {
        let old = """
        {"pollSeconds":300,"thresholds":{"warning":70,"critical":90},"ntfyServer":"https://ntfy.example",
         "ntfyDefaultTopic":"my-topic","showPercentInMenuBar":false,"toastEnabled":false,"soundEnabled":false}
        """
        for s in [try decode("{}"), try decode(old)] {
            XCTAssertEqual(AlertCase.allCases.map(s.alertStyle(for:)), [.capsule, .hairline])
        }
    }

    func testAlertStylesDropUnknownEntries() throws {
        let s = try decode(#"{"alertStyles":{"warning":"island","critical":"classic","bogus":"capsule"}}"#)
        XCTAssertEqual(s.alertStyle(for: .warning), .island)
        XCTAssertEqual(s.alertStyle(for: .critical), .hairline)
        XCTAssertEqual(s.alertStyles, ["warning": "island"])
    }

    func testWrongTypeKeepsTheOtherSettings() throws {
        for json in [#"{"alertStyles":"island","ntfyDefaultTopic":"t","alertStyles2":1}"#,
                     #"{"alertStyles":{"warning":5},"ntfyDefaultTopic":"t"}"#] {
            let s = try decode(json)
            XCTAssertEqual(AlertCase.allCases.map(s.alertStyle(for:)), [.capsule, .hairline], json)
            XCTAssertEqual(s.ntfyDefaultTopic, "t", json)
        }
    }

    func testRoundTripWritesAnObject() throws {
        var s = Settings()
        s.setAlertStyle(.island, for: .critical)
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: data), s)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(object?["alertStyles"] as? [String: String], ["critical": "island"])
    }
}
