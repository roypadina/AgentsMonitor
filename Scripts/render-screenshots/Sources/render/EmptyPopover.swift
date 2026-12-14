import AppKit
import SwiftUI
import AgentsMonitorKit

/// `render emptypopover [tag]`: the popover at the height SwiftUI gives it under a zero-height proposal (what a MenuBarExtra
/// window can ask on first open), next to its normal fitting size, into build/empty-popover/<tag>-*.png. 1.22.1's CappedScroll
/// took the height it was offered, so this drew header + footer only.
@MainActor func renderEmptyPopover(tag: String) {
    func lim(_ kind: String, _ pct: Int, _ hours: Double, model: String? = nil) -> LimitInfo {
        LimitInfo(kind: kind, group: nil, percent: pct, severity: .normal, resetsAt: Date().addingTimeInterval(hours * 3600 + 30),
                  modelDisplayName: model, isActive: true, windowSeconds: nil)
    }
    let store = AppStore.shared
    let names = ["Work", "Personal", "Side project", "Research"]
    store.accounts = names.map { Account(name: $0, kind: .local(configDirPath: "/Users/example/.claude-\($0)"), provider: .claude) }
    for (i, a) in store.accounts.enumerated() {
        store.states[a.id] = .ok(UsageSnapshot(limits: [lim("session", 10 + i * 20, 2.5), lim("weekly_all", 30 + i * 15, 70),
                                                        lim("weekly_scoped", 20 + i * 10, 70, model: "Fable")], spend: nil))
    }
    store.lastRefresh = Date()
    RenderHooks.still = true
    let width: CGFloat = 500
    let zero = NSHostingController(rootView: PopoverView()).sizeThatFits(in: CGSize(width: width, height: 0)).height
    let fit = NSHostingController(rootView: PopoverView()).view.fittingSize.height
    print("\(tag): zero-height proposal -> \(zero) pt, fitting size -> \(fit) pt")
    render(PopoverView(), size: CGSize(width: width, height: zero), name: "\(tag)-zero-proposal")
    render(PopoverView(), size: CGSize(width: width, height: 0), name: "\(tag)-fitting")
}
