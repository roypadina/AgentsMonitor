import Foundation
import XCTest
@testable import AgentsMonitorKit

func vectorAlert(_ alert: Alert) -> VectorJSON {
    vectorObject(["key": alert.key, "title": alert.title, "body": alert.body, "level": alert.level.rawValue,
                  "gauge": alert.gauge.map { g in
                      vectorObject(["percent": g.percent, "threshold": g.threshold, "resetsAt": g.resetsAt?.timeIntervalSince1970,
                                    "value": g.value, "limit": g.limit, "note": g.note])
                  }])
}

func vectorMemory(_ engine: AlertEngine) -> [String: VectorJSON] {
    engine.memory.mapValues {
        vectorObject(["level": $0.level.rawValue, "window": $0.window?.timeIntervalSince1970,
                      "usedMinor": $0.usedMinor, "lastIncreaseAt": $0.lastIncreaseAt?.timeIntervalSince1970])
    }
}

func vectorState(_ state: AccountState, untilText: String? = nil) -> VectorJSON {
    switch state {
    case .idle: return ["kind": "idle"]
    case .notLoggedIn: return ["kind": "notLoggedIn"]
    case .keychainDenied: return ["kind": "keychainDenied"]
    case .needsReauth: return ["kind": "needsReauth"]
    case .needsCredentialsRepaste: return ["kind": "needsCredentialsRepaste"]
    case .rateLimited(let until): return vectorObject(["kind": "rateLimited", "until": untilText == nil ? until.timeIntervalSince1970 : nil])
    case .failed(let error): return ["kind": "failed", "error": error]
    case .ok(let snapshot): return ["kind": "ok", "snapshot": vectorSnapshot(snapshot)]
    case .stale(let snapshot, let error):
        let text = untilText.map { replacement in
            let prefix = "Usage API throttled — retrying "
            return error.hasPrefix(prefix) ? prefix + replacement : error
        } ?? error
        return ["kind": "stale", "snapshot": vectorSnapshot(snapshot), "error": text]
    }
}

final class VectorAlertTests: XCTestCase {
    private let now = Vectors.now

    private struct Step {
        let account: Account
        let state: AccountState
        let now: Date
        let thresholds: AlertThresholds
        let extraUsageAlerts: Bool
    }

