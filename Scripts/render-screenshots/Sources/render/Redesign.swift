import AppKit
import SwiftUI
import AgentsMonitorKit

/// `render redesign`: the 1.23 cards popover, an expanded card (extra-usage graph, limit resets), the Anthropic API
/// per-day graph, the menu-bar item in a few looks, a short window and Settings › Appearance, light and dark, into
/// build/redesign (gitignored). Fake data shaped like Roy's 2026-12-14 morning.
@MainActor func renderRedesign() {
    let now = Date()
    func lim(_ kind: String, _ pct: Int, hours: Double?, model: String? = nil, window: TimeInterval? = nil) -> LimitInfo {
        LimitInfo(kind: kind, group: nil, percent: pct, severity: pct >= 95 ? .critical : pct >= 80 ? .warning : .normal,
                  resetsAt: hours.map { now.addingTimeInterval($0 * 3600 + 30) }, modelDisplayName: model, isActive: true, windowSeconds: window)
    }
    func claude(_ name: String, local: Bool = false) -> Account {
        Account(name: name, kind: local ? .local(configDirPath: "/Users/example/.claude") : .remote, provider: .claude)
    }
    func snap(_ s: Int, _ sh: Double?, _ w: Int, _ wh: Double?, _ f: Int, spend: SpendInfo? = nil) -> UsageSnapshot {
        UsageSnapshot(limits: [lim("session", s, hours: sh), lim("weekly_all", w, hours: wh), lim("weekly_scoped", f, hours: wh, model: "Fable")],
                      spend: spend)
    }
    let spend = SpendInfo(usedMinor: 6_120, limitMinor: 10_000, exponent: 2, currency: "USD", percent: 61, severity: .normal, enabled: true)
    let work = claude("Work", local: true)
    let accounts: [(Account, AccountState)] = [
        (work, .ok(snap(0, nil, 100, 60, 100, spend: spend))),
        (claude("Personal"), .ok(snap(16, 1.65, 3, 164, 2))),
        (claude("Side project"), .ok(snap(0, 2.65, 95, 105, 72))),
        (claude("Research"), .ok(snap(0, 2.65, 54, 143, 53))),
        (claude("Client"), .needsReauth),
        (claude("Archive"), .needsCredentialsRepaste),
        (Account(name: "Codex", kind: .local(configDirPath: "/Users/example/.codex"), provider: .codex),
         .ok(UsageSnapshot(limits: [lim("session", 2, hours: 4.9, window: 5 * 3600), lim("weekly_all", 1, hours: 123, window: 7 * 86400)], spend: nil))),
    ]
    let store = AppStore.shared
    store.accounts = accounts.map(\.0)
    for (a, s) in accounts { store.states[a.id] = s }
    store.accountEmails[work.id] = "work@example.com"
    store.lastRefresh = now
    // 30 days of samples: the week ramps, extra usage grows a few dollars on most days.
    let step = 3600.0
    var spent = 0
    store.history[work.id] = (0...Int(30 * 86400 / step)).map { i in
        let age = 30 * 86400 - Double(i) * step
        if i % 24 == 9, i % 7 != 3 { spent += 120 + (i * 37) % 160 }  // ~$2 a day: reaches today
        let week = Int(min(100, Double(i % 168) / 168 * 110))
        let limits = [LimitInfo(kind: "session", group: nil, percent: (i * 13) % 60, severity: .normal, resetsAt: nil, modelDisplayName: nil, isActive: true),
                      LimitInfo(kind: "weekly_all", group: nil, percent: week, severity: .normal, resetsAt: nil, modelDisplayName: nil, isActive: true),
                      LimitInfo(kind: "weekly_scoped", group: nil, percent: max(0, week - 4), severity: .normal, resetsAt: nil,
                                modelDisplayName: "Fable", isActive: true)]
        let sp = SpendInfo(usedMinor: min(spent, 6_120), limitMinor: 10_000, exponent: 2, currency: "USD", percent: 0, severity: .normal, enabled: true)
        return UsageSample(account: work.id, snapshot: UsageSnapshot(limits: limits, spend: sp), at: now.addingTimeInterval(-age))
    }
    // OpenRouter balance row and the Anthropic API section with 31 days of spend.
    store.settings.openRouter.managementKeyConfigured = true
    store.openRouterState = .ok(OpenRouterSnapshot(keys: [], balance: OpenRouterBalance(totalCredits: 300, totalUsage: 29.81)))
    let today = Calendar(identifier: .gregorian).startOfDay(for: now)
    let daily: [AnthropicDaySpend] = (0...30).map { (i: Int) -> AnthropicDaySpend in
        let base: Double = i % 7 == 5 ? 40 : 420
        let actual: Double = i >= 29 ? 0 : Double((i * 53) % 900) + base
        let estimate: Double = i >= 29 ? Double(310 + i * 4) : 0
        return AnthropicDaySpend(day: today.addingTimeInterval(Double(i - 30) * 86400), actualUSD: actual, estimatedUSD: estimate)
    }
    let keys = [("prod-agents", 14_212.40), ("eval-runner", 5_310.77), ("ci", 2_902.04)].map {
        AnthropicKeySpend(id: "apikey_\($0.0)", name: $0.0, hint: nil, actualUSD: $0.1 * 0.97, estimatedUSD: $0.1 * 0.03, active: true)
    }
    store.anthropicSpend = .ok(AnthropicSpendSnapshot(keys: keys, costThrough: today.addingTimeInterval(-86400), usageThrough: now.addingTimeInterval(-1800),
                                                      fetchedAt: now, daily: daily))
    RenderHooks.still = true
    UserDefaults.standard.set(true, forKey: KeySectionKeys.anthropic)

    let width = CGFloat(Look().popoverWidth)
    for dark in [true, false] {
        let mode = dark ? "dark" : "light"
        RenderHooks.expanded = []
        render(PopoverView(), size: CGSize(width: width, height: 0), name: "popover-\(mode)", dark: dark)
        RenderHooks.expanded = [work.id]
        render(PopoverView(), size: CGSize(width: width, height: 0), name: "popover-expanded-\(mode)", dark: dark)
        render(ExtraUsageSection(spend: spend, samples: store.history[work.id] ?? [], month: .constant(false)).padding(.vertical, 8),
               size: CGSize(width: width, height: 0), name: "extra-usage-\(mode)", dark: dark)
        let outOfCredits = SpendInfo(usedMinor: 0, limitMinor: nil, exponent: 2, currency: "USD", percent: 0, severity: .normal,
                                     enabled: false, disabledReason: "out_of_credits")
        render(ExtraUsageSection(spend: outOfCredits, samples: [], month: .constant(false)).padding(.vertical, 8),
               size: CGSize(width: width, height: 0), name: "extra-usage-out-of-credits-\(mode)", dark: dark)
        render(VStack(spacing: 0) { AnthropicSpendSection() }.padding(.vertical, 8), size: CGSize(width: width, height: 0), name: "api-daily-\(mode)", dark: dark)
        UserDefaults.standard.set(false, forKey: KeySectionKeys.anthropic)
        render(VStack(spacing: 0) { AnthropicSpendSection() }.padding(.vertical, 8), size: CGSize(width: width, height: 0), name: "api-daily-open-\(mode)", dark: dark)
        UserDefaults.standard.set(true, forKey: KeySectionKeys.anthropic)
        // Menu bar: the default look, then three other looks (rings with the warning sign, dots, segmented popover is below).
        var looks: [(String, Look)] = [("default", Look())]
        var ring = Look(); ring.markStyle = .ring; ring.numberGlyph = true; ring.numberFollows = NumberFollow.worst; ring.markFollowed = .outline
        var dots = Look(); dots.markStyle = .dot; dots.markSize = 9; dots.markGap = 3; dots.markColor = .gradient; dots.markProviderGap = true
        looks += [("ring-worst-glyph", ring), ("dots-gradient", dots)]
        for (name, look) in looks {
            store.settings.look = look
            render(menuBarStrip(dark: dark), size: CGSize(width: 420, height: 0), name: "menubar-\(name)-\(mode)", dark: dark)
        }
        store.settings.look = Look()
        render(AppearanceTab().frame(width: SettingsWindow.paneWidth, height: 2330), size: CGSize(width: SettingsWindow.paneWidth, height: 2330), name: "settings-appearance-\(mode)", dark: dark)
    }
    // Other looks of the same data: 1.19 colours, segmented bars, one line per card, compact.
    var classic = Look(); classic.barColor = .traffic; classic.barThickness = 6; classic.cardRadius = 10; classic.resetPlacement = .oneLine
    classic.popoverGlyph = true; classic.chevron = .always
    var compact = Look(); compact.popoverWidth = 420; compact.cardGap = 3; compact.cardPadding = 4; compact.nameWidth = 96
    compact.barStyle = .segmented; compact.barThickness = 5; compact.captionSize = 9; compact.order = .mostRoom
    RenderHooks.expanded = []
    var narrow = Look(); narrow.popoverWidth = 420
    for (name, look) in [("classic", classic), ("compact", compact), ("narrow", narrow)] {
        store.settings.look = look
        render(PopoverView(), size: CGSize(width: CGFloat(look.popoverWidth), height: 0), name: "popover-look-\(name)-dark")
    }
    store.settings.look = Look()
    render(GeneralTab().frame(width: SettingsWindow.paneWidth, height: 700), size: CGSize(width: SettingsWindow.paneWidth, height: 700), name: "settings-general-dark")
}

/// The status item on a menu-bar strip (the real label view, offscreen).
@MainActor private func menuBarStrip(dark: Bool) -> some View {
    HStack(spacing: 14) {
        Spacer()
        MenuBarLabel()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
        Image(systemName: "wifi")
        Image(systemName: "battery.75percent")
        Text("Mon 14 Dec 8:19")
    }
    .font(.system(size: 13))
    .padding(.horizontal, 12)
    .frame(height: 26)
    .background(dark ? Color(white: 0.1) : Color(white: 0.93))
}
