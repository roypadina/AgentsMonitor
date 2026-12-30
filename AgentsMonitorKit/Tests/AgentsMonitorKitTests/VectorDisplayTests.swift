import Foundation
import XCTest
@testable import AgentsMonitorKit

private func routerInput(_ key: OpenRouterKeyUsage) -> VectorJSON {
    vectorObject(["id": key.id, "name": key.name, "label": key.label, "usage": key.usage,
                  "usageDaily": key.usageDaily, "usageWeekly": key.usageWeekly, "usageMonthly": key.usageMonthly,
                  "limit": key.limit, "limitRemaining": key.limitRemaining, "error": key.error])
}

private func vectorLine(_ line: KeyLine) -> VectorJSON {
    vectorObject(["ref": line.ref.string, "name": line.name, "placement": line.placement.rawValue, "counted": line.counted,
                  "today": line.today, "week": line.week, "month": line.month, "stale": line.stale, "isRead": line.isRead])
}

private func vectorTotal(_ total: SpendTotal) -> VectorJSON {
    ["today": total.today, "week": total.week, "month": total.month, "keys": total.keys, "unread": total.unread,
     "loading": total.loading, "missing": total.missing, "off": total.off, "hidden": total.hidden, "stale": total.stale,
     "isPartial": total.isPartial, "isWaiting": total.isWaiting]
}

