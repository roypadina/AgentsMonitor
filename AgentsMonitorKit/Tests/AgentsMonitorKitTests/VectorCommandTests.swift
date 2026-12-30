import Foundation
import XCTest
@testable import AgentsMonitorKit

final class VectorCommandTests: XCTestCase {
    @MainActor
    func testCommandVectors() async throws {
        let now = commandVectorNow
        let home = "/fixture/home"
        let folder = "/fixture/home/projects"
        let addedID = UUID(uuidString: "CCCCCCCC-0000-0000-0000-000000000003")!
        let groupID = UUID(uuidString: "DDDDDDDD-0000-0000-0000-000000000004")!
        let ruleID = UUID(uuidString: "EEEEEEEE-0000-0000-0000-000000000005")!
        let router = KeyRef(.openRouter, "fixture-router")
        let routerTwo = KeyRef(.openRouter, "fixture-secondary")
        let anthropic = KeyRef(.anthropic, "fixture-anthropic")
        let snapshot = commandSnapshot(at: now.addingTimeInterval(-90), used: 40, reset: now.addingTimeInterval(7_500))
        var base = CommandState(version: "1.0", savedAt: now.addingTimeInterval(-65))
        base.lastAt = now.addingTimeInterval(-90)
        base.settings["alerts.ntfyToken"] = .secret(false)
        base.settings["alerts.ntfyTopic"] = .secret(true)
        base.settings["app.openAtLogin"] = .bool(false)
        base.settings["app.usageData"] = .bool(false)
        base.settingsPath = "~/settings.plist"
        var one = CommandState.Profile(account: Account(id: Vectors.work, name: "runner@example.invalid",
                                                        kind: .local(configDirPath: home + "/.claude-work")), home: home)
        one.numbers = .init(snapshot)
        one.state = .ok
        var two = CommandState.Profile(account: Account(id: Vectors.personal, name: "Secondary",
                                                        kind: .local(configDirPath: "/outside/codex"), provider: .codex), home: home)
        two.numbers = .init(commandSnapshot(at: now, used: 90, reset: now.addingTimeInterval(4_000)))
        two.state = .ok
        var accounts = base
        accounts.accounts = [one, two]

        var spend = base
        var key = CommandState.Key(ref: router, name: "Build", placement: .popover, counted: true)
        key.today = 1.234567
        key.week = 2
        key.month = 5
        key.outsideName = "Remote\nname\t"
        key.error = "Remote error\n| supplied by service"
        spend.keys = [key, .init(ref: routerTwo, name: nil, placement: .hidden, counted: false),
                      .init(ref: anthropic, name: nil, placement: .more, counted: true)]
        spend.sources = .init(openRouter: .ok, anthropic: .waiting)
        spend.balance = 12.5
        spend.managementKeySet = true
        spend.totals = [SpendGroup(id: groupID, name: "Build total", members: [router, anthropic])]
        spend.rules = [SpendRule(id: ruleID, scope: .key(router.id))]

        var vectors = Vectors()
        func vector(_ name: String, _ args: [String], _ state: CommandState? = base, exit: Int32 = 0, live: Bool = true,
                    allow: Bool = false, input: String? = nil, kept: Bool? = false, history: [UsageSample] = [],
                    folderAccount: Account? = nil, stale: Bool = false, failSwitch: Bool = false) async throws {
            var state = state
            if allow { state?.settings["commands.allowProtected"] = .bool(true) }
            let host = state.flatMap { live ? CommandFixtureHost($0, home: home, now: now) : nil }
            host?.kept = kept
            host?.folderAccount = folderAccount
            host?.changeWhileReadingFolder = stale
            host?.failSwitch = failSwitch
            let call = CommandCall(args: args, input: input, folder: folder)
            let answer = await CommandEngine(makeID: { addedID }).run(call, state: state, history: history, now: now, home: home, host: host)
            XCTAssertEqual(answer.exit, exit, name + ": " + answer.err)
            let before = try state.map { try Vectors.json($0.encode()) } ?? NSNull()
            let after = try (host?.state() ?? state).map { try Vectors.json($0.encode()) } ?? NSNull()
            let inputs: VectorJSON = [
                "state": before, "now": now.timeIntervalSince1970, "generatedIds": [addedID.uuidString],
                "args": args, "input": input.map { $0 as Any } ?? NSNull(), "history": try Vectors.encoded(history),
                "home": home, "folder": folder, "running": live, "ownLoginKept": kept.map { $0 as Any } ?? NSNull(),
                "folderAccount": try folderAccount.map { try Vectors.encoded($0) } ?? NSNull(),
                "changeWhileReadingFolder": stale, "failSwitch": failSwitch
            ]
            vectors.add(name, inputs, ["out": answer.out, "err": answer.err, "exit": answer.exit, "stateAfter": after])
        }

        try await vector("help-default", [])
        try await vector("help-accounts", ["accounts", "--help"])
        try await vector("help-history", ["history", "--help"])
        try await vector("version", ["--version"])
        try await vector("wrong-verb", ["unknown", "--json"], exit: 2)
        try await vector("wrong-subcommand", ["settings", "unknown"], exit: 2)
        try await vector("unknown-option", ["room", "--wrong"], exit: 2)
        try await vector("option-not-for-verb", ["status", "--emails", "--json"], exit: 2)
        try await vector("repeated-option", ["room", "--min=20", "--min", "20", "--json"], exit: 2)
        try await vector("missing-option-value", ["room", "--min", "--json"], exit: 2)
        try await vector("flag-with-value", ["room", "--emails=true"], exit: 2)
        try await vector("too-many-words", ["status", "stray"], exit: 2)
        try await vector("not-running", ["refresh", "--json"], base, exit: 3, live: false)
        try await vector("no-saved-state", ["status"], nil, exit: 3, live: false)
        var wrong = base
        wrong.v = 2
        try await vector("saved-state-version", ["status", "--json"], wrong, exit: 3, live: false)
        try await vector("status-text", ["status"], accounts)
        try await vector("status-json", ["status", "--json"], accounts)
        try await vector("status-closed", ["status", "--json"], accounts, live: false)
        try await vector("room-text", ["room"], accounts)
        try await vector("room-saved-age", ["room"], accounts, live: false)
        try await vector("room-closed-json", ["room", "--json"], accounts, live: false)
        try await vector("room-minimum", ["room", "--min=50", "--json"], accounts)
        try await vector("room-provider-emails", ["room", "--emails", "--provider", "CLAUDE", "--json"], accounts)
        try await vector("room-invalid-minimum", ["room", "--min", "-1", "--json"], accounts, exit: 1)
        try await vector("room-invalid-provider", ["room", "--provider", "other"], accounts, exit: 1)
        try await vector("accounts-default-text", ["accounts"], accounts)
        try await vector("accounts-list-json", ["accounts", "list", "--emails", "--json"], accounts)
        try await vector("account-show-private", ["accounts", "show", "RUNNER@EXAMPLE.INVALID", "--json"], accounts)
        try await vector("account-show-missing", ["accounts", "show", "absent@example.invalid"], accounts, exit: 1)
        var matching = accounts
        matching.accounts[1].name = one.name
        try await vector("account-show-ambiguous", ["accounts", "show", one.name, "--json"], matching, exit: 1)
        try await vector("account-prefix-too-short", ["accounts", "show", "aaa"], accounts, exit: 1)

        let outcomes: [(String, CommandState.AccountStatus, CommandState.Numbers?)] = [
            ("waiting", .waiting, nil), ("signed-out", .signedOut, nil), ("refused", .refused, nil),
            ("needs-sign-in", .needsSignIn, nil), ("paused", .paused, one.numbers), ("failed", .failed, nil),
            ("stale", .stale, one.numbers), ("old-numbers", .ok, .init(commandSnapshot(at: now.addingTimeInterval(-601)))),
            ("future-numbers", .ok, .init(commandSnapshot(at: now.addingTimeInterval(1)))),
            ("no-window", .ok, .init(commandSnapshot(at: now, kind: "weekly_scoped"))),
            ("full", .ok, .init(commandSnapshot(at: now, used: 100, reset: now.addingTimeInterval(100)))),
            ("full-no-reset", .ok, .init(commandSnapshot(at: now, used: 100))),
            ("workspace-limit", .ok, .init(commandSnapshot(at: now, blocked: true)))
        ]
        for (why, tag, numbers) in outcomes {
            var state = base
            var profile = one
            profile.state = tag
            profile.numbers = numbers
            profile.retryAt = tag == .paused ? now.addingTimeInterval(100) : nil
            state.accounts = [profile]
            try await vector("room-why-" + why, ["room", "--json"], state)
        }
        var outside = accounts
        var odd = commandSnapshot(at: now, kind: "odd\u{1B}\nkind", model: "Provider\u{7} model\nNext line")
        odd.plan = "plan\r\nline"
        odd.notes = ["note\n\tline"]
        outside.accounts[0].numbers = .init(odd)
        outside.accounts[0].error = commandOutside("error\u{1B}\nNext line")
        try await vector("outside-text", ["accounts", "show", "aaaa"], outside)
        try await vector("outside-json", ["accounts", "show", "aaaa", "--json"], outside)
        let history = [-900.0, -1_800, -450, -7_200, 50, -91 * 86_400].enumerated().map {
            UsageSample(account: one.id, snapshot: commandSnapshot(at: now, used: 10 + $0.offset * 5),
                        at: now.addingTimeInterval($0.element))
        }
        let rising = [
            UsageSample(account: one.id, snapshot: commandSnapshot(at: now, used: 10), at: now.addingTimeInterval(-1_800)),
            UsageSample(account: one.id, snapshot: commandSnapshot(at: now, used: 40), at: now)
        ]
        try await vector("room-with-projection", ["room", "--json"], accounts, history: rising)
        try await vector("history-text", ["history", "aaaa", "--since", "7d"], accounts, history: history)
        try await vector("history-hour", ["history", "aaaa", "--every", "hour", "--json"], accounts, history: history)
        try await vector("history-day", ["history", "aaaa", "--every=day", "--since", "2001-01-01", "--json"], accounts, live: false, history: history)
        try await vector("history-outside-model", ["history", "aaaa", "--json"], accounts,
                         history: [UsageSample(account: one.id, snapshot: odd, at: now)])
        try await vector("history-bad-bucket", ["history", "aaaa", "--every", "week"], accounts, exit: 1)
        try await vector("history-bad-since", ["history", "aaaa", "--since", "yesterday"], accounts, exit: 1)
        try await vector("alerts-text", ["alerts"], outside)
        try await vector("alerts-json", ["alerts", "--json"], accounts)
        try await vector("keys-text", ["keys"], spend)
        try await vector("keys-json", ["keys", "list", "--json"], spend)
        try await vector("totals-list", ["totals", "list", "--json"], spend)
        try await vector("rules-list", ["rules", "list", "--json"], spend)

        try await vector("settings-list", ["settings", "list"])
        try await vector("settings-describe-all", ["settings", "describe", "--json"])
        try await vector("settings-describe-one", ["settings", "describe", "LOOK.NUMBERFOLLOWS"])
        try await vector("settings-get", ["settings", "get", "app.pollSeconds"])
        try await vector("settings-get-secret", ["settings", "get", "alerts.ntfyToken", "--json"])
        try await vector("settings-path", ["settings", "path", "--json"])
        try await vector("settings-nearest", ["settings", "get", "app.pollSecond", "--json"], exit: 1)
        try await vector("settings-missing-app-switch", ["settings", "get", "app.updateChecks"], exit: 1)
        try await vector("settings-set-and-validate-together", ["settings", "set", "alerts.warningPercent", "90", "alerts.criticalPercent", "95", "--json"], allow: true)
        try await vector("settings-protected-atomic", ["settings", "set", "app.pollSeconds", "60", "alerts.warningPercent", "85", "--json"], exit: 1)
        try await vector("settings-protected-dry-run", ["settings", "set", "app.usageData", "on", "--dry-run"])
        try await vector("settings-no-change", ["settings", "set", "alerts.warning", "on", "--json"])
        try await vector("settings-invalid", ["settings", "set", "look.cardGap", "999"], exit: 1)
        try await vector("settings-invalid-thresholds", ["settings", "set", "alerts.warningPercent", "95", "alerts.criticalPercent", "92"], exit: 1, allow: true)
        try await vector("settings-repeated-key", ["settings", "set", "app.pollSeconds", "60", "APP.POLLSECONDS", "180"], exit: 2)
        try await vector("settings-read-only", ["settings", "set", "commands.allowProtected", "true"], exit: 1, allow: true)
        try await vector("settings-secret-set", ["settings", "set", "keys.ntfyTopic", "made-up", "--json"], exit: 1, allow: true)
        try await vector("settings-number-account", ["settings", "set", "look.numberFollows", "BBBB", "--json"], accounts)
        try await vector("settings-login-alone", ["settings", "set", "app.openAtLogin", "on", "app.providerColors", "off"], exit: 1)
        try await vector("settings-login-change", ["settings", "set", "app.openAtLogin", "on"])
        try await vector("settings-login-failed", ["settings", "set", "app.openAtLogin", "on", "--json"], exit: 1, failSwitch: true)
        try await vector("settings-server", ["settings", "set", "alerts.ntfyServer", "https://alerts.example.invalid", "--json"], allow: true)
        var token = base
        token.settings["alerts.ntfyToken"] = .secret(true)
        try await vector("settings-server-with-token", ["settings", "set", "alerts.ntfyServer", "https://alerts.example.invalid"], token, exit: 1, allow: true)
        token.settings["alerts.ntfyToken"] = .secret(nil)
        try await vector("settings-server-unknown-token", ["settings", "set", "alerts.ntfyServer", "https://alerts.example.invalid", "--dry-run"], token, exit: 1, allow: true)
        try await vector("settings-server-with-topic-path", ["settings", "set", "alerts.ntfyServer", "https://alerts.example.invalid/secret"], exit: 1, allow: true)
        try await vector("settings-reset-one", ["settings", "reset", "app.usageData"], exit: 1)
        try await vector("settings-reset-all-no-yes", ["settings", "reset", "--all"], exit: 2)
        try await vector("settings-reset-all", ["settings", "reset", "--all", "--yes", "--json"], allow: true)
        var loginReset = base
        loginReset.settings["app.openAtLogin"] = .bool(true)
        try await vector("settings-reset-all-login-separate", ["settings", "reset", "--all", "--yes"], loginReset, exit: 1, allow: true)
        try await vector("settings-reset-secret", ["settings", "reset", "keys.anthropicConnected"], exit: 1)

        try await vector("refresh-unwaited", ["refresh", "--json"])
        try await vector("refresh-waited", ["refresh", "--wait", "--json"])
        try await vector("refresh-preview", ["refresh", "--dry-run"])
        var recent = base
        recent.lastAt = now.addingTimeInterval(-19)
        try await vector("refresh-floor", ["refresh", "--json"], recent)
        recent.refreshing = true
        try await vector("refresh-running", ["refresh", "--json"], recent)
        var paused = accounts
        for index in paused.accounts.indices { paused.accounts[index].retryAt = now.addingTimeInterval(60) }
        try await vector("refresh-all-paused", ["refresh", "--json"], paused)

        let folderLogin = Account(id: addedID, name: "new@example.invalid", kind: .local(configDirPath: home + "/.claude-new"))
        try await vector("account-add", ["accounts", "add", "../../home/.claude-new", "--name", "New", "--json"], accounts, folderAccount: folderLogin)
        try await vector("account-add-wait-free-preview", ["accounts", "add", "~/.claude-new", "--dry-run"], accounts, folderAccount: folderLogin)
        try await vector("account-add-changed", ["accounts", "add", "~/.claude-new", "--json"], accounts, exit: 1, folderAccount: folderLogin, stale: true)
        try await vector("account-add-no-login", ["accounts", "add", "~/.claude-empty"], accounts, exit: 1)
        try await vector("account-add-invalid-provider", ["accounts", "add", "~/wrong", "--provider", "other"], accounts, exit: 1)
        try await vector("account-add-gemini", ["accounts", "add", "~/gem", "--provider", "gemini"], accounts, exit: 1)
        try await vector("account-add-existing", ["accounts", "add", "~/.claude-new"], accounts, exit: 1,
                         folderAccount: Account(id: addedID, name: one.name, kind: .local(configDirPath: home + "/.claude-new")))
        try await vector("account-rename-email-private", ["accounts", "rename", "aaaa", "another@example.invalid", "--json"], accounts)
        try await vector("account-rename-end-options", ["accounts", "rename", "bbbb", "--", "--Name"], accounts)
        try await vector("account-rename-blank", ["accounts", "rename", "aaaa", " "], accounts, exit: 1)
        try await vector("account-move-to", ["accounts", "move", "aaaa", "--to", "2", "--json"], accounts)
        try await vector("account-move-first", ["accounts", "move", "bbbb", "--first"], accounts)
        try await vector("account-move-last", ["accounts", "move", "aaaa", "--last"], accounts)
        try await vector("account-move-before", ["accounts", "move", "bbbb", "--before", "aaaa"], accounts)
        try await vector("account-move-after", ["accounts", "move", "aaaa", "--after", "bbbb"], accounts)
        try await vector("account-move-out-of-range", ["accounts", "move", "aaaa", "--to", "0"], accounts, exit: 1)
        try await vector("account-move-multiple", ["accounts", "move", "aaaa", "--first", "--last"], accounts, exit: 2)
        try await vector("account-set-ntfy-protected", ["accounts", "set", "aaaa", "--ntfy-alerts", "on", "--show-in", "hidden"], accounts, exit: 1)
        try await vector("account-set-protected", ["accounts", "set", "aaaa", "--desktop-alerts", "off", "--ntfy-alerts", "on", "--json"], accounts, allow: true)
        try await vector("account-set-invalid-placement", ["accounts", "set", "aaaa", "--show-in", "menuBar"], accounts, exit: 1)
        try await vector("account-set-invalid-switch", ["accounts", "set", "aaaa", "--ntfy-alerts", "maybe"], accounts, exit: 1)
        try await vector("account-remove-missing-yes", ["accounts", "remove", "aaaa"], accounts, exit: 2)
        try await vector("account-remove-protected", ["accounts", "remove", "aaaa", "--yes"], accounts, exit: 1)
        try await vector("account-remove-kept-login", ["accounts", "remove", "aaaa", "--yes"], accounts, exit: 1, allow: true, kept: true)
        try await vector("account-remove-unknown-login", ["accounts", "remove", "aaaa", "--yes"], accounts, exit: 1, allow: true, kept: nil)
        var own = accounts
        own.accounts[0].folder = nil
        own.accounts[0].name = "Own sign-in"
        try await vector("account-add-needs-matching-in-app", ["accounts", "add", "~/.claude-new"], own, exit: 1,
                         folderAccount: folderLogin)
        try await vector("account-remove-own", ["accounts", "remove", "aaaa", "--yes"], own, exit: 1, allow: true)
        try await vector("account-remove", ["accounts", "remove", "aaaa", "--yes", "--json"], accounts, allow: true)

        try await vector("keys-rename", ["keys", "rename", "Build", "New name", "--json"], spend)
        try await vector("keys-clear", ["keys", "rename", router.string, "--clear"], spend)
        try await vector("keys-do-not-match-service-name", ["keys", "rename", key.outsideName!, "New name"], spend, exit: 1)
        try await vector("keys-ambiguous-ref", ["keys", "rename", "or:fixture-", "New name", "--json"], spend, exit: 1)
        try await vector("keys-rename-anthropic", ["keys", "rename", anthropic.string, "New name"], spend, exit: 1)
        try await vector("keys-move", ["keys", "move", router.string, "--last", "--json"], spend)
        try await vector("keys-move-anthropic", ["keys", "move", anthropic.string, "--last"], spend, exit: 1)
        try await vector("keys-move-relative-anthropic", ["keys", "move", router.string, "--after", anthropic.string], spend, exit: 1)
        try await vector("keys-set", ["keys", "set", router.string, anthropic.string, "--show-in", "hidden", "--json"], spend)
        try await vector("keys-set-anthropic-no-icon", ["keys", "set", router.string, anthropic.string, "--show-in", "icon"], spend, exit: 1)
        try await vector("keys-set-counted-off", ["keys", "set", router.string, "--counted", "off"], spend, exit: 1)
        try await vector("keys-set-repeat-ref", ["keys", "set", router.string, "build", "--counted", "on"], spend, exit: 2)
        try await vector("totals-add", ["totals", "add", "Test", "--keys", router.string + "," + anthropic.string, "--when-collapsed", "off"], spend)
        try await vector("totals-edit", ["totals", "edit", "dddd", "--name", "Renamed", "--when-collapsed=off", "--json"], spend)
        try await vector("totals-edit-removing", ["totals", "edit", "dddd", "--keys", router.string], spend, exit: 1)
        try await vector("totals-edit-empty", ["totals", "edit", "dddd", "--keys=", "--json"], spend, allow: true)
        try await vector("totals-remove-protected", ["totals", "remove", "dddd", "--yes"], spend, exit: 1)
        try await vector("totals-remove", ["totals", "remove", "dddd", "--yes"], spend, allow: true)
        try await vector("rules-add", ["rules", "add", "--amount", "9.1257", "--unit", "percent", "--kind", "cap-remaining", "--json"], spend, allow: true)
        try await vector("rules-add-balance", ["rules", "add", "--kind", "balance", "--amount", "9", "--level", "critical"], spend, allow: true)
        try await vector("rules-add-protected", ["rules", "add", "--amount", "9"], spend, exit: 1)
        try await vector("rules-amount-required", ["rules", "add", "--kind", "spend"], spend, exit: 2)
        try await vector("rules-amount-finite", ["rules", "add", "--amount", "nan"], spend, exit: 1)
        try await vector("rules-amount-positive", ["rules", "add", "--amount", "0"], spend, exit: 1)
        try await vector("rules-balance-needs-key", ["rules", "add", "--kind", "balance", "--amount", "9"], base, exit: 1)
        try await vector("rules-balance-no-scope", ["rules", "add", "--kind", "balance", "--scope", "each", "--amount", "9"], spend, exit: 1)
        try await vector("rules-cap-no-all", ["rules", "add", "--kind", "cap-remaining", "--scope", "all", "--amount", "9"], spend, exit: 1)
        try await vector("rules-cap-no-window", ["rules", "add", "--kind", "cap-remaining", "--window", "utcDay", "--amount", "9"], spend, exit: 1)
        try await vector("rules-spend-no-percent", ["rules", "add", "--unit", "percent", "--amount", "9"], spend, exit: 1)
        try await vector("rules-unknown-kind", ["rules", "add", "--kind", "rate", "--amount", "9"], spend, exit: 1)
        try await vector("rules-unknown-window", ["rules", "add", "--window", "utcYear", "--amount", "9"], spend, exit: 1)
        try await vector("rules-unknown-unit", ["rules", "add", "--unit", "credits", "--amount", "9"], spend, exit: 1)
        try await vector("rules-unknown-level", ["rules", "add", "--level", "low", "--amount", "9"], spend, exit: 1)
        try await vector("rules-openrouter-only", ["rules", "add", "--scope", anthropic.string, "--amount", "9"], spend, exit: 1)
        try await vector("rules-edit-protected", ["rules", "edit", "eeee", "--amount", "9"], spend, exit: 1)
        try await vector("rules-edit", ["rules", "edit", "eeee", "--window", "lastHour", "--amount", "9", "--json"], spend, allow: true)
        try await vector("rules-disable-protected", ["rules", "disable", "eeee"], spend, exit: 1)
        try await vector("rules-disable", ["rules", "disable", "eeee"], spend, allow: true)
        var disabled = spend
        disabled.rules[0].enabled = false
        try await vector("rules-enable-protected", ["rules", "enable", "eeee"], disabled, exit: 1)
        try await vector("rules-enable", ["rules", "enable", "eeee", "--json"], disabled, allow: true)
        try await vector("rules-remove", ["rules", "remove", "eeee", "--yes"], spend, allow: true)
        try await vector("rules-remove-protected", ["rules", "remove", "eeee", "--yes"], spend, exit: 1)

        var incoming = Settings()
        incoming.thresholds.warning = 85
        let imported = Account(id: addedID, name: "Portable", kind: .local(configDirPath: home + "/.claude-import"))
        let bytes = try AccountFile.export(accounts: [imported], settings: incoming, home: home,
                                           folderFacts: [".claude-import": .missing]).text
        try await vector("settings-export-stdout", ["settings", "export", "-"], accounts)
        try await vector("settings-export-preview", ["settings", "export", "account.json", "--dry-run", "--json"], accounts)
        try await vector("settings-export-no-force", ["settings", "export", "account.json", "--force"], accounts, exit: 2)
        try await vector("settings-import-no-yes", ["settings", "import", "-"], exit: 2)
        try await vector("settings-import-no-data", ["settings", "import", "-", "--yes", "--json"], exit: 1)
        try await vector("settings-import-invalid-file", ["settings", "import", "-", "--yes"], exit: 1, input: "not an account file")
        try await vector("settings-import-preview", ["settings", "import", "-", "--dry-run", "--json"], input: bytes)
        try await vector("settings-import-protected", ["settings", "import", "-", "--yes", "--json"], exit: 1, input: bytes)
        try await vector("settings-import-allowed", ["settings", "import", "-", "--yes"], allow: true, input: bytes)
        try await vector("settings-import-accounts-only", ["settings", "import", "-", "--accounts-only", "--yes"], input: bytes)
        try vectors.finish("commands", about: "Exact agents-monitor stdout, stderr and exit code, with the safe state after the call")
    }
}

