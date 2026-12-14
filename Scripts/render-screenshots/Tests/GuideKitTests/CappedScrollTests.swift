import XCTest
import SwiftUI
import AgentsMonitorKit
@testable import render

/// The popover's scroll area must size to its rows whatever height it is offered: 1.22.1 measured 0 pt under a zero-height
/// proposal (a MenuBarExtra window's first layout) and opened empty, header and footer only.
@MainActor
final class CappedScrollTests: XCTestCase {
    private func height(rows: Int, cap: CGFloat, proposal: CGFloat) -> CGFloat {
        let view = CappedScroll(maxHeight: cap) { VStack(spacing: 0) { ForEach(0..<rows, id: \.self) { _ in Color.clear.frame(height: 30) } } }
        return NSHostingController(rootView: view.frame(width: 400)).sizeThatFits(in: CGSize(width: 400, height: proposal)).height
    }

    func test_sizesToItsRowsWhateverItIsOffered() {
        for proposal in [0, 1, 120, 10_000] as [CGFloat] {
            XCTAssertEqual(height(rows: 12, cap: 700, proposal: proposal), 360, "proposal \(proposal)")
        }
    }

    func test_tallerThanTheCapScrolls() {
        XCTAssertEqual(height(rows: 40, cap: 700, proposal: 0), 700)
        XCTAssertEqual(height(rows: 40, cap: 700, proposal: 10_000), 700)
    }

    func test_thePopoverNeverOpensEmpty() {
        let store = AppStore.shared
        let account = Account(name: "Work", kind: .local(configDirPath: "/tmp/cs-test"), provider: .claude)
        store.accounts = [account]
        store.states[account.id] = .ok(UsageSnapshot(limits: [LimitInfo(kind: "session", group: nil, percent: 10, severity: .normal,
                                                                       resetsAt: nil, modelDisplayName: nil, isActive: true)], spend: nil))
        let host = NSHostingController(rootView: PopoverView())
        let zero = host.sizeThatFits(in: CGSize(width: 500, height: 0)).height
        XCTAssertEqual(zero, host.view.fittingSize.height, accuracy: 1, "a zero-height proposal must not drop the cards")
        XCTAssertGreaterThan(zero, 80)
    }

    /// The wide grey legacy bar (mouse attached, or "Show scroll bars: Always") must never show in the popover: the scroller
    /// is the thin overlay one whatever the system setting says.
    func test_scrollerIsTheOverlayStyle() throws {
        let view = CappedScroll(maxHeight: 200) { VStack(spacing: 0) { ForEach(0..<30, id: \.self) { _ in Color.clear.frame(height: 30) } } }
        let host = NSHostingView(rootView: view.frame(width: 400))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = CGRect(x: 0, y: 0, width: 400, height: 200)
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        func find(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(find).first }
        let scroll = try XCTUnwrap(find(host))
        XCTAssertEqual(scroll.scrollerStyle, .overlay)
        XCTAssertTrue(scroll.autohidesScrollers)
        XCTAssertEqual(scroll.verticalScroller?.controlSize, .small)
        // The system flipping to the legacy style (a mouse plugged in) puts it back to overlay.
        scroll.scrollerStyle = .legacy
        NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        XCTAssertEqual(scroll.scrollerStyle, .overlay)
    }

    /// API key cards follow the account cards: one open at a time unless Settings › Appearance says otherwise.
    func test_keyCardsOpenOneAtATime() {
        let keys = OpenKeys.shared, store = AppStore.shared
        let saved = store.settings.look.expandOne
        defer { store.settings.look.expandOne = saved; keys.ids = [] }
        store.settings.look.expandOne = true
        keys.ids = []
        keys.toggle("a"); keys.toggle("b")
        XCTAssertEqual(keys.ids, ["b"])
        keys.toggle("b")
        XCTAssertTrue(keys.ids.isEmpty)
        store.settings.look.expandOne = false
        keys.toggle("a"); keys.toggle("b")
        XCTAssertEqual(keys.ids, ["a", "b"])
    }
}