final class VectorDisplayTests: XCTestCase {
    func testTotalVectors() throws {
        var vectors = Vectors()
        let now = vectorDate(1_798_751_200)
        let routerConfigs = [
            OpenRouterKeyConfig(id: "work", source: .managed, nickname: "Work", placement: .menuBar),
            OpenRouterKeyConfig(id: "hidden", source: .managed, placement: .hidden, lastName: "Hidden"),
            OpenRouterKeyConfig(id: "personal", source: .pasted, placement: .more, lastLabel: "Personal", counted: false),
            OpenRouterKeyConfig(id: "failed", source: .pasted, placement: .popover),
            OpenRouterKeyConfig(id: "missing", source: .managed)
        ]
        let router = OpenRouterSnapshot(keys: [
            .init(id: "work", label: "Work", usageDaily: 1, usageWeekly: 2, usageMonthly: 3),
            .init(id: "hidden", label: "Hidden", usageDaily: 2, usageWeekly: 4, usageMonthly: 6),
            .init(id: "personal", label: "Personal", usageDaily: 5, usageWeekly: 20, usageMonthly: 30),
            .init(id: "failed", label: "Failed", usageDaily: 50, error: "Offline")
        ], fetchedAt: now)
        let today = OpenRouter.utcCalendar.startOfDay(for: now)
        let daily = [AnthropicDaySpend(day: today.addingTimeInterval(-86400), actualUSD: 2, estimatedUSD: 1),
                     AnthropicDaySpend(day: today, actualUSD: 0, estimatedUSD: 4)]
        let keys = [
            AnthropicKeySpend(id: "work", name: "Work", hint: nil, actualUSD: 2, estimatedUSD: 5, active: true, daily: daily),
            AnthropicKeySpend(id: "personal", name: "Personal", hint: nil, actualUSD: 2, estimatedUSD: 5, active: false, daily: daily),
            AnthropicKeySpend(id: "no-series", name: "No series", hint: nil, actualUSD: 8, estimatedUSD: 0, active: true)
        ]
        let anthropic = AnthropicSpendSnapshot(keys: keys, costThrough: now, usageThrough: nil, fetchedAt: now)
        let pref = ["work": KeyPrefs(placement: .popover), "personal": KeyPrefs(placement: .hidden),
                    "no-series": KeyPrefs(placement: .hidden, counted: false)]
        let group = SpendGroup(id: Vectors.work, name: "Work", members:
            ["work", "hidden", "personal", "failed", "missing", "deleted"].map { KeyRef(.openRouter, $0) } +
            ["work", "personal", "no-series", "deleted"].map { KeyRef(.anthropic, $0) })
        let cases: [(String, OpenRouterState, Bool, AnthropicSpendState)] = [
            ("live lines include errors, missing keys and hidden keys", .ok(router), true, .ok(anthropic)),
            ("stale data included in sums", .stale(router, error: "Offline"), true, .failed("Offline", last: anthropic)),
            ("both providers waiting for first data", .idle, true, .loading),
            ("connected providers failed without data", .failed("Offline"), true, .failed("Offline", last: nil)),
            ("OpenRouter off, Anthropic live", .idle, false, .ok(anthropic)),
            ("OpenRouter live, Anthropic off", .ok(router), true, .off),
            ("both providers off", .idle, false, .off),
            ("unconfigured source wins even with a snapshot", .ok(router), false, .off)
        ]
        for (name, state, configured, anState) in cases {
            let lines = SpendTotals.lines(openRouter: routerConfigs, state: state, anthropic: anState, prefs: pref)
            let sources = SpendTotals.sources(openRouterState: state, configured: configured, anthropicState: anState)
            let breakdown = SpendTotals.breakdown(group, lines: lines)
            let views = [true, false].map { collapsed -> VectorJSON in
                let result = KeyVisibility.rows(lines, collapsed: collapsed)
                return ["collapsed": collapsed, "shown": result.shown.map { $0.ref.string }, "more": result.more, "hidden": result.hidden]
            }
            let routerState: String
            let routerKeys: [OpenRouterKeyUsage]?
            switch state {
            case .ok(let s): (routerState, routerKeys) = ("ok", s.keys)
            case .stale(let s, _): (routerState, routerKeys) = ("stale", s.keys)
            case .idle: (routerState, routerKeys) = ("idle", nil)
            case .failed: (routerState, routerKeys) = ("failed", nil)
            }
            let anKind: String
            let anKeys: [AnthropicKeySpend]?
            switch anState {
            case .ok(let s): (anKind, anKeys) = ("ok", s.keys)
            case .failed(_, let last): (anKind, anKeys) = ("failed", last?.keys)
            case .off: (anKind, anKeys) = ("off", nil)
            case .loading: (anKind, anKeys) = ("loading", nil)
            }
            let input = vectorObject(["operation": "totals", "now": now.timeIntervalSince1970,
                                      "routerConfigs": try Vectors.encoded(routerConfigs), "configured": configured,
                                      "routerState": routerState, "routerKeys": routerKeys?.map(routerInput),
                                      "anthropicState": anKind, "anthropicKeys": anKeys?.map(anthropicInput),
                                      "prefs": try Vectors.encoded(pref), "group": try Vectors.encoded(group)])
            vectors.add(name, input, [
                "lines": lines.map(vectorLine), "sources": ["openRouter": source(sources.openRouter), "anthropic": source(sources.anthropic)],
                "main": vectorTotal(SpendTotals.main(lines, sources: sources)),
                "group": vectorTotal(SpendTotals.group(group, lines: lines, sources: sources)),
                "breakdown": ["rows": breakdown.rows.map(vectorLine), "hiddenCount": breakdown.hiddenCount, "hiddenMonth": breakdown.hiddenMonth],
                "visibility": views
            ] as VectorJSON)
        }
        let allOff = Dictionary(uniqueKeysWithValues: keys.map { ($0.id, KeyPrefs(counted: false)) })
        for (name, prefs) in [("sum counted daily rows including hidden", pref), ("counted key missing series", [:]),
                              ("no keys counted", allOff)] {
            vectors.add(name, ["operation": "countedDaily", "keys": keys.map(anthropicInput), "prefs": try Vectors.encoded(prefs)],
                        SpendTotals.countedDaily(keys, prefs: prefs).map(vectorDay))
        }
        for (name, pins) in [("old pins deduplicate and skip extra spaces", " work  personal work "), ("no old pins", "")] {
            vectors.add(name, ["operation": "fromPins", "pins": pins], try Vectors.encoded(KeyPrefsMigration.fromPins(pins)))
        }
        try vectors.finish("totals", about: "Cross-provider key lines, spend totals, visibility and legacy pins.")
    }

    private func source(_ source: ProviderData) -> VectorJSON {
        switch source {
        case .off: return ["kind": "off"]
        case .notLoaded: return ["kind": "notLoaded"]
        case .ok(let stale): return ["kind": "ok", "stale": stale]
        }
    }

    private func anthropicInput(_ key: AnthropicKeySpend) -> VectorJSON {
        ["id": key.id, "name": key.name, "actualUSD": key.actualUSD, "estimatedUSD": key.estimatedUSD, "active": key.active,
         "daily": key.daily.map(vectorDay)]
    }

