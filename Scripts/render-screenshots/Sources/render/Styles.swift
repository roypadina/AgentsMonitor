import AppKit
import SwiftUI
import AgentsMonitorKit

// `render styles`: the toast styles for review, with made-up alerts. Offscreen only; nothing is shown,
// no settings are read or written (this executable has its own defaults domain), no network.

private let sampleId = UUID()
private func sample(_ level: AlertLevel, worst: Bool = false) -> AgentsMonitorKit.Alert {
    if worst {
        return AgentsMonitorKit.Alert(accountId: sampleId, accountName: "OpenRouter", key: "or", title: "OpenRouter — production-backend-eu cap",
                                      body: "$1,204.10 spent this week · over $1,000.00 · extra usage $212.40 of $800.00", level: level)
    }
    return level == .critical
        ? AgentsMonitorKit.Alert(accountId: sampleId, accountName: "Personal", key: "weekly_all", title: "Personal — Week", body: "97% used", level: .critical,
                                 gauge: AlertGauge(percent: 97, threshold: 95, resetsAt: Date(timeIntervalSinceNow: 213_000)))
        : AgentsMonitorKit.Alert(accountId: sampleId, accountName: "Work", key: "session", title: "Work — Session", body: "85% used", level: .warning,
                                 gauge: AlertGauge(percent: 85, threshold: 80, resetsAt: Date(timeIntervalSinceNow: 4_350)))
}

/// Extra usage with a monthly cap: the money Meter.
private let spendSample = AgentsMonitorKit.Alert(accountId: sampleId, accountName: "Work", key: "spendBurst", title: "Work — extra usage",
                                                 body: "$4.10 just used · $12.40 of $50.00 this month", level: .warning,
                                                 gauge: AlertGauge(percent: 24, threshold: nil, resetsAt: nil, value: "$12.40",
                                                                   limit: "$50.00", note: "$4.10 just used"))

private func level(_ c: AlertCase) -> AlertLevel { c == .critical ? .critical : .warning }
private let modes = [(false, "light"), (true, "dark")]

private func figure(_ name: String, dark: Bool, width: CGFloat, caption: String? = nil) -> String {
    "<figure class=\"\(dark ? "dark" : "light")\"><img src=\"\(name).png\" width=\"\(Int(width))\"><figcaption>\(caption ?? name)</figcaption></figure>"
}