let commandVectorNow = Date(timeIntervalSince1970: 1_798_614_000)

func commandSnapshot(at: Date, used: Int = 20, reset: Date? = nil, kind: String = "session", model: String? = nil,
                     blocked: Bool = false) -> UsageSnapshot {
    var snapshot = UsageSnapshot(limits: [LimitInfo(kind: kind, group: nil, percent: used, severity: .normal, resetsAt: reset,
                                                    modelDisplayName: model, isActive: true)], spend: nil, fetchedAt: at)
    if blocked { snapshot.workspaceBlocked = true }
    return snapshot
}

@MainActor
final class CommandFixtureHost: CommandHost {
    var current: CommandState
    let home: String
    let now: Date
    var kept: Bool? = false
    var folderAccount: Account?
    var changeWhileReadingFolder = false
    var failSwitch = false
    var requests = 0

    init(_ current: CommandState, home: String, now: Date) {
        self.current = current
        self.home = home
        self.now = now
    }

    func state() -> CommandState { current }

    func commit(_ change: CommandChange) async throws {
        if failSwitch { throw CocoaError(.featureUnsupported) }
        current = change.after
    }

    func refresh() async { current.lastAt = now }

    func requestRefresh() -> Task<Void, Never> {
        requests += 1
        current.lastAt = now
        return Task {}
    }

