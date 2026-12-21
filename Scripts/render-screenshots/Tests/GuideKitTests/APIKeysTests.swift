import XCTest
import SwiftUI
import AgentsMonitorKit
@testable import render

/// Settings › API Keys: select all / none per column.
@MainActor
final class APIKeysTests: XCTestCase {
    private func makeStore() -> AppStore {
        let store = AppStore()
        store.openRouterKeys = [("a", "dev-a", Placement.more), ("b", "dev-b", .hidden), ("c", "prod-c", .menuBar)].map {
            OpenRouterKeyConfig(id: $0.0, source: .pasted, placement: $0.2, lastName: $0.1, lastLabel: nil)
        }
        let key = AnthropicKeySpend(id: "apikey_d", name: "dev-d", hint: nil, actualUSD: 1, estimatedUSD: 0, active: true, daily: [])
        store.anthropicSpend = .ok(AnthropicSpendSnapshot(keys: [key], costThrough: Date(), usageThrough: nil, fetchedAt: Date(), daily: []))
        return store
    }

    private func placements(_ store: AppStore) -> [String: Placement] {
        Dictionary(uniqueKeysWithValues: APIKeyRow.all(store).map { ($0.name, $0.placement) })
    }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    /// Offscreen: the window is never ordered in.
    private func host(_ view: some View, _ size: CGSize) -> (NSView, NSWindow) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<3 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        return (host, window)
    }

    func test_listedFollowsProviderAndFilter() {
        let all = APIKeyRow.all(makeStore())
        XCTAssertEqual(APIKeyRow.listed(all, scope: nil, filter: " DEV ").map(\.name), ["dev-a", "dev-b", "dev-d"])
        XCTAssertEqual(APIKeyRow.listed(all, scope: .openRouter, filter: "dev").map(\.name), ["dev-a", "dev-b"])
        XCTAssertEqual(APIKeyRow.listed(all, scope: .anthropic, filter: "").map(\.name), ["dev-d"])
    }

    /// A click sets every source of the box (SwiftUI's `Toggle(sources:)`). Offscreen windows get no clicks, so the sources are set here.
    func test_allBoxesChangeOnlyListedKeys() {
        let store = makeStore()
        func click(_ index: Int) {
            let rows = APIKeyRow.listed(APIKeyRow.all(store), scope: nil, filter: "dev")
            for source in AllKeysBar(rows: rows, store: store).boxes[index].sources { source.wrappedValue = true }
        }
        click(2)  // Collapsed: on for the listed keys that show; a hidden key stays hidden
        XCTAssertEqual(placements(store), ["dev-a": .popover, "dev-b": .hidden, "prod-c": .menuBar, "dev-d": .popover])
        click(0)  // Show: mixed → all on
        XCTAssertEqual(placements(store), ["dev-a": .popover, "dev-b": .more, "prod-c": .menuBar, "dev-d": .popover])
        click(0)  // all on → all off
        XCTAssertEqual(placements(store), ["dev-a": .hidden, "dev-b": .hidden, "prod-c": .menuBar, "dev-d": .hidden])
        click(1)  // In Total: all on → all off
        XCTAssertEqual(APIKeyRow.all(store).filter(\.counted).map(\.name), ["prod-c"])
    }

    func test_allBoxesAreMixedWhenSomeKeysAreOn() {
        let rows = APIKeyRow.all(makeStore())  // two show, one hidden, one collapsed-on; all counted
        XCTAssertEqual(AllKeysBar(rows: rows).boxes.map { $0.sources.map(\.wrappedValue) }, [[false, true], [true, true], [false, true]])
        XCTAssertEqual(AllKeysBar(rows: []).boxes.map { $0.sources.map(\.wrappedValue) }, [[false, false], [false, false], [false, false]])
    }

    func test_tableFitsThePaneWidth() throws {
        let store = AppStore.shared, saved = store.openRouterKeys
        defer { store.openRouterKeys = saved }
        store.openRouterKeys = (0..<40).map {
            OpenRouterKeyConfig(id: "k\($0)", source: .pasted, placement: .more, lastName: "a rather long key name \($0)", lastLabel: "sk-or-v1-abc...\($0)ab")
        }
        let (view, window) = host(APIKeysTab().frame(width: SettingsWindow.paneWidth, height: 690), CGSize(width: SettingsWindow.paneWidth, height: 690))
        let table = try XCTUnwrap(views(NSTableView.self, in: view).first { $0.numberOfColumns == 6 })
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        // Always-visible scroll bars take their width from the rows.
        XCTAssertLessThanOrEqual(table.frame.width, scroll.frame.width - NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy))
        withExtendedLifetime(window) {}
    }
}
