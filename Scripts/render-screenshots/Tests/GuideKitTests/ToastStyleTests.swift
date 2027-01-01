import XCTest
import SwiftUI
import AgentsMonitorKit
import PadinaDesignSystem
@testable import render

@MainActor
final class ToastStyleTests: XCTestCase {
    /// Every toast is as wide as the design system's notifications; only a Meter draws no transparent edge of its own.
    func test_offsetsAndPanelSizes() {
        for style in PopupStyle.allCases {
            XCTAssertEqual(style.panelSize.width - 2 * style.inset, PDNoticeStyle.width, style.rawValue)
            XCTAssertEqual(style.inset == 0, style == .meter, style.rawValue)
        }
    }

    private func alert(_ level: AlertLevel, _ n: Int, title: String? = nil, body: String = "85% used", gauge: Bool = true) -> (id: String, alert: AgentsMonitorKit.Alert) {
        ("\(n)", .init(accountId: UUID(), accountName: "a", key: "k\(n)", title: title ?? "Alert \(n)", body: body, level: level,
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
            let f = ToastPanel.singleFrame(style, size: style.panelSize, visible: visible)
            XCTAssertEqual(f.size, style.panelSize, style.rawValue)
            XCTAssertEqual(f.maxX, visible.maxX - 12 + style.inset, style.rawValue)
            XCTAssertEqual(f.maxY, visible.maxY - 12, style.rawValue)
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
        // Closed rows: the header, then a card each with a gap between; "+2 more" adds its line.
        let five = height(ToastGroup(alerts: Array(seven.prefix(5)), state: state))
        XCTAssertEqual(five, PopupGroupLayout.header + 5 * PopupGroupLayout.row + 4 * PopupGroupLayout.gap + PopupGroupLayout.inset)
        XCTAssertEqual(height(group), five + PopupGroupLayout.more)
        XCTAssertEqual(ToastGroup(alerts: [alert(.warning, 0), alert(.critical, 1)], state: state).level, .critical)
    }

    private static let long = "a.very.long.account.name.of.a.customer@subdomain.example.com — "


    /// A long title takes two lines in a closed row, and all of its lines in an open one.
    func test_longTitlesCanBeRead() {
        let row = PopupGroupLayout.row, one = height(ToastGroup(alerts: [alert(.warning, 0)], state: PopupGroupState()))
        func block(_ title: String, open: Bool) -> CGFloat {
            let state = PopupGroupState()
            state.always = open
            return height(ToastGroup(alerts: [alert(.warning, 0, title: title)], state: state)) - (one - row)
        }
        let two = block(Self.long + "Week", open: false)
        XCTAssertGreaterThan(two, row + 8, "a second line")
        XCTAssertEqual(block(Self.long + Self.long + Self.long + "Week", open: false), two, "closed: never more than two")
        XCTAssertGreaterThan(block(Self.long + Self.long + Self.long + "Week", open: true), block(Self.long + "Week", open: true) + 30, "open: all of it")
    }

    /// The arrow is there only when opening shows more: always with a bar (its scale and note), else for words that are cut.
    func test_arrowOnlyWhenThereIsMore() {
        func more(_ title: String, _ body: String, gauge: Bool = false) -> Bool {
            let view = ToastGroup(alerts: [alert(.warning, 0, title: title, body: body, gauge: gauge)], state: PopupGroupState())
            return PopupGroupLayout.hasMore(view.rows[0])
        }
        XCTAssertTrue(more("Claude — Week", "85% used", gauge: true))
        XCTAssertFalse(more("Claude — extra", "$4.10 used"), "on one line")
        XCTAssertFalse(more("a.long.name@example.com — extra usage started", "$4.10 just used · $212.40 this month"), "two lines hold it")
        XCTAssertTrue(more(Self.long + Self.long + "extra usage started", "$4.10 just used"))
        XCTAssertTrue(more("OpenRouter", String(repeating: "Far too many words for two lines. ", count: 8)))
    }

    func test_copyActionIsQuietAndOnlyAppearsWhenSupplied() async throws {
        let sample = alert(.warning, 0)
        var copied: [String] = [], announced: [String] = []
        let action = AlertCopyAction(prompt: "a made-up prompt", write: { copied.append($0); return true },
                                     announce: { announced.append($0) })
        var closed = false, snoozed = false
        let state = PopupGroupState()
        let group = ToastGroup(alerts: [sample, alert(.warning, 1)], state: state,
                               onDismiss: { _ in closed = true }, onSnooze: { _, _ in snoozed = true }, copies: [sample.id: action])
        XCTAssertNil(group.rows.first?.copy)
        let row = try XCTUnwrap(group.rows.last)
        XCTAssertFalse(state.isOpen(row))
        let plain = row.content.noticeWithActions(row.snooze, copy: nil)
        XCTAssertEqual(plain.actions.map(\.title), ["Snooze"])
        XCTAssertTrue(row.content.noticeWithActions(nil, copy: nil).actions.isEmpty)
        let notice = row.content.noticeWithActions(row.snooze, copy: row.copy)
        XCTAssertNil(notice.primary)
        XCTAssertEqual(notice.actions.map(\.title), ["Snooze", "Copy for Agent"])
        let copy = try XCTUnwrap(notice.actions.last)
        XCTAssertEqual(copy.symbol, "doc.on.doc")
        XCTAssertEqual(copy.display, .icon)
        XCTAssertFalse(copy.prominent)
        copy.run?()
        XCTAssertEqual(copied, ["a made-up prompt"])
        XCTAssertEqual(announced, ["Copied"])
        XCTAssertEqual(action.label, "Copied")
        XCTAssertEqual(action.symbol, "checkmark")
        XCTAssertFalse(state.isOpen(row))
        XCTAssertFalse(closed)
        XCTAssertFalse(snoozed)
        try await Task.sleep(for: .milliseconds(2100))
        XCTAssertEqual(action.label, "Copy for Agent")
    }

    /// A Meter alone never opens, so it says its whole title: the card and its window grow, and the top edge stays.
    func test_meterGrowsWithItsTitle() {
        let short = ToastContent(alert: alert(.warning, 0).alert), tall = ToastContent(alert: alert(.warning, 0, title: Self.long + Self.long + "Week").alert)
        XCTAssertEqual(height(short.inPanel()), PopupStyle.meterSize.height)
        XCTAssertGreaterThan(height(tall.inPanel()), PopupStyle.meterSize.height + 30)
    }

    /// A click opens a row in place and closes the open one; a click on the open one closes it; Always expanded opens all.
    func test_accordionExpandCollapse() {
        let state = PopupGroupState()
        var changes = 0
        state.onChange = { changes += 1 }
        let group = ToastGroup(alerts: [alert(.warning, 0), alert(.warning, 1, title: Self.long + Self.long + "Week", gauge: false)], state: state)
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

    /// "Dismiss All" runs every row's ✕, also the rows behind "+N more"; each row's ✕ reports its id.
    func test_dismissAllRunsEveryClose() {
        var closed: [String] = []
        let seven = (0..<7).map { alert(.warning, $0) }
        let group = ToastGroup(alerts: seven, state: PopupGroupState(), onDismiss: { closed.append($0) })
        PopupGroupView.dismissAll(group.rows)
        XCTAssertEqual(closed, ["6", "5", "4", "3", "2", "1", "0"])
    }

    /// The ✕, "Dismiss All" and long account names render offscreen (heights are pinned by the tests above); RENDER_DIR=<dir> also saves the PNGs.
    func test_renderDismissControlsAndLongTitles() throws {
        let group = ToastGroup(alerts: [alert(.warning, 0), alert(.critical, 1), alert(.warning, 2, gauge: false)], state: PopupGroupState())
        let spend = alert(.warning, 4, title: Self.long + "extra usage started", body: "$4.10 just used · $212.40 this month", gauge: false)
        let long = [alert(.warning, 0, title: Self.long + "Week"), spend, alert(.critical, 2, title: Self.long + "Week · Fable"), alert(.warning, 3)]
        let open = PopupGroupState()
        open.expanded = "4"
        let titles = HStack(alignment: .top, spacing: 16) {
            ToastGroup(alerts: long, state: PopupGroupState())
            ToastGroup(alerts: long, state: open)
            VStack(spacing: 16) {
                ToastContent(alert: long[0].alert).inStack()
                ForEach([PopupStyle.hairline, .capsule, .island], id: \.self) { ToastContent(alert: spend.alert, style: $0).inStack().frame(height: 150, alignment: .top) }
            }
            .frame(width: PDNoticeStyle.width)
        }
        for (name, view) in [("dismiss-controls", AnyView(group.padding(16))), ("long-titles", AnyView(titles.padding(16).fontDesign(.rounded)))] {
            for dark in [false, true] {
                let renderer = ImageRenderer(content: view.environment(\.colorScheme, dark ? .dark : .light))
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.nsImage)
                if let base = ProcessInfo.processInfo.environment["RENDER_DIR"],
                   let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
                    try png.write(to: URL(fileURLWithPath: base).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
                }
            }
        }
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

    /// The words on the surfaces drawn here (a Meter and the group block sit on the header's gradient): 4.5:1 in light, dark and Increase Contrast.
    func test_textContrastOnTheGradient() {
        let theme = AppLook.theme
        XCTAssertEqual(theme.contrastProblems(), [])
        for look in PDContrast.appearances {
            for (place, behind) in [("top", theme.heroTop), ("bottom", theme.heroBottom), ("card", theme.surface)] {
                for (name, ink) in [("ink", theme.ink), ("secondaryInk", theme.secondaryInk)] {
                    XCTAssertGreaterThanOrEqual(PDContrast.ratio(ink, behind, look), 4.5, "\(name) on \(place), \(look.rawValue)")
                }
            }
            for heat in [Heat.hot, .blocked] { XCTAssertGreaterThanOrEqual(PDContrast.ratio(heat.ink, theme.surface, look), 4.5, "\(heat), \(look.rawValue)") }
        }
    }
}

/// The cards' name column takes the room the bars can spare, and the menu-bar item says whose it is.
@MainActor
final class AccountNameTests: XCTestCase {
    func test_namesWithTheSameStartFit() {
        let look = Look()
        for name in ["demo-claude-1", "demo-claude-2"] {
            let width = AccountCard.identityWidth(Account(name: name, kind: .local(configDirPath: "/tmp/sample")), look: look)
            XCTAssertGreaterThan(width, Double(look.nameWidth))
            XCTAssertGreaterThanOrEqual(Double(look.nameColumn(widest: width)), width)
        }
    }

    func test_theMenuBarItemStartsWithTheAppsName() {
        XCTAssertTrue(UsageMarks.spoken(AppStore.MenuBarModel(), look: Look()).hasPrefix("Agents Monitor"))
    }
}

/// The popover's header: one sentence and a ring that say the same as the cards.
@MainActor
final class StandingTests: XCTestCase {
    private func state(_ percent: Int) -> AccountState {
        .ok(UsageSnapshot(limits: [LimitInfo(kind: "weekly_all", group: nil, percent: percent, severity: .normal, resetsAt: nil, modelDisplayName: nil, isActive: true)], spend: nil))
    }

    func test_sentences() {
        let look = Look()
        func say(_ states: [AccountState]) -> String { Standing(states, look: look).sentence }
        XCTAssertEqual(say([]), "Agents Monitor")
        XCTAssertEqual(say([.idle, .idle]), "Getting your usage")
        XCTAssertEqual(say([state(10)]), "Room to work")
        XCTAssertEqual(say([state(100)]), "Limit reached")
        XCTAssertEqual(say([state(10), state(20)]), "All 2 have room")
        XCTAssertEqual(say([state(10), state(80), state(100), .needsReauth]), "1 of 4 has room")
        XCTAssertEqual(say([state(80), state(90)]), "2 of 2 are nearly full")
        XCTAssertEqual(say([state(100), state(100)]), "No account has room")
        XCTAssertEqual(say([.needsReauth, .notLoggedIn]), "Nothing to show yet")
    }

    /// Every account is in the ring once, by the popover's own thresholds; an answer with no limit and no word on credits is left out.
    func test_countsFollowTheThresholds() {
        var look = Look()
        look.warnFrom = 50
        let s = Standing([state(49), state(50), state(100), .failed("x"), .idle, .ok(UsageSnapshot(limits: [], spend: nil))], look: look)
        XCTAssertEqual([s.room, s.near, s.full, s.fix, s.waiting], [1, 1, 1, 1, 1])
        XCTAssertEqual(s.counts.reduce(0) { $0 + $1.count }, 5)
    }
}
