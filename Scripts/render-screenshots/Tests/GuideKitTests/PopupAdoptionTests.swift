import AppKit
import XCTest
@testable import render
import AgentsMonitorKit

@MainActor
final class PopupAdoptionTests: XCTestCase {
    func testSnoozeReturnsAndThenDropsBelowThreshold() async throws {
        let store = AppStore.shared
        let saved = (store.accounts, store.states, store.settings)
        let present = ToastPanel.present
        ToastPanel.present = { _ in }
        defer {
            (store.accounts, store.states, store.settings) = saved
            ToastPanel.present = present
        }
        let account = Account(name: "Sample", kind: .local(configDirPath: "/fixture"), provider: .codex)
        let reset = Date(timeIntervalSinceNow: 600)
        func usage(_ percent: Int) -> AccountState {
            .ok(UsageSnapshot(limits: [LimitInfo(kind: "session", group: nil, percent: percent, severity: .normal,
                                                resetsAt: reset, modelDisplayName: nil, isActive: true)], spend: nil))
        }
        store.accounts = [account]
        store.settings = AgentsMonitorKit.Settings()
        store.states = [account.id: usage(85)]
        let alert = AgentsMonitorKit.Alert(accountId: account.id, accountName: account.name, key: "session|",
                                           title: "Sample — Session", body: "85% used", level: .warning,
                                           gauge: AlertGauge(percent: 85, threshold: 80, resetsAt: reset))

        let id = ToastPanel.show(alert, style: .meter, sound: false)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertNotNil(ToastPanel.panel)
        ToastPanel.snooze(id, for: 0.03)
        XCTAssertNil(ToastPanel.panel)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNotNil(ToastPanel.panel)
        let resumedID = try XCTUnwrap(ToastPanel.currentAlertIDs.first)
        ToastPanel.snooze(resumedID, for: 0.03)
        store.states[account.id] = usage(65)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(ToastPanel.panel)
        store.states[account.id] = usage(85)
        XCTAssertNil(store.currentAlert(for: alert, since: Date(), now: reset.addingTimeInterval(1)))
    }

    func testDragAnchorsSingleToBlockRelayout() async throws {
        let present = ToastPanel.present
        ToastPanel.present = { _ in }
        defer { ToastPanel.present = present }
        let sample = AgentsMonitorKit.Alert(accountId: UUID(), accountName: "Sample", key: "session|",
                                           title: "Sample — Session", body: "88% used", level: .warning)
        let first = ToastPanel.show(sample, style: .island, sound: false)
        try await Task.sleep(for: .milliseconds(400))
        let panel = try XCTUnwrap(ToastPanel.panel)
        XCTAssertFalse(panel.isVisible)
        let before = panel.frame
        try drag(panel)
        XCTAssertNotEqual(panel.frame.origin, before.origin)
        let expected = NSPoint(x: panel.frame.minX + PopupStyle.island.inset, y: panel.frame.maxY)
        let second = ToastPanel.show(sample, style: .hairline, sound: false)
        try await Task.sleep(for: .milliseconds(340))
        XCTAssertEqual(panel.frame.minX, expected.x, accuracy: 0.5)
        XCTAssertEqual(panel.frame.maxY, expected.y, accuracy: 0.5)
        ToastPanel.snooze(first, for: 0)
        ToastPanel.snooze(second, for: 0)
    }

    func testUpdatePopupMovesWithoutRunningItsActions() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        var acted = false
        let content = makeUpdateCard(name: GuideApp.name, icon: nil, version: "2.0", count: 2, automaticInstall: false,
                                     showWhatsNew: { acted = true }, openReleaseNotes: {}, snooze: { _ in acted = true })
        let panel = UpdateNoticePanel(content: content, theme: GuideApp.theme, visibleFrame: screen.visibleFrame,
                                      dismiss: { acted = true })
        defer { panel.hide() }
        let before = panel.frame
        try drag(panel)
        XCTAssertEqual(panel.frame.minX, before.minX - 52, accuracy: 0.5)
        XCTAssertEqual(panel.frame.maxY, before.maxY - 42, accuracy: 0.5)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(acted)
    }

    private func drag(_ panel: NSPanel) throws {
        let start = NSPoint(x: panel.frame.midX, y: panel.frame.maxY - 36)
        let end = NSPoint(x: start.x - 52, y: start.y - 42)
        for (index, step) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)].enumerated() {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: step.0, location: panel.convertPoint(fromScreen: step.1),
                                                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: panel.windowNumber, context: nil, eventNumber: index,
                                                        clickCount: 1, pressure: step.0 == .leftMouseUp ? 0 : 1))
            panel.sendEvent(event)
        }
    }
}
