import AppKit
import SwiftUI
import AgentsMonitorKit

/// `render keys`: the popover's key sections (Totals, OpenRouter, Anthropic API) collapsed and expanded, a custom total
/// open, the Anthropic calendar period, Settings › API Keys with a custom total's Edit sheet, and the API key cards closed and open with data, loading, failed and "this API
/// can't say" states, light and dark, into build/keys (gitignored).
/// Fake data; no network and no Keychain.
@MainActor func renderKeys() {
    let now = Date()
    let store = AppStore.shared
    let utc = OpenRouter.utcCalendar
    let today = utc.startOfDay(for: now)

    // One account so the popover has a header above the keys.
    let account = Account(name: "Work", kind: .local(configDirPath: "/Users/example/.claude"), provider: .claude)
    store.accounts = [account]
    store.states[account.id] = .ok(UsageSnapshot(limits: [
        LimitInfo(kind: "session", group: nil, percent: 24, severity: .normal, resetsAt: now.addingTimeInterval(3 * 3600), modelDisplayName: nil, isActive: true),
        LimitInfo(kind: "weekly_all", group: nil, percent: 41, severity: .normal, resetsAt: now.addingTimeInterval(90 * 3600), modelDisplayName: nil, isActive: true)],
        spend: nil))
    store.lastRefresh = now
    RenderHooks.still = true

    // Anthropic: three keys, 30 days each; the big one has estimated last days and a model split.
    func series(_ scale: Double, _ phase: Int) -> [AnthropicDaySpend] {
        (0...30).map { i in
            let wave = Double((i * 37 + phase * 11) % 17) / 17
            let usd = i % 7 == 5 ? scale * 0.08 : scale * (0.35 + wave)
            return AnthropicDaySpend(day: today.addingTimeInterval(Double(i - 30) * 86400),
                                     actualUSD: i >= 29 ? 0 : usd, estimatedUSD: i >= 29 ? usd : 0)
        }
    }
    func model(_ name: String, _ usd: Double, _ input: Double, _ output: Double, _ read: Double, _ write: Double) -> AnthropicModelUse {
        AnthropicModelUse(model: name, usd: usd, inputTokens: input, outputTokens: output, cacheReadTokens: read, cacheWriteTokens: write)
    }
    func totals(_ days: [AnthropicDaySpend]) -> (Double, Double) { (days.reduce(0) { $0 + $1.actualUSD }, days.reduce(0) { $0 + $1.estimatedUSD }) }
    let prodDays = series(420, 1), evalDays = series(120, 4), ciDays = series(9, 7)
    func key(_ id: String, _ hint: String, _ days: [AnthropicDaySpend], models: [AnthropicModelUse], daily: Bool = true) -> AnthropicKeySpend {
        let t = totals(days)
        return AnthropicKeySpend(id: "apikey_\(id)", name: id, hint: hint, actualUSD: t.0, estimatedUSD: t.1, active: true,
                                 daily: daily ? days : [], models: models)
    }
    let prod = key("prod-agents", "sk-ant-api03-Zk4...x9QA", prodDays, models: [
        model("claude-opus-5-5-20261001", 9_840.20, 312_000_000, 28_400_000, 1_920_000_000, 61_000_000),
        model("claude-sonnet-5-5-20261001", 2_110.55, 180_000_000, 22_000_000, 940_000_000, 30_000_000),
        model("claude-haiku-5-5-20261001", 310.10, 90_000_000, 9_000_000, 120_000_000, 4_000_000),
        model("claude-fable-5-2", 150.00, 1_000_000, 400_000, 0, 0),
        model("claude-opus-4-1-20250805", 44.80, 2_000_000, 300_000, 0, 0),
        model("claude-3-5-haiku-20241022", 1.20, 500_000, 100_000, 0, 0)])
    let eval = key("eval-runner", "sk-ant-api03-Qp1...m2LC", evalDays, models: [model("claude-sonnet-5-5-20261001", 3_400, 90_000_000, 8_000_000, 200_000_000, 0)])
    let ci = key("ci", "sk-ant-api03-Aa9...zz00", ciDays, models: [])
    let snapshot = AnthropicSpendSnapshot(keys: [prod, eval, ci], costThrough: today.addingTimeInterval(-86400), usageThrough: now.addingTimeInterval(-1800),
                                          fetchedAt: now, daily: zip(zip(prodDays, evalDays), ciDays).map { pair, third in
        AnthropicDaySpend(day: pair.0.day, actualUSD: pair.0.actualUSD + pair.1.actualUSD + third.actualUSD,
                          estimatedUSD: pair.0.estimatedUSD + pair.1.estimatedUSD + third.estimatedUSD) })
    // A key whose per-day cost and model split could not be read this poll.
    let blind = AnthropicSpendSnapshot(keys: [key("prod-agents", "sk-ant-api03-Zk4...x9QA", prodDays, models: [], daily: false), eval, ci],
                                       costThrough: snapshot.costThrough, usageThrough: snapshot.usageThrough, fetchedAt: now)

    // OpenRouter: one managed key shown when collapsed, one only when expanded, one pasted.
    func orKey(_ name: String, _ tail: String, day: Double, week: Double, month: Double, all: Double,
               limit: Double? = nil, left: Double? = nil, reset: String? = nil) -> OpenRouterKeyUsage {
        OpenRouterKeyUsage(id: "hash-\(name)", name: name, label: "sk-or-v1-\(tail)...\(tail)", limit: limit, limitRemaining: left, limitReset: reset,
                           usage: all, usageDaily: day, usageWeekly: week, usageMonthly: month)
    }
    let usages = [orKey("prod-agent", "c3f", day: 3.2, week: 18.4, month: 61.1, all: 412.6, limit: 20, left: 8, reset: "daily"),
                  orKey("research", "9a1", day: 0, week: 2.1, month: 9.8, all: 55.0),
                  orKey("my-laptop", "e21", day: 0.4, week: 1.9, month: 4.4, all: 12.3)]
    store.openRouterKeys = usages.enumerated().map { i, u in
        OpenRouterKeyConfig(id: u.id, source: i == 2 ? .pasted : .managed, placement: i == 0 ? .popover : .more, lastName: u.name, lastLabel: u.label)
    }
    store.settings.openRouter.managementKeyConfigured = true
    store.openRouterState = .ok(OpenRouterSnapshot(keys: usages, balance: OpenRouterBalance(totalCredits: 300, totalUsage: 29.81)))
    let activity = OpenRouterKeyActivity(
        days: (1...30).reversed().map { back in
            OpenRouterDaySpend(day: today.addingTimeInterval(-Double(back) * 86400), usd: back % 9 == 0 ? 0 : 1.2 + Double((back * 13) % 11) * 0.6,
                               requests: back % 9 == 0 ? 0 : 40 + (back * 7) % 90)
        },
        models: [OpenRouterModelUse(model: "anthropic/claude-sonnet-5-5", usd: 38.2, requests: 1_204, promptTokens: 9_400_000, completionTokens: 610_000, reasoningTokens: 0),
                 OpenRouterModelUse(model: "openai/gpt-4.1", usd: 12.9, requests: 640, promptTokens: 3_100_000, completionTokens: 300_000, reasoningTokens: 42_000),
                 OpenRouterModelUse(model: "google/gemini-2.5-flash", usd: 1.4, requests: 310, promptTokens: 800_000, completionTokens: 90_000, reasoningTokens: 0)],
        fetchedAt: now)

    let width = CGFloat(Look().popoverWidth)
    let open = OpenKeys.shared
    func shot(_ name: String, dark: Bool, height: CGFloat = 0, _ view: some View) {
        render(view, size: CGSize(width: width, height: height), name: "\(name)-\(dark ? "dark" : "light")", dark: dark)
    }
    // Custom totals: one shown when collapsed, one only when expanded (with a key no longer in its provider's list).
    let developers = SpendGroup(name: "Developers", members: [KeyRef(.anthropic, eval.id), KeyRef(.anthropic, prod.id), KeyRef(.openRouter, usages[1].id)])
    let bots = SpendGroup(name: "CI and bots", members: [KeyRef(.anthropic, ci.id), KeyRef(.openRouter, "hash-deleted")], showsWhenCollapsed: false)
    store.spendGroups = [developers, bots]
    let defaults = UserDefaults.standard
    func sections(collapsed: Bool) { for key in KeySectionKeys.all { defaults.set(collapsed, forKey: key) } }
    let popover = { PopoverView() }
    for dark in [true, false] {
        // Collapsed: headers, the keys and totals shown when collapsed, "N more" + Total; no chart. Nothing pinned, then one.
        sections(collapsed: true)
        store.anthropicSpend = .ok(snapshot)
        store.anthropicKeyPrefs = [:]
        open.ids = []
        shot("popover-collapsed", dark: dark, popover())
        store.anthropicKeyPrefs = [prod.id: KeyPrefs(placement: .popover)]
        shot("popover-collapsed-pinned", dark: dark, popover())
        // Expanded: every visible key; one Anthropic key hidden and left out of the Total.
        sections(collapsed: false)
        store.anthropicKeyPrefs = [ci.id: KeyPrefs(placement: .hidden, counted: false)]
        shot("popover-expanded", dark: dark, popover())
        open.ids = ["total:\(developers.id.uuidString)"]
        shot("total-open", dark: dark, popover())
        // A key whose per-day cost could not be read: the total is partial, its calendar row dims.
        store.anthropicSpend = .ok(blind)
        shot("total-partial", dark: dark, popover())
        store.anthropicKeyPrefs = [:]
        store.anthropicPeriod = .calendar
        defaults.set(true, forKey: KeySectionKeys.totals)
        open.ids = []
        shot("anthropic-calendar-blind", dark: dark, popover())
        store.anthropicSpend = .ok(snapshot)
        shot("anthropic-calendar", dark: dark, popover())
        store.anthropicPeriod = .last30Days
        store.openRouterActivity[usages[0].id] = .ok(activity)
        shot("popover-keys-closed", dark: dark, popover())
        open.ids = [prod.id]
        shot("anthropic-key-open", dark: dark, popover())
        open.ids = [ci.id]
        shot("anthropic-key-open-no-models", dark: dark, popover())
        store.anthropicSpend = .ok(blind)
        open.ids = [prod.id]
        shot("anthropic-key-open-unavailable", dark: dark, popover())
        store.anthropicSpend = .ok(snapshot)
        defaults.set(true, forKey: KeySectionKeys.anthropic)
        open.ids = [usages[0].id]
        shot("openrouter-key-open", dark: dark, popover())
        // OpenRouter expanded: a managed key open, then a pasted one, then a managed key still loading, then failed.
        open.ids = [usages[1].id]
        store.openRouterActivity[usages[1].id] = .loading
        shot("openrouter-key-loading", dark: dark, popover())
        store.openRouterActivity[usages[1].id] = .failed("Can't reach OpenRouter: timed out")
        shot("openrouter-key-failed", dark: dark, popover())
        open.ids = [usages[2].id]
        shot("openrouter-key-pasted", dark: dark, popover())
        store.openRouterActivity[usages[1].id] = nil
    }
    // OpenRouter states inside its section (light only): first poll of a launch (the Totals wait too), a failed poll with
    // old numbers, a management-key error with no keys, then no keys at all.
    open.ids = []
    sections(collapsed: false)
    let liveOR = store.openRouterState, savedKeys = store.openRouterKeys
    store.openRouterState = .idle
    store.anthropicSpend = .loading
    shot("first-poll", dark: false, popover())
    store.anthropicSpend = .ok(snapshot)
    store.openRouterState = .stale(OpenRouterSnapshot(keys: usages, balance: OpenRouterBalance(totalCredits: 300, totalUsage: 29.81),
                                                      fetchedAt: now.addingTimeInterval(-720)), error: "Can't reach OpenRouter: timed out")
    shot("openrouter-stale", dark: false, popover())
    store.openRouterKeys = []
    store.openRouterState = .ok(OpenRouterSnapshot(keys: [], managementError: "Management key expired — paste a new one in Settings"))
    shot("openrouter-error-no-keys", dark: false, popover())
    store.openRouterState = .ok(OpenRouterSnapshot(keys: []))
    shot("openrouter-no-keys", dark: false, popover())
    store.openRouterKeys = savedKeys
    store.openRouterState = liveOR
    // Settings › API Keys (one key hidden, one left out of the Total) and a custom total's Edit sheet.
    store.anthropicKeyPrefs = [ci.id: KeyPrefs(placement: .hidden, counted: false)]
    store.openRouterKeys[2].counted = false
    for dark in [true, false] {
        let mode = dark ? "dark" : "light"
        render(APIKeysTab().frame(width: SettingsWindow.paneWidth, height: 690), size: CGSize(width: SettingsWindow.paneWidth, height: 690), name: "settings-api-keys-\(mode)", dark: dark)
        render(TotalEditSheet(group: bots), size: CGSize(width: 440, height: 480), name: "total-edit-\(mode)", dark: dark)
    }
    // Two new keys that started hidden: said in the closed and the open popover and in Settings.
    store.settings.newKeys = NewKeyDefaults(placement: .hidden, counted: false)
    store.openRouterKeys = savedKeys
    store.anthropicKeyPrefs = [:]
    store.setNewKeysForTesting([KeyRef(.openRouter, usages[1].id), KeyRef(.anthropic, ci.id)])
    for dark in [true, false] {
        let mode = dark ? "dark" : "light"
        for collapsed in [true, false] {
            sections(collapsed: collapsed)
            open.ids = collapsed ? [] : ["total:main"]
            shot(collapsed ? "new-keys-collapsed" : "new-keys-expanded", dark: dark, popover())
        }
        render(APIKeysTab().frame(width: SettingsWindow.paneWidth, height: 690), size: CGSize(width: SettingsWindow.paneWidth, height: 690), name: "settings-new-keys-\(mode)", dark: dark)
    }
    store.keepNewKeysHidden()
    store.settings.newKeys = NewKeyDefaults()
    store.anthropicKeyPrefs = [:]
    store.openRouterKeys = savedKeys
    sections(collapsed: true)
    store.spendGroups = []
    open.ids = []
}