    func testAlertVectors() throws {
        var vectors = Vectors()
        let work = Account(id: Vectors.work, name: "Work", kind: .remote)
        let codex = Account(id: Vectors.personal, name: "Personal", kind: .remote, provider: .codex)
        func step(_ state: AccountState, _ account: Account = work, offset: Double = 0,
                  thresholds: AlertThresholds = .init(), extraUsageAlerts: Bool = true) -> Step {
            Step(account: account, state: state, now: now.addingTimeInterval(offset), thresholds: thresholds, extraUsageAlerts: extraUsageAlerts)
        }
        func usage(_ percent: Int, _ reset: Double? = 3600, kind: String = "session", severity: Severity = .normal) -> AccountState {
            .ok(UsageSnapshot(limits: [LimitInfo(kind: kind, group: nil, percent: percent, severity: severity,
                                                resetsAt: reset.map { now.addingTimeInterval($0) }, modelDisplayName: nil, isActive: true)],
                              spend: nil, fetchedAt: now))
        }
        func spend(_ used: Int, cap: Int? = 1000, enabled: Bool = true, percent: Int = 20) -> AccountState {
            .ok(UsageSnapshot(limits: [], spend: SpendInfo(usedMinor: used, limitMinor: cap, exponent: 2, currency: "USD",
                                                          percent: percent, severity: .normal, enabled: enabled), fetchedAt: now))
        }
        try alertSequence("warning, jitter, new window, fall, rise and critical", in: &vectors, steps: [
            step(usage(80)), step(usage(82, 3602), offset: 10), step(usage(82, 3719), offset: 20),
            step(usage(82, 3720), offset: 30), step(usage(79, 3720), offset: 40), step(usage(80, 3720), offset: 50),
            step(usage(95, 3720), offset: 60), step(usage(95, nil), offset: 70), step(usage(95, nil), offset: 80)
        ])
        try alertSequence("a level is held until the limit is clearly below its line or starts again", in: &vectors, steps: [
            step(usage(80)), step(usage(76)), step(usage(80)), step(usage(75)), step(usage(80)),
            step(usage(95)), step(usage(91)), step(usage(95)), step(usage(90)), step(usage(95)),
            step(usage(0, nil)), step(usage(82, 21_600))
        ])
        let higher = AlertThresholds(warning: 85, critical: 95)
        try alertSequence("a line the user moved is armed again", in: &vectors, steps: [
            step(usage(82)), step(usage(83), thresholds: higher), step(usage(86), thresholds: higher), step(usage(84), thresholds: higher),
            step(usage(85), thresholds: higher)
        ])
        try alertSequence("Claude server grades, while other providers use thresholds", in: &vectors, steps:
            Provider.allCases.map { provider in
                var account = work
                account.provider = provider
                return step(usage(72, 3600, kind: provider.rawValue, severity: .critical), account,
                            thresholds: .init(warning: 85, critical: 99))
            } + [
                step(usage(65, 3600, kind: "weekly_scoped", severity: .warning)),
                step(usage(86, 3600, kind: "weekly_all", severity: .normal), codex, thresholds: .init(warning: 85, critical: 99))
            ])
        try alertSequence("Codex session carries into week and month within tolerance", in: &vectors, steps: [
            step(usage(96), codex), step(usage(96, 3601, kind: "weekly_all"), codex),
            step(usage(96, 3700, kind: "monthly"), codex), step(usage(96, 4000, kind: "monthly"), codex)
        ])
        try alertSequence("Codex session without reset does not carry into week", in: &vectors, steps: [
            step(usage(96, nil), codex), step(usage(96, nil, kind: "weekly_all"), codex)
        ])
        let snapshot = UsageSnapshot(limits: [LimitInfo(kind: "session", group: nil, percent: 100, severity: .critical,
                                                       resetsAt: nil, modelDisplayName: nil, isActive: true)], spend: nil, fetchedAt: now)
        try alertSequence("every non-live state skips alerting", in: &vectors, steps: [
            .idle, .notLoggedIn, .keychainDenied, .needsReauth, .needsCredentialsRepaste,
            .rateLimited(until: now.addingTimeInterval(60)), .failed("Offline"), .stale(snapshot, error: "Offline")
        ].map { step($0) })
        try alertSequence("extra usage baseline, burst, flat, continued, re-armed at 30 minutes, fall and restart", in: &vectors, steps: [
            step(spend(100)), step(spend(120), offset: 5), step(spend(120), offset: 10),
            step(spend(130), offset: 100), step(spend(150), offset: 1900), step(spend(10), offset: 1910),
            step(spend(20, percent: 95), offset: 1920)
        ])
        try alertSequence("no cap, disabled spend, and switched-off burst alerts", in: &vectors, steps: [
            step(spend(100, cap: nil)), step(spend(200, cap: nil), offset: 10),
            step(spend(300, enabled: false), offset: 1810),
            step(spend(400, percent: 95), offset: 1820, extraUsageAlerts: false),
            step(spend(500, cap: nil), offset: 1830)
        ])
        try alertSequence("extra usage spent while its alert was off is not reported later", in: &vectors, steps: [
            step(spend(100)), step(spend(4100), offset: 300, extraUsageAlerts: false), step(spend(4100), offset: 600),
            step(spend(4200), offset: 900), step(spend(4300), offset: 1200)
        ])
        try vectors.finish("alerts", about: "Account alerts per poll and de-duplication memory after each sequence.")
    }

    private func alertSequence(_ name: String, in vectors: inout Vectors, steps: [Step]) throws {
        var engine = AlertEngine()
        var input: [VectorJSON] = []
        var output: [[VectorJSON]] = []
        for step in steps {
            engine.thresholds = step.thresholds
            engine.extraUsageAlerts = step.extraUsageAlerts
            input.append(["account": try Vectors.encoded(step.account), "state": vectorState(step.state),
                          "now": step.now.timeIntervalSince1970, "thresholds": try Vectors.encoded(step.thresholds),
                          "extraUsageAlerts": step.extraUsageAlerts])
            output.append(engine.evaluate(account: step.account, state: step.state, now: step.now).map(vectorAlert))
        }
        vectors.add(name, ["steps": input], ["steps": output, "memory": vectorMemory(engine)] as VectorJSON)
    }

