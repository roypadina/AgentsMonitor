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

    /// The stack: in every open/closed combination no two toasts' shapes overlap and all stay inside the room (the
    /// visible screen below the menu bar); an opened compact toast pushes the ones below it down; a pinned toast holds.
    func test_stackNeverOverlapsAndFitsTheScreen() {
        XCTAssertEqual(ToastPanel.layout([40, 96, 36], gap: 8, room: 1000), [0, 48, 152])
        let styles: [PopupStyle] = [.capsule, .island, .meter, .capsule, .hairline, .island]
        for room: CGFloat in [1000, 300] {
            for mask in 0..<(1 << styles.count) {
                let heights = styles.indices.map { i -> CGFloat in
                    let s = styles[i]
                    return (mask & (1 << i) != 0 && s.collapsed != nil ? s.expanded : s.collapsed ?? s.expanded).height
                }
                let offsets = ToastPanel.layout(heights, gap: 8, room: room)
                let shown = zip(offsets, heights).compactMap { o, h in o.map { (top: $0, bottom: $0 + h) } }
                XCTAssertEqual(offsets.prefix(shown.count).filter { $0 == nil }.count, 0, "hidden toasts are only at the end")
                for (a, b) in zip(shown, shown.dropFirst()) { XCTAssertLessThanOrEqual(a.bottom + 8, b.top, "mask \(mask)") }
                for f in shown { XCTAssertTrue(f.top >= 0 && f.bottom <= room, "mask \(mask) room \(room)") }
            }
        }
        // Opening the first Capsule moves the toast below it down by the extra height.
        let closed = ToastPanel.layout([40, 96], gap: 8, room: 1000), opened = ToastPanel.layout([88, 96], gap: 8, room: 1000)
        XCTAssertEqual(opened[1]! - closed[1]!, 48)
        // A toast above the pointed-at one closes: the pointed-at one stays put, the next one stays below it.
        XCTAssertEqual(ToastPanel.layout([88, 40], gap: 8, room: 1000, pin: (index: 0, offset: 48)), [48, 144])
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
