import XCTest
import SwiftUI
import AgentsMonitorKit
@testable import render

@MainActor
final class ToastStyleTests: XCTestCase {
    func test_offsetsAndPanelSizes() {
        XCTAssertEqual(PopupStyle.meter.panelSize(), CGSize(width: 360, height: 132))
        XCTAssertEqual(PopupStyle.hairline.panelSize(), CGSize(width: 360, height: 96))
        XCTAssertEqual(PopupStyle.capsule.panelSize(), CGSize(width: 416, height: 116))
        XCTAssertEqual(PopupStyle.island.panelSize(), CGSize(width: 416, height: 112))
        for style in PopupStyle.allCases {
            XCTAssertEqual(style.collapsed?.width ?? style.expanded.width, style.expanded.width, style.rawValue)
        }
    }

    private func alert(_ level: AlertLevel, _ n: Int, gauge: Bool = true) -> (id: String, alert: AgentsMonitorKit.Alert) {
        ("\(n)", .init(accountId: UUID(), accountName: "a", key: "k\(n)", title: "Alert \(n)", body: "85% used", level: level,
                       gauge: gauge ? AlertGauge(percent: 85, threshold: 80, resetsAt: Date(timeIntervalSinceNow: 3_600)) : nil))
    }

    private func height(_ view: some View) -> CGFloat { NSHostingView(rootView: view).fittingSize.height }