    func testSpendRuleVectors() throws {
        var vectors = Vectors()
        let now = vectorDate(1_798_761_599)
        let samples = [OpenRouterSample(t: 100, id: "work", u: 4), OpenRouterSample(t: 150, id: "work", u: 7),
                       OpenRouterSample(t: 200, id: "work", u: 10)]
        for (name, history, since, current): (String, [OpenRouterSample], Double, Double) in [
            ("latest baseline at cutoff", samples, 150, 12), ("partial baseline", samples, 90, 12),
            ("counter reset", samples, 90, 2), ("flat counter", samples, 210, 10), ("no samples", [], 90, 12)
        ] {
            let spent = openRouterSpent(samples: history, since: vectorDate(since), nowUsage: current, maxGap: .infinity)
            vectors.add(name, ["operation": "openRouterSpent", "samples": try Vectors.encoded(history),
                               "since": since, "nowUsage": current],
                        vectorObject(["usd": spent?.usd, "partial": spent?.partial]))
        }
        for (name, history, current, gap): (String, [OpenRouterSample], Double, Double) in [
            ("gap before the cutoff starts from the first sample after it", samples, 12, 40),
            ("gap at the limit still counts", samples, 12, 50), ("gap with no sample since counts nothing", [samples[0]], 12, 40)
        ] {
            let spent = openRouterSpent(samples: history, since: vectorDate(140), nowUsage: current, maxGap: gap)
            vectors.add(name, ["operation": "openRouterSpent", "samples": try Vectors.encoded(history),
                               "since": 140, "nowUsage": current, "maxGap": gap],
                        vectorObject(["usd": spent?.usd, "partial": spent?.partial]))
        }
        for window in SpendWindow.allCases {
            vectors.add("window \(window.rawValue)", ["operation": "window", "window": window.rawValue, "now": now.timeIntervalSince1970],
                        vectorObject(["start": window.start(now: now).timeIntervalSince1970, "length": window.length,
                                      "label": window.label, "phrase": window.phrase, "isRolling": window.isRolling,
                                      "maxSampleGap": window.isRolling ? window.maxSampleGap : nil]))
        }
        func id(_ number: Int) -> UUID {
            UUID(uuidString: String(format: "CCCCCCCC-0000-0000-0000-%012d", number))!
        }
        let rules = [
            SpendRule(id: id(1), scope: .allKeys, threshold: 10),
            SpendRule(id: id(2), scope: .eachKey, window: .lastHour, threshold: 4, level: .critical),
            SpendRule(id: id(3), scope: .key("work"), window: .last24h, threshold: 5),
            SpendRule(id: id(4), kind: .capRemaining, scope: .allKeys, unit: .percent, threshold: 25),
            SpendRule(id: id(5), kind: .capRemaining, scope: .key("personal"), threshold: 2.5),
            SpendRule(id: id(6), kind: .balance, threshold: 10, level: .critical),
            SpendRule(id: id(7), enabled: false, threshold: 0),
            SpendRule(id: id(8), scope: .key("missing"), threshold: 1),
            SpendRule(id: id(9), scope: .allKeys, window: .last24h, threshold: 5)
        ]
        let names = ["work": "Work", "personal": "Personal"]
        func name(_ id: String) -> String { names[id] ?? id }
        for (i, rule) in rules.enumerated() {
            vectors.add("summary \(i + 1): \(rule.kind.rawValue)", ["operation": "summary", "rule": try Vectors.encoded(rule), "names": names],
                        rule.summary(names: name))
        }
        var engine = AlertEngine()
        var input: [VectorJSON] = []
        var output: [[VectorJSON]] = []
        let polls: [(Double, Double, Double, Double?, Double?, Double?, Double?)] = [
            (0, 6, 4, 25, 2.5, 4, 10), (0.25, 9, 5, 20, 2, 6, 8),
            (2, 9, 5, 20, 2, 6, 8), (3, 1, 2, 40, nil, 2, 20), (4, 7, 5, 20, 2, 6, 9), (5, 2, 1, nil, nil, nil, nil)
        ]
        for (offset, workDay, personalDay, workLeft, personalLeft, rolling, balance) in polls {
            let at = now.addingTimeInterval(offset)
            let keys = [
                OpenRouterKeyUsage(id: "work", label: "Work", limit: 100, limitRemaining: workLeft, limitReset: "daily", usageDaily: workDay),
                OpenRouterKeyUsage(id: "personal", label: "Personal", usageDaily: personalDay, budget: personalLeft.map {
                    OpenRouterBudget(scope: "key", limitUSD: 10, spendUSD: 10 - $0, remainingUSD: $0, resetInterval: "monthly", resetsAt: nil)
                }),
                OpenRouterKeyUsage(id: "failed", label: "Failed", limit: 10, limitRemaining: 0, usageDaily: 100, error: "Offline"),
                OpenRouterKeyUsage(id: "zero", label: "Zero", limit: 0, limitRemaining: 0)
            ]
            let values: [String: [String: Double]] = rolling.map { ["work": ["lastHour": $0, "last24h": $0]] } ?? [:]
            let snapshot = OpenRouterSnapshot(keys: keys, balance: balance.map { OpenRouterBalance(totalCredits: $0, totalUsage: 0) }, fetchedAt: at)
            let keyInputs = try keys.map { key in
                vectorObject(["id": key.id, "label": key.label, "limit": key.limit, "limitRemaining": key.limitRemaining,
                              "limitReset": key.limitReset, "usageDaily": key.usageDaily, "error": key.error,
                              "budget": try key.budget.map(Vectors.encoded)])
            }
            input.append(vectorObject(["now": at.timeIntervalSince1970, "keys": keyInputs, "rolling": values, "balanceUSD": balance]))
            output.append(engine.evaluateSpendRules(rules, snapshot: snapshot, displayName: name,
                                                   spent: { values[$0]?[$1.rawValue] }, now: at).map(vectorAlert))
        }
        vectors.add("all scopes, threshold equality, missing data, calendar rollover and re-arm",
                    ["operation": "evaluate", "rules": try Vectors.encoded(rules), "names": names, "steps": input],
                    ["steps": output, "memory": vectorMemory(engine)] as VectorJSON)
        var allKeys = AlertEngine()
        let all = SpendRule(id: id(10), scope: .allKeys, threshold: 20)
        let hour = SpendRule(id: id(11), scope: .allKeys, window: .lastHour, threshold: 5)
        input = []; output = []
        // work today, personal today, personal's error, the last hour of each
        let reads: [(Double, Double, String?, Double, Double)] = [
            (15, 10, nil, 3, 3), (15, 10, "Offline", 3, 3), (15, 10, nil, 3, 3), (4, 3, "Offline", 1, 1), (15, 10, nil, 3, 3),
            (25, 0, "Offline", 6, 0)
        ]
        for (workDay, personalDay, error, workHour, personalHour) in reads {
            let keys = [OpenRouterKeyUsage(id: "work", label: "Work", usageDaily: workDay),
                        OpenRouterKeyUsage(id: "personal", label: "Personal", usageDaily: personalDay, error: error)]
            let values: [String: [String: Double]] = ["work": ["lastHour": workHour], "personal": ["lastHour": personalHour]]
            input.append(["now": now.timeIntervalSince1970, "rolling": values, "keys": keys.map {
                vectorObject(["id": $0.id, "label": $0.label, "usageDaily": $0.usageDaily, "error": $0.error]) }])
            output.append(allKeys.evaluateSpendRules([all, hour], snapshot: OpenRouterSnapshot(keys: keys, balance: nil, fetchedAt: now),
                                                     displayName: name, spent: { values[$0]?[$1.rawValue] }, now: now).map(vectorAlert))
        }
        vectors.add("all keys while one key can't be read", ["operation": "evaluate", "rules": try Vectors.encoded([all, hour]), "names": names, "steps": input],
                    ["steps": output, "memory": vectorMemory(allKeys)] as VectorJSON)
        try vectors.finish("spend-rules", about: "Spend-rule summaries and evaluation, UTC windows and rolling counter baselines.")
    }
}