    @MainActor
    func testMenuBarVectors() throws {
        var vectors = Vectors()
        let now = Vectors.now
        let runningNow = Date()
        let geminiID = UUID(uuidString: "CCCCCCCC-0000-0000-0000-000000000003")!
        let hiddenID = UUID(uuidString: "DDDDDDDD-0000-0000-0000-000000000004")!
        let local = Account(id: Vectors.work, name: "Work", kind: .local(configDirPath: "/profiles/work"))
        let remote = Account(id: Vectors.personal, name: "Personal", kind: .remote, provider: .codex)
        let gemini = Account(id: geminiID, name: "Client", kind: .remote, provider: .gemini)
        let hidden = Account(id: hiddenID, name: "Hidden", kind: .remote, placement: .hidden)
        let all = [local, remote, gemini, hidden]
        func snapshot(_ fields: [(String, Int)], currency: String = "USD", used: Int = 0, exponent: Int = 2,
                      enabled: Bool = true, at: Date = now) -> UsageSnapshot {
            UsageSnapshot(limits: fields.map { kind, percent in
                LimitInfo(kind: kind, group: nil, percent: percent, severity: percent >= 95 ? .critical : .normal,
                          resetsAt: nil, modelDisplayName: kind == "weekly_scoped" ? "Work" : nil, isActive: true)
            }, spend: SpendInfo(usedMinor: used, limitMinor: nil, exponent: exponent, currency: currency, percent: 0,
                                severity: .normal, enabled: enabled), fetchedAt: at)
        }
        let states: [UUID: AccountState] = [
            local.id: .ok(snapshot([("session", 15), ("weekly_all", 80), ("weekly_scoped", 100)], used: 150)),
            remote.id: .ok(snapshot([("weekly_all", 70)], currency: "EUR", used: 800)),
            gemini.id: .ok(snapshot([("monthly", 90)], used: 625)),
            hidden.id: .ok(snapshot([("session", 1)], used: 999))
        ]
        let store = madeUpStore()
        func record(_ name: String, accounts: [Account], states: [UUID: AccountState], look: Look,
                    showSpend: Bool = false, ages: [String: Double] = [:], note: String? = nil) throws {
            store.accounts = accounts
            store.states = states
            store.settings.look = look
            store.settings.menuBarShowSpend = showSpend
            let model = store.menuBarModel
            let marks: [VectorJSON] = model.marks.map {
                ["id": $0.id.uuidString, "name": $0.name, "provider": $0.provider.rawValue, "percent": $0.percent,
                 "severity": $0.severity.rawValue, "followed": $0.followed]
            }
            let input = vectorObject(["operation": "menuBarModel", "accounts": try Vectors.encoded(accounts),
                                      "states": Dictionary(uniqueKeysWithValues: states.map { ($0.key.uuidString, vectorState($0.value)) }),
                                      "look": try Vectors.encoded(look), "menuBarShowSpend": showSpend,
                                      "fetchedAgeSeconds": ages.isEmpty ? nil : ages, "note": note,
                                      "now": now.timeIntervalSince1970])
            vectors.add(name, input, vectorObject(["marks": marks, "number": model.number, "numberAccount": model.numberAccount,
                                                   "extras": model.extras, "text": model.text]))
        }
        for source in LimitSource.allCases {
            var look = Look()
            look.numberSource = source
            look.markSource = source
            try record("number and marks from \(source.rawValue)", accounts: all, states: states, look: look, showSpend: true)
        }
        for follow in [NumberFollow.worst, NumberFollow.local, remote.id.uuidString, hidden.id.uuidString] {
            var look = Look()
            look.numberFollows = follow
            look.markScope = .claude
            try record("follow \(follow) with Claude-only marks", accounts: all, states: states, look: look)
        }
        for follow in [NumberFollow.worst, NumberFollow.mostRoom] {
            var look = Look()
            look.numberFollows = follow
            look.numberVisible = .fromWarn
            look.markScope = .none
            try record("show number from warn when following \(follow)", accounts: all, states: states, look: look)
        }
        var look = Look()
        look.numberVisible = .never
        look.numberFollows = NumberFollow.local
        try record("hidden number still marks followed account when no local Claude is visible", accounts: [remote, gemini],
                   states: states, look: look, showSpend: true)
        try record("idle, auth and failure leave empty model", accounts: all, states: [local.id: .idle, remote.id: .needsReauth,
                   gemini.id: .failed("Offline")], look: Look(), showSpend: true)
        try record("Claude missing requested limit and Codex scoped fallback", accounts: [local, remote],
                   states: [local.id: .ok(snapshot([("session", 35)], used: 100, enabled: false)),
                            remote.id: .ok(snapshot([("workspace_limit", 75)]))],
                   look: try JSONDecoder().decode(Look.self, from: Data(#"{"numberSource":"week","markSource":"week"}"#.utf8)), showSpend: true)
        try record("stale one-hour cutoff keeps recent state and removes old state",
                   accounts: all, states: [
                       local.id: .stale(snapshot([("session", 42)], at: runningNow.addingTimeInterval(-3590)), error: "Offline"),
                       remote.id: .stale(snapshot([("weekly_all", 5)], at: runningNow.addingTimeInterval(-3610)), error: "Offline"),
                       gemini.id: .ok(snapshot([("monthly", 80)], at: runningNow.addingTimeInterval(-7200)))
                   ], look: Look(), ages: [local.id.uuidString: 3590, remote.id.uuidString: 3610, gemini.id.uuidString: 7200],
                   note: "Build fetchedAt from the current clock minus the stated age. Output contains only clock-independent display fields.")
        try record("spend uses first enabled currency and exponent", accounts: [remote, local, gemini],
                   states: [remote.id: .ok(snapshot([("weekly_all", 65)], currency: "EUR", used: 250)),
                            local.id: .ok(snapshot([("session", 25)], currency: "EUR", used: 400, exponent: 3)),
                            gemini.id: .ok(snapshot([("session", 55)], used: 900))], look: Look(), showSpend: true)

        let work = OpenRouterKeyConfig(id: "work", source: .managed, nickname: "Work 2", placement: .menuBar)
        let personal = OpenRouterKeyConfig(id: "personal", source: .pasted, nickname: "Personal 1", placement: .menuBar)
        let plain = OpenRouterKeyConfig(id: "plain", source: .managed, nickname: "Plain", placement: .menuBar)
        let failed = OpenRouterKeyConfig(id: "failed", source: .pasted, nickname: "Failed", placement: .menuBar)
        let hiddenKey = OpenRouterKeyConfig(id: "hidden", source: .managed, nickname: "Hidden", placement: .more)
        let missing = OpenRouterKeyConfig(id: "missing", source: .managed, nickname: "Missing 8", placement: .menuBar)
        let rules = [
            SpendRule(id: Vectors.work, scope: .eachKey, threshold: 10),
            SpendRule(id: Vectors.personal, scope: .key("personal"), threshold: 4),
            SpendRule(id: geminiID, scope: .allKeys, threshold: 0.01),
            SpendRule(id: hiddenID, enabled: false, scope: .eachKey, threshold: 0.01),
            SpendRule(id: UUID(uuidString: "EEEEEEEE-0000-0000-0000-000000000005")!, scope: .eachKey, threshold: 0)
        ]
        let routerKeys = [
            OpenRouterKeyUsage(id: "work", label: "Work", limit: 100, limitRemaining: 20, usageDaily: 15),
            OpenRouterKeyUsage(id: "personal", label: "Personal", usageDaily: 4.75),
            OpenRouterKeyUsage(id: "plain", label: "Plain", usage: 5, usageDaily: 1.234),
            OpenRouterKeyUsage(id: "hidden", label: "Hidden", usageDaily: 9),
            OpenRouterKeyUsage(id: "failed", label: "Failed", usageDaily: 9, error: "Offline")
        ]
        let balance = OpenRouterBalance(totalCredits: 100, totalUsage: 57.5)
        func routerCase(_ name: String, kind: String, configs: [OpenRouterKeyConfig], rules: [SpendRule], accountShown: Bool,
                        balanceShown: Bool, age: Double? = nil, message: String? = nil,
                        sampleAges: [String: [Double]] = [:]) throws {
            let router = OpenRouterSnapshot(keys: routerKeys, balance: balance, managementError: message,
                                            fetchedAt: age.map { runningNow.addingTimeInterval(-$0) } ?? now)
            let state: OpenRouterState
            switch kind {
            case "ok": state = .ok(router)
            case "stale": state = .stale(router, error: "Offline")
            case "failed": state = .failed("Can't read — details")
            default: state = .idle
            }
            store.accounts = accountShown ? [local] : []
            store.states = states
            store.settings = Settings()
            store.settings.openRouter.balancePlacement = balanceShown ? .menuBar : .more
            store.openRouterKeys = configs
            store.openRouterState = state
            store.spendRules = rules
            store.openRouterSamples = Dictionary(uniqueKeysWithValues: sampleAges.map { id, ages in
                (id, ages.map { OpenRouterSample(t: runningNow.timeIntervalSince1970 - $0, id: id, u: 2) })
            })
            let ids = configs.map(\.id)
            let percents = ids.compactMap { id in store.openRouterPercent(for: id).map { (id, $0) } }
            vectors.add(name, vectorObject(["operation": "openRouter", "state": kind, "configs": try Vectors.encoded(configs),
                                            "keys": routerKeys.map(routerInput), "rules": try Vectors.encoded(rules),
                                            "balance": ["totalCredits": balance.totalCredits, "totalUsage": balance.totalUsage],
                                            "showBalance": balanceShown, "accounts": try Vectors.encoded(store.accounts),
                                            "sampleAges": sampleAges.isEmpty ? nil : sampleAges,
                                            "sampleUsage": sampleAges.isEmpty ? nil : 2,
                                            "states": Dictionary(uniqueKeysWithValues: store.accounts.compactMap { account in
                                                store.states[account.id].map { (account.id.uuidString, vectorState($0)) }
                                            }), "now": now.timeIntervalSince1970, "fetchedAgeSeconds": age, "managementError": message,
                                            "note": age == nil && sampleAges.isEmpty ? nil
                                                : "Build snapshot or sample times from the current clock minus the stated ages. Output has no clock text."]),
                        ["percent": Dictionary(uniqueKeysWithValues: percents), "tags": AppStore.openRouterTags(for: configs),
                         "summary": AppStore.openRouterSummary(state: state, keyCount: configs.count, showBalance: balanceShown),
                         "texts": store.openRouterMenuBarTexts, "menuBarText": store.menuBarModel.text] as VectorJSON)
        }
        try routerCase("cap before rule ratio, collisions and unavailable rows", kind: "ok",
                       configs: [work, personal, plain, failed, hiddenKey, missing], rules: rules, accountShown: true, balanceShown: true)
        try routerCase("lone uncapped key without account has no tag", kind: "ok", configs: [plain], rules: [], accountShown: false, balanceShown: false)
        try routerCase("lone key with account keeps tag", kind: "ok", configs: [work], rules: [], accountShown: true, balanceShown: false)
        try routerCase("fresh stale state still shows balance", kind: "stale", configs: [], rules: [], accountShown: false, balanceShown: true, age: 30)
        try routerCase("old stale state has no menu bar texts", kind: "stale", configs: [work], rules: rules, accountShown: false, balanceShown: true, age: 3700)
        try routerCase("idle OpenRouter", kind: "idle", configs: [], rules: [], accountShown: false, balanceShown: false)
        try routerCase("failed OpenRouter summary shortens first clause", kind: "failed", configs: [work], rules: [], accountShown: false, balanceShown: false)
        try routerCase("management error summary with healthy pasted key", kind: "ok", configs: [personal], rules: [], accountShown: false,
                       balanceShown: true, message: "Management key expired — update it")
        try routerCase("empty open router summary without balance", kind: "ok", configs: [], rules: [], accountShown: false, balanceShown: false)
        let rollingRules = [
            SpendRule(id: Vectors.work, scope: .eachKey, window: .lastHour, threshold: 8),
            SpendRule(id: Vectors.personal, kind: .capRemaining, scope: .eachKey, threshold: 10)
        ]
        try routerCase("rolling rule ratio and missing history fallback", kind: "ok", configs: [plain, personal],
                       rules: rollingRules, accountShown: false, balanceShown: false, sampleAges: ["plain": [3700, 60]])
        try vectors.finish("menubar", about: "Menu-bar numbers, marks, extra usage, and OpenRouter display.")
    }
}