    /// One alert keeps its own panel in its style; two or more are the block. Under the pointer nothing swaps.
    func test_singleAloneBlockAtTwo() {
        let (a, b) = (UUID(), UUID())
        XCTAssertNil(ToastPanel.target([], current: nil, held: false))
        XCTAssertEqual(ToastPanel.target([a], current: nil, held: false), .single(a))
        XCTAssertEqual(ToastPanel.target([a, b], current: .single(a), held: false), .block)
        XCTAssertEqual(ToastPanel.target([a, b], current: .single(a), held: true), .single(a), "held: no swap under the pointer")
        XCTAssertEqual(ToastPanel.target([b], current: .block, held: true), .block)
        XCTAssertEqual(ToastPanel.target([b], current: .block, held: false), .single(b))
        XCTAssertEqual(ToastPanel.target([b], current: .single(a), held: true), .single(b), "the held one is gone")
        XCTAssertNil(ToastPanel.target([], current: .block, held: true))
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 875)
        for style in PopupStyle.allCases {
            let f = ToastPanel.singleFrame(style, visible: visible, menuBarBottom: 875)
            XCTAssertEqual(f.size, style.panelSize(), style.rawValue)
            XCTAssertEqual(f.maxX, visible.maxX - 12 + style.inset, style.rawValue)
        }
    }

    /// Newest first, at most 5 rows, the rest under "+N more"; the header counts every alert.
    func test_blockRowsCapAndOverflow() {
        let state = PopupGroupState()
        let seven = (0..<7).map { alert(.warning, $0) }
        let group = ToastGroup(alerts: seven, state: state)
        XCTAssertEqual(group.rows.map(\.id), ["6", "5", "4", "3", "2", "1", "0"])
        XCTAssertEqual(group.title, "7 alerts")
        XCTAssertEqual(PopupGroupLayout.shown(7, room: .greatestFiniteMagnitude) { _ in 0 }, 5)
        XCTAssertEqual(PopupGroupLayout.shown(2, room: .greatestFiniteMagnitude) { _ in 0 }, 2)
        // Closed rows: the header, then a hairline and a row each; "+2 more" adds a hairline and its line.
        let five = height(ToastGroup(alerts: Array(seven.prefix(5)), state: state))
        XCTAssertEqual(five, PopupGroupLayout.header + 5 * (PopupGroupLayout.row + 1))
        XCTAssertEqual(height(group), five + 1 + PopupGroupLayout.more)
        XCTAssertEqual(ToastGroup(alerts: [alert(.warning, 0), alert(.critical, 1)], state: state).level, .critical)
    }

    /// A click opens a row in place and closes the open one; a click on the open one closes it; Always expanded opens all.
    func test_accordionExpandCollapse() {
        let state = PopupGroupState()
        var changes = 0
        state.onChange = { changes += 1 }
        let group = ToastGroup(alerts: [alert(.warning, 0), alert(.warning, 1, gauge: false)], state: state)
        let closed = height(group)
        let rows = group.rows  // newest first: "1", "0"
        state.toggle(rows[0])
        XCTAssertEqual(group.rows.map(state.isOpen), [true, false])
        XCTAssertGreaterThan(height(group), closed, "the open row grows the block")
        state.toggle(rows[1])
        XCTAssertEqual(group.rows.map(state.isOpen), [false, true])
        state.toggle(rows[1])
        XCTAssertEqual(group.rows.map(state.isOpen), [false, false])
        XCTAssertEqual(height(group), closed)
        state.always = true
        XCTAssertEqual(group.rows.map(state.isOpen), [true, true])
        XCTAssertEqual(changes, 4)
    }

    /// A critical row starts open; its own click closes and reopens it, outside the accordion (opening another row
    /// leaves it as it is).
    func test_criticalRowStartsExpanded() {
        let state = PopupGroupState()
        let group = ToastGroup(alerts: [alert(.critical, 0), alert(.warning, 1)], state: state)
        let rows = group.rows  // newest first: warning "1", critical "0"
        XCTAssertEqual(rows.map(\.urgent), [false, true])
        XCTAssertEqual(rows.map(state.isOpen), [false, true])
        XCTAssertGreaterThan(height(group), PopupGroupLayout.header + 2 * (PopupGroupLayout.row + 1))
        state.toggle(rows[0])
        XCTAssertEqual(rows.map(state.isOpen), [true, true])
        state.toggle(rows[1])
        XCTAssertEqual(rows.map(state.isOpen), [true, false])
        state.toggle(rows[1])
        XCTAssertTrue(state.isOpen(rows[1]))
    }

    /// The block never leaves the visible frame: on a short screen rows fold into "+N more" (at least one shown) and the
    /// frame keeps its top edge under the menu bar, capped to the screen.
    func test_blockFitsTheVisibleFrame() {
        let state = PopupGroupState()
        state.always = true
        let alerts = (0..<7).map { alert(.critical, $0) }
        for visibleHeight: CGFloat in [900, 400, 200] {
            let visible = NSRect(x: 0, y: 0, width: 1440, height: visibleHeight)
            let room = visibleHeight - 24
            let heights = (1...5).map { height(ToastGroup(alerts: alerts, state: state, shown: $0)) }
            let n = PopupGroupLayout.shown(alerts.count, room: room) { heights[$0 - 1] }
            XCTAssertTrue(n == 1 || heights[n - 1] <= room, "\(visibleHeight): \(n) rows, \(heights[n - 1])")
            let f = PopupGroupLayout.frame(height: heights[n - 1], in: visible, margin: 12)
            XCTAssertEqual(f.maxY, visible.maxY - 12)
            XCTAssertGreaterThanOrEqual(f.minY, visible.minY + 12)
            XCTAssertEqual(f.maxX, visible.maxX - 12)
        }
        XCTAssertEqual(PopupGroupLayout.frame(height: 5_000, in: NSRect(x: 0, y: 0, width: 800, height: 600), margin: 12).height, 576)
    }

    /// "Dismiss All" runs every row's ✕ (also the rows behind "+N more") except a disabled one; each row's ✕ reports its id.
    func test_dismissAllRunsEveryEnabledClose() {
        var closed: [String] = []
        func row(_ id: String, disabled: Bool = false) -> PopupGroupRow {
            PopupGroupRow(id: id, content: PopupContent(title: id, meta: "", word: "w", symbol: "bell", level: .warning),
                          close: PopupClose(disabled: disabled) { closed.append(id) })
        }
        PopupGroupView.dismissAll([row("a"), row("b", disabled: true), PopupGroupRow(id: "n", content: row("n").content), row("c")])
        XCTAssertEqual(closed, ["a", "c"])
        closed = []
        let seven = (0..<7).map { alert(.warning, $0) }
        let group = ToastGroup(alerts: seven, state: PopupGroupState(), onDismiss: { closed.append($0) })
        PopupGroupView.dismissAll(group.rows)
        XCTAssertEqual(closed, ["6", "5", "4", "3", "2", "1", "0"])
    }

    /// The ✕ and "Dismiss All" render offscreen (row heights are pinned by test_blockRowsCapAndOverflow); RENDER_DIR=<dir> also saves the PNGs.
    func test_renderDismissControls() throws {
        let alerts = [alert(.warning, 0), alert(.critical, 1), alert(.warning, 2, gauge: false)]
        let group = ToastGroup(alerts: alerts, state: PopupGroupState())
        for dark in [false, true] {
            let renderer = ImageRenderer(content: group.padding(16).environment(\.colorScheme, dark ? .dark : .light))
            let image = try XCTUnwrap(renderer.nsImage)
            if let base = ProcessInfo.processInfo.environment["RENDER_DIR"],
               let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
                try png.write(to: URL(fileURLWithPath: base).appendingPathComponent("dismiss-controls-\(dark ? "dark" : "light").png"))
            }
        }
    }

    /// A pop-up with actions: the panel grows by the action row; actions keep their names (VoiceOver action names) and run.
    func test_actionsGrowThePanel() {
        XCTAssertEqual(PopupStyle.capsule.panelSize(actions: true).height, 116 + PopupView.actionRowHeight)
        XCTAssertEqual(PopupStyle.hairline.panelSize(actions: true).height, 96 + PopupView.actionRowHeight)
        var content = PopupContent(title: "t", meta: "m", word: "Warning", symbol: "bell", level: .warning)
        var tapped = ""
        content.actions = [PopupAction(title: "Snooze") { tapped = "Snooze" }, PopupAction(title: "Open", prominent: true) { tapped = "Open" }]
        XCTAssertEqual(content.actions.map(\.id), ["Snooze", "Open"])
        content.actions[1].perform()
        XCTAssertEqual(tapped, "Open")
        let view = PopupView(content: content, style: .capsule, forceExpanded: true).inPanel()
        XCTAssertNotNil(ImageRenderer(content: view).nsImage)  // lays out with the action row
    }

    /// The one resolver: a Meter with no numbers falls back to the level's base style; a gauge keeps the Meter.
    func test_meterFallsBackWithoutNumbers() {
        func alert(_ level: AlertLevel, gauge: AlertGauge? = nil) -> AgentsMonitorKit.Alert {
            .init(accountId: UUID(), accountName: "a", key: "k", title: "t", body: "b", level: level, gauge: gauge)
        }
        XCTAssertEqual(alert(.warning).style(.meter), .capsule)
        XCTAssertEqual(alert(.critical).style(.meter), .hairline)
        XCTAssertEqual(alert(.critical).style(.island), .island)
        XCTAssertEqual(alert(.warning, gauge: AlertGauge(percent: 85, threshold: 80, resetsAt: nil)).style(.meter), .meter)
        XCTAssertEqual(ToastContent(alert: alert(.critical)).resolved, .hairline)
    }

    // Pure Settings values: never AppStore.shared, never save().
    func test_defaultLadderAndResolver() throws {
        XCTAssertEqual(AlertCase.allCases.map(\.defaultStyle), [.meter, .meter])
        XCTAssertEqual(AlertCase.allCases.map(AgentsMonitorKit.Settings().alertStyle(for:)), [.meter, .meter])
        let s = try JSONDecoder().decode(AgentsMonitorKit.Settings.self, from: Data(#"{"alertStyles":{"warning":"island","critical":"classic"}}"#.utf8))
        XCTAssertEqual(s.alertStyle(for: .warning), .island)
        XCTAssertEqual(s.alertStyle(for: .critical), .meter)  // unknown style → the default
        var t = AgentsMonitorKit.Settings()
        t.setAlertStyle(.island, for: .critical)
        XCTAssertEqual(t.alertStyles, ["critical": "island"])
    }

    /// Every text token of every theme reaches 4.5:1 (WCAG AA) on the surface it is drawn on, light and dark.
    /// A new theme in `PopupTheme.all` is checked here with no test edit.
    func test_everyThemeTextContrast() {
        func env(_ scheme: ColorScheme) -> EnvironmentValues { var e = EnvironmentValues(); e.colorScheme = scheme; return e }
        func rgb(_ c: Color, _ e: EnvironmentValues, over bg: [Double]? = nil) -> [Double] {
            let r = c.resolve(in: e)
            let fg = [Double(r.red), Double(r.green), Double(r.blue)], a = Double(r.opacity)
            guard let bg else { return fg }
            return zip(fg, bg).map { a * $0 + (1 - a) * $1 }
        }
        func luminance(_ c: [Double]) -> Double {
            let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        func ratio(_ a: [Double], _ b: [Double]) -> Double {
            let (x, y) = (luminance(a), luminance(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        let dark = env(.dark)
        for theme in PopupTheme.all {
            XCTAssertNotEqual(rgb(theme.critical, env(.light)), rgb(theme.critical, dark), "\(theme.id): resolve ignores colorScheme")
            for e in [env(.light), dark] {
                let mode = "\(theme.id) \(e.colorScheme)"
                for (surfaceName, surface) in [("backdrop", theme.backdrop), ("opaque", theme.opaqueSurface)] {
                    let bg = rgb(surface, e)
                    for (name, ink) in [("ink", theme.ink), ("secondaryInk", theme.secondaryInk),
                                        ("warning", theme.warning), ("critical", theme.critical)] {
                        let r = ratio(rgb(ink, e, over: bg), bg)
                        XCTAssertGreaterThanOrEqual(r, 4.5, "\(mode) \(name) on \(surfaceName): \(r)")
                    }
                }
                for level in PopupLevel.allCases {
                    let signal = rgb(theme.signal(level), e)
                    let r = ratio(rgb(theme.onSignal, e, over: signal), signal)
                    XCTAssertGreaterThanOrEqual(r, 4.5, "\(mode) onSignal on \(level): \(r)")
                }
            }
            // Always-dark shapes (Island): their inks and the dark-resolved hues on darkSurface.
            let bg = rgb(theme.darkSurface, dark)
            for (name, ink) in [("darkInk", theme.darkInk), ("darkSecondaryInk", theme.darkSecondaryInk),
                                ("warning", theme.warning), ("critical", theme.critical)] {
                let r = ratio(rgb(ink, dark, over: bg), bg)
                XCTAssertGreaterThanOrEqual(r, 4.5, "\(theme.id) \(name) on darkSurface: \(r)")
            }
        }
    }
}
