import AppKit
import SwiftUI
import AgentsMonitorKit

/// `render providers`: accounts of every provider with the extra parts OpenAI's answer can hold (shared pool, credits, a limit
/// for one feature, a workspace limit, saved resets), closed and open, light and dark, into build/providers. Invented numbers.
@MainActor func renderProviders() {
    let now = Date()
    func at(_ hours: Double) -> Int { Int(now.timeIntervalSince1970 + hours * 3600 + 30) }
    func openAI(_ json: String) -> UsageSnapshot { try! UsageSnapshot.decodeCodex(Data(json.utf8), fetchedAt: now) }
    func account(_ name: String, _ provider: Provider) -> Account {
        Account(name: name, kind: .local(configDirPath: "/Users/example/.\(name)"), provider: provider)
    }
    func claude(_ kind: String, _ pct: Int, _ hours: Double, _ model: String? = nil) -> LimitInfo {
        LimitInfo(kind: kind, group: nil, percent: pct, severity: .normal, resetsAt: now.addingTimeInterval(hours * 3600 + 30), modelDisplayName: model, isActive: true)
    }
    func iso(_ hours: Double) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(hours * 3600 + 30)) }
    let gemini = account("Gemini", .gemini)
    let (work, pro, plus, team) = (account("Work", .claude), account("OpenAI Pro", .codex), account("OpenAI Plus", .codex), account("OpenAI Team", .codex))
    let rows: [(Account, UsageSnapshot)] = [
        (work, UsageSnapshot(limits: [claude("session", 16, 1.6), claude("weekly_all", 44, 101), claude("weekly_scoped", 32, 101, "Fable")], spend: nil)),
        (pro, openAI(#"{"plan_type":"pro","rate_limit":{"primary_window":{"used_percent":38,"limit_window_seconds":604800,"reset_at":\#(at(80))}},"rate_limit_reset_credits":{"available_count":2,"applicable_available_count":1}}"#)),
        (plus, openAI(#"{"plan_type":"plus","rate_limit":{"primary_window":{"used_percent":12,"limit_window_seconds":18000,"reset_at":\#(at(3.2))},"secondary_window":{"used_percent":84,"limit_window_seconds":604800,"reset_at":\#(at(30))}},"credits":{"has_credits":true,"balance":"250"}}"#)),
        (team, openAI(#"{"plan_type":"team","rate_limit":{"primary_window":{"used_percent":27,"limit_window_seconds":18000,"reset_at":\#(at(2.1))},"secondary_window":{"used_percent":51,"limit_window_seconds":604800,"reset_at":\#(at(60))}},"additional_rate_limits":[{"limit_name":"Image Studio","rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":18000,"reset_at":\#(at(4))},"secondary_window":{"used_percent":64,"limit_window_seconds":604800,"reset_at":\#(at(60))}}}],"spend_control":{"individual_limit":{"unit":"credit","limit":"400","used":"120","reset_at":\#(at(140))}}}"#)),
        (gemini, try! UsageSnapshot.decodeGemini(Data(#"{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.81,"reset_time":"\#(iso(2.6))"},{"window":"weekly","remaining_fraction":0.47,"reset_time":"\#(iso(90))"}]},{"name":"Claude and GPT models","buckets":[{"window":"5h","remaining_fraction":1,"reset_time":"\#(iso(5))"},{"window":"weekly","remaining_fraction":0.13,"reset_time":"\#(iso(50))"}]}]}"#.utf8), fetchedAt: now)),
    ]
    let store = AppStore.shared
    store.accounts = rows.map(\.0)
    for (a, s) in rows {
        store.states[a.id] = .ok(s)
        store.history[a.id] = (0...168).map { i in
            let part = Double(i) / 168
            let past = s.limits.map { LimitInfo(kind: $0.kind, group: nil, percent: Int(Double($0.percent) * part), severity: .normal, resetsAt: nil, modelDisplayName: $0.modelDisplayName, isActive: true) }
            return UsageSample(account: a.id, snapshot: UsageSnapshot(limits: past, spend: nil), at: now.addingTimeInterval(Double(i - 168) * 3600))
        }
    }
    store.lastRefresh = now
    RenderHooks.still = true
    let width = CGFloat(Look().popoverWidth)
    for dark in [true, false] {
        let mode = dark ? "dark" : "light"
        RenderHooks.expanded = []
        render(PopoverView(), size: CGSize(width: width, height: 0), name: "all-\(mode)", dark: dark)
        for (a, _) in rows where a.provider != .claude {
            RenderHooks.expanded = [a.id]
            render(PopoverView(), size: CGSize(width: width, height: 0), name: "open-\(a.name.split(separator: " ").last!.lowercased())-\(mode)", dark: dark)
        }
        // The states an account without numbers can be in, and the sheet that adds it.
        RenderHooks.expanded = []
        let states: [AccountState] = [.notLoggedIn, .failed("Not available: install Google's Antigravity tool (brew install --cask antigravity-cli)"), .idle]
        store.accounts = states.map { _ in account("Gemini", .gemini) }
        for (a, s) in zip(store.accounts, states) { store.states[a.id] = s }
        render(PopoverView(), size: CGSize(width: width, height: 0), name: "gemini-states-\(mode)", dark: dark)
        store.accounts = rows.map(\.0)
        render(AddGeminiAccountSheet(), size: CGSize(width: 440, height: 0), name: "add-gemini-\(mode)", dark: dark)
        render(AddGeminiAccountSheet(problem: "Not available: sign in with agy login in Terminal"), size: CGSize(width: 440, height: 0), name: "add-gemini-problem-\(mode)", dark: dark)
        render(AccountsTab().frame(width: SettingsWindow.paneWidth, height: 540), size: CGSize(width: SettingsWindow.paneWidth, height: 540), name: "settings-accounts-\(mode)", dark: dark)
        render(GeneralTab().frame(width: SettingsWindow.paneWidth, height: 700), size: CGSize(width: SettingsWindow.paneWidth, height: 700), name: "settings-general-\(mode)", dark: dark)
    }
}