    func readFolder(_ path: String, provider: Provider) async throws -> Account? {
        if changeWhileReadingFolder { current.settings["alerts.enabled"] = .bool(false) }
        return folderAccount
    }

    func ownLoginKept(_ accountID: UUID) async -> Bool? { kept }

    func planImport(_ file: AccountFile, choices: AccountImportChoices) throws -> AccountImportPlan {
        AccountImportPlan(file: file, accounts: realAccounts, settings: realSettings, home: home,
                          folderFacts: Dictionary(file.accounts.compactMap(\.folder).map { ($0, .missing) },
                                                  uniquingKeysWith: { first, _ in first }), choices: choices)
    }

    func applyImport(_ plan: AccountImportPlan, makeID: () -> UUID) throws {
        let staged = plan.materialize(id: makeID)
        current.accounts = staged.accounts.map { account in
            var profile = current.accounts.first(where: { $0.id == account.id }) ?? .init(account: account, home: home)
            (profile.name, profile.placement, profile.desktopAlerts) = (account.name, account.placement, account.desktopAlerts)
            return profile
        }
        for entry in CommandSettings.entries {
            if let read = entry.read, read(staged.settings) != read(plan.originalSettings) {
                current.settings[entry.key] = read(staged.settings)
            }
        }
    }

    func exportAccounts() throws -> String {
        let accounts = realAccounts
        let folders = accounts.compactMap { account -> String? in
            if case .local(let folder) = account.kind { return AccountFile.portableFolder(folder, for: account.provider, home: home) }
            return nil
        }
        return try AccountFile.export(accounts: accounts, settings: realSettings, home: home,
                                      folderFacts: Dictionary(folders.map { ($0, .missing) }, uniquingKeysWith: { first, _ in first })).text
    }

    private var realSettings: Settings {
        var value = Settings()
        for entry in CommandSettings.entries {
            if let stored = current.settings[entry.key] { entry.write?(&value, stored) }
        }
        value.commandsMayChangeProtected = current.settings["commands.allowProtected"] == .bool(true)
        return value
    }

    private var realAccounts: [Account] {
        current.accounts.map { profile in
            let kind = profile.folder.map { path in
                AccountKind.local(configDirPath: path.hasPrefix("~/") ? home + "/" + path.dropFirst(2) : "/outside/profile")
            } ?? .remote
            return Account(id: profile.id, name: profile.name, kind: kind, provider: profile.provider,
                           desktopAlerts: profile.desktopAlerts, ntfyEnabled: profile.ntfyAlerts, placement: profile.placement)
        }
    }
}
