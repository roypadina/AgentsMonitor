import XCTest
import AgentsMonitorKit
@testable import render

@MainActor
final class ToastStyleTests: XCTestCase {
    func test_offsetsAndPanelSizes() {
        XCTAssertEqual(ToastPanel.offsets([40, 96, 36], gap: 8), [0, 48, 152])
        XCTAssertEqual(AlertStyle.hairline.panelSize, CGSize(width: 360, height: 96))
        XCTAssertEqual(AlertStyle.capsule.panelSize, CGSize(width: 416, height: 116))
        XCTAssertEqual(AlertStyle.island.panelSize, CGSize(width: 416, height: 112))
        for style in AlertStyle.allCases {
            XCTAssertEqual(style.collapsed?.width ?? style.expanded.width, style.expanded.width, style.rawValue)
        }
    }
}