@MainActor func renderStyles() {
    var failures: [String] = []
    var html = ""
    func section(_ title: String, _ figures: [String]) { html += "<h3>\(title)</h3><div class=\"row\">\(figures.joined())</div>" }

    /// Click-through guard: below a collapsed Capsule/Island nothing may paint (any alpha catches clicks).
    func checkClear(_ rep: NSBitmapImageRep, _ style: PopupStyle, _ name: String) {
        guard let collapsed = style.collapsed else { return }
        let size = style.panelSize()
        let probes = [CGPoint(x: size.width / 2, y: collapsed.height + 40),   // the expanded-only area
                      style == .island ? CGPoint(x: style.inset + 10, y: collapsed.height + 50)
                                       : CGPoint(x: size.width / 2, y: collapsed.height + 60)]  // MeetAlert's probe
        for p in probes where (rep.colorAt(x: Int(p.x * 2), y: Int(p.y * 2))?.alphaComponent ?? 1) != 0 {
            failures.append("\(name) paints at \(Int(p.x)),\(Int(p.y))")
        }
    }

    // Default ladder: what everyone gets until they choose (no style passed → the case's default).
    var ladder: [String] = []
    for c in AlertCase.allCases {
        for (dark, mode) in modes {
            let view = ToastContent(alert: sample(level(c)))
            let name = "ladder-\(c.rawValue)-\(mode)"
            render(view.inPanel(), size: c.defaultStyle.panelSize(), name: name, dark: dark, backdrop: false)
            ladder.append(figure(name, dark: dark, width: c.defaultStyle.panelSize().width, caption: "\(name) (\(c.defaultStyle.rawValue))"))
        }
    }
    section("Default ladder", ladder)

    // Several at once: one group block, newest first. Click to expand (one row opened) and Always expanded.
    let groupAlerts: [(id: String, alert: AgentsMonitorKit.Alert)] = [
        ("0", sample(.warning)),
        ("1", AgentsMonitorKit.Alert(accountId: sampleId, accountName: "Work", key: "spendBurst", title: "Work — extra usage started",
                                     body: "$4.10 just used · $212.40 of $800.00 this month", level: .warning)),
        ("2", sample(.critical)),
        ("3", AgentsMonitorKit.Alert(accountId: sampleId, accountName: "Codex", key: "session", title: "Codex — Session", body: "86% used", level: .warning,
                                     gauge: AlertGauge(percent: 86, threshold: 80, resetsAt: Date(timeIntervalSinceNow: 7_200)))),
    ]
    var group: [String] = []
    for (form, always) in [("click", false), ("always", true)] {
        for (dark, mode) in modes {
            let state = PopupGroupState()
            state.always = always
            if !always { state.expanded = "3" }
            let name = "group-\(form)-\(mode)"
            render(ToastGroup(alerts: groupAlerts, state: state).padding(28), size: CGSize(width: 416, height: 0), name: name, dark: dark, backdrop: false)
            group.append(figure(name, dark: dark, width: 416, caption: "\(name): 4 alerts, critical starts open"))
        }
    }
    section("Group block", group)

    // Every theme × style × case (+ the longest strings), collapsed (c) and open (x) for the compact styles.
    for theme in PopupTheme.all {
        for style in PopupStyle.allCases {
            var row: [String] = []
            for (label, alert) in AlertCase.allCases.map({ ($0.rawValue, sample(level($0))) })
                    + [("spend", spendSample), ("worst", sample(.critical, worst: true))] {
                let toast = ToastContent(alert: alert, style: style)
                let shown = toast.resolved  // a Meter with no numbers falls back (worst → Hairline)
                for form in (shown.collapsed == nil ? ["x"] : ["c", "x"]) {
                    for (dark, mode) in modes {
                        let name = "\(theme.id)-\(style.rawValue)-\(label)-\(form)-\(mode)"
                        let view = ToastContent(alert: alert, style: style, forceExpanded: form == "x").inPanel()
                            .environment(\.popupTheme, theme)
                        let rep = render(view, size: shown.panelSize(), name: name, dark: dark, backdrop: false)
                        if form == "c" { checkClear(rep, shown, name) }
                        row.append(figure(name, dark: dark, width: shown.panelSize().width,
                                          caption: shown == style ? name : "\(name) → \(shown.name)"))
                    }
                }
            }
            section("\(theme.name) · \(style.name)", row)
        }
    }

    // Actions (the shared kit supports them; Agents Monitor passes none): every shape open, with two buttons.
    var withActions: [String] = []
    for style in PopupStyle.allCases {
        var content = sample(.warning).popup
        content.actions = [PopupAction(title: "Snooze", perform: {}), PopupAction(title: "Open", prominent: true, perform: {})]
        for (dark, mode) in modes {
            let name = "actions-\(style.rawValue)-\(mode)"
            let size = style.panelSize(actions: true)
            render(PopupView(content: content, style: style, forceExpanded: true).inPanel(), size: size, name: name, dark: dark, backdrop: false)
            withActions.append(figure(name, dark: dark, width: size.width))
        }
    }
    section("Actions", withActions)

    renderStylesExtras(section)

    let page = """
        <!doctype html><meta charset="utf-8"><title>Agents Monitor alert styles</title>
        <style>body{font:13px -apple-system,sans-serif;margin:24px;background:#f4f4f6}h3{margin:28px 0 8px}
        .row{display:flex;flex-wrap:wrap;gap:16px}figure{margin:0;padding:16px;border-radius:10px}
        .light{background:#dfe4ec}.dark{background:#1c1f26;color:#ccc}figcaption{margin-top:6px;font:11px ui-monospace,monospace}</style>
        <h1>Agents Monitor — alert styles</h1>
        <p>Default: Meter for warning and critical; an alert without numbers (worst = OpenRouter) falls back to Capsule (warning) or Hairline (critical). c = collapsed, x = open (hover). Toasts are drawn on a transparent
        panel; the transparent inset around Capsule and Island lets clicks through.</p>
        \(html)
        """
    try! page.write(to: outDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
    print("wrote index.html")
    if !failures.isEmpty {
        print("CLICK-THROUGH FAILED:\n" + failures.joined(separator: "\n"))
        exit(1)
    }
}

/// Settings › Alert Style (pane size as in SettingsWindow) and the alert-style Guide pages. The form gets
/// plain values: nothing here calls a picker setter, a preview or the store.
@MainActor func renderStylesExtras(_ section: (String, [String]) -> Void) {
    var custom = AgentsMonitorKit.Settings()
    custom.setAlertStyle(.island, for: .warning)
    var off = AgentsMonitorKit.Settings()
    off.toastEnabled = false
    var figures: [String] = []
    for (name, settings, dark) in [("settings-alert-style", AgentsMonitorKit.Settings(), false),
                                   ("settings-alert-style-dark", AgentsMonitorKit.Settings(), true),
                                   ("settings-alert-style-custom", custom, false),
                                   ("settings-alert-style-off", off, false)] {
        render(AlertStyleForm(settings: .constant(settings), preview: { _, _, _ in }).frame(width: SettingsWindow.paneWidth, height: 320),
               size: CGSize(width: SettingsWindow.paneWidth, height: 320), name: name, dark: dark)
        figures.append(figure(name, dark: dark, width: SettingsWindow.paneWidth))
    }
    section("Settings › Alert Style", figures)

    // Guide + What's New (every page is written; the index shows the alert-style ones).
    guidePages(GuideApp.tour, "tour")
    guidePages(GuideApp.news, "news", labels: GuideApp.news.map { GuidePageLabel(badge: GuideSchedule.badge($0, seen: "0").text) })
    let pages = ["news-alert-group", "news-alert-styles", "news-alert-style-per-case", "tour-alerts", "tour-alert-style"]
    section("Guide + What's New", pages.flatMap { [figure($0, dark: false, width: 560), figure("\($0)-dark", dark: true, width: 560)] })
}
