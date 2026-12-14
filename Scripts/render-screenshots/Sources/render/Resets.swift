import AppKit
import SwiftUI
import AgentsMonitorKit

/// `render resets`: the All accounts popover with reset times, light and dark, into build/reset-times (gitignored).
/// Fake data shaped like a real day: one blocked account, several near the line.
@MainActor func renderResets() {
    func lim(_ kind: String, _ pct: Int, hours: Double, model: String? = nil) -> LimitInfo {
        LimitInfo(kind: kind, group: nil, percent: pct, severity: pct >= 95 ? .critical : pct >= 80 ? .warning : .normal,
                  resetsAt: Date().addingTimeInterval(hours * 3600 + 30), modelDisplayName: model, isActive: true, windowSeconds: nil)
    }
    func acct(_ name: String, _ five: Int, _ fiveH: Double, _ week: Int, _ weekH: Double, _ fable: Int?, _ fableH: Double = 0) -> (Account, UsageSnapshot) {
        var limits = [lim("session", five, hours: fiveH), lim("weekly_all", week, hours: weekH)]
        if let fable { limits.append(lim("weekly_scoped", fable, hours: fableH, model: "Fable")) }
        return (Account(name: name, kind: .local(configDirPath: "/Users/example/.claude-\(name)"), provider: .claude), UsageSnapshot(limits: limits, spend: nil))
    }
    let rows = [
        acct("Work", 0, 4.8, 100, 26, 100, 26),
        acct("Side project", 0, 3.1, 95, 53, 100, 53),
        acct("Studio", 0, 2.2, 95, 78, 72, 78),
        acct("Client", 93, 1.4, 44, 101, 43, 101),
        acct("Research", 0, 4.0, 92, 29, 82, 29),
        acct("Personal", 15, 3.7, 60, 130, 46, 130),
    ]
    let codex = Account(name: "Codex", kind: .local(configDirPath: "/Users/example/.codex"), provider: .codex)
    let codexSnap = UsageSnapshot(limits: [lim("session", 0, hours: 4.3), lim("weekly_all", 0, hours: 150)], spend: nil)
    let store = AppStore.shared
    let all = rows + [(codex, codexSnap)]
    store.accounts = all.map(\.0)
    for (a, s) in all { store.states[a.id] = .ok(s) }
    store.lastRefresh = Date()
    RenderHooks.still = true
    RenderHooks.expanded = []
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-dark")
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-light", dark: false)
    // The live window is shorter than the content wants (a MenuBarExtra window is sized once), so the rows get less than their ideal height.
    let ideal = render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-ideal").size.height
    render(PopoverView(), size: CGSize(width: 500, height: ideal - 60), name: "popover-short-dark")
    // More rows than the cap allows: the window fits to the cap and the list scrolls.
    let many = (0..<3).flatMap { _ in all.map { (a, s) in (Account(name: a.name, kind: a.kind, provider: a.provider), s) } }
    store.accounts = many.map(\.0)
    for (a, s) in many { store.states[a.id] = .ok(s) }
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-many-dark")
}
