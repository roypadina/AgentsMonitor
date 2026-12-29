import CoreFoundation
import Foundation
import XCTest
@testable import AgentsMonitorKit
@testable import render

private typealias JSON = [String: Any]

private struct Words {
    var cases: [JSON] = []

    mutating func add(_ name: String, _ operation: String, _ input: JSON, _ output: Any) {
        cases.append(["name": name, "in": input.merging(["operation": operation]) { _, value in value }, "out": output])
    }

    static func data(_ value: Any, pretty: Bool = false) throws -> Data {
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
        if pretty { options.insert(.prettyPrinted) }
        return try JSONSerialization.data(withJSONObject: value, options: options)
    }

    static func encoded<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
    }

    private static func equal(_ left: Any, _ right: Any) -> Bool {
        switch (left, right) {
        case (let a as JSON, let b as JSON):
            return a.count == b.count && a.allSatisfy { key, value in
                b[key].map { equal(value, $0) } ?? false
            }
        case (let a as [Any], let b as [Any]):
            return a.count == b.count && zip(a, b).allSatisfy { equal($0, $1) }
        case (let a as NSNumber, let b as NSNumber):
            let boolean = CFBooleanGetTypeID()
            return (CFGetTypeID(a) == boolean) == (CFGetTypeID(b) == boolean) && a.compare(b) == .orderedSame
        case (let a as String, let b as String): return a.utf8.elementsEqual(b.utf8)
        case (_ as NSNull, _ as NSNull): return true
        default: return false
        }
    }

    func finish(source: StaticString = #filePath) throws {
        var root = URL(fileURLWithPath: "\(source)").deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: root.appendingPathComponent("AgentsMonitorKit/Package.swift").path) {
            let parent = root.deletingLastPathComponent()
            guard parent.path != root.path else { throw CocoaError(.fileNoSuchFile) }
            root = parent
        }
        let directory = root.appendingPathComponent("vectors", isDirectory: true)
        let url = directory.appendingPathComponent("words.json")
        let about = "Text from macOS views and pure account settings decisions."
        let current: JSON = ["about": about, "cases": cases]
        let names = cases.compactMap { $0["name"] as? String }
        XCTAssertEqual(names.count, cases.count, "words")
        XCTAssertEqual(Set(names).count, names.count, "words")
        if ProcessInfo.processInfo.environment["WRITE_VECTORS"] == "1" {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var bytes = try Self.data(current, pretty: true)
            bytes.append(0x0A)
            try bytes.write(to: url, options: .atomic)
            return
        }
        let stored = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON)
        XCTAssertEqual(stored["about"] as? String, about, "words")
        let expected = try XCTUnwrap(stored["cases"] as? [JSON])
        let actualRoot = try XCTUnwrap(try JSONSerialization.jsonObject(with: Self.data(current)) as? JSON)
        let actual = try XCTUnwrap(actualRoot["cases"] as? [JSON])
        for index in 0..<max(expected.count, actual.count) {
            let old = index < expected.count ? expected[index] : nil
            let new = index < actual.count ? actual[index] : nil
            if !Self.equal(old ?? NSNull(), new ?? NSNull()) {
                XCTFail("words: first different case at \(index): \(old?["name"] ?? "(missing)") / \(new?["name"] ?? "(missing)")")
                return
            }
        }
    }
}

private func fields(_ input: [String: Any?]) -> JSON { input.compactMapValues { $0 } }

final class WordVectorTests: XCTestCase {
    private let epoch = 1_798_761_599.0
    private let workID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
    private let personalID = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000002")!
    private let otherID = UUID(uuidString: "CCCCCCCC-0000-0000-0000-000000000003")!
    private let generatedID = UUID(uuidString: "DDDDDDDD-0000-0000-0000-000000000004")!
    private let codexID = UUID(uuidString: "EEEEEEEE-0000-0000-0000-000000000005")!
    private let namedID = UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000006")!
    private var now: Date { Date(timeIntervalSince1970: epoch) }

    @MainActor
    func testWordVectors() throws {
        var words = Words()
        try timeAndStatus(&words)
        try spending(&words)
        try accountSettings(&words)
        for local in [false, true] {
            words.add("sign-in sheet intro for local=\(local)", "signInSheetIntro", ["local": local],
                      RemoteCredentialsSheet.repasteIntro(local: local))
        }
        let signIn = RemoteCredentialsSheet(mode: .repaste(accountId: namedID, accountName: "Work"))
        XCTAssertEqual(signIn.title, "Sign in — Work")
        words.add("sign-in sheet title for a named account", "signInSheetTitle", ["name": "Work"], signIn.title)
        words.add("nonrenewable sign-in rejection", "nonRenewableLogin", [:], RemoteCredentialsSheet.nonRenewableLogin)
        words.add("undo account import question", "undoAccountImportQuestion", [:], AccountFileActions.undoQuestion)
        try words.finish()
    }

    private func clockMarker(_ date: Date) -> String { "<clock:\(Int(date.timeIntervalSince1970))>" }

    private func shortClock(_ text: String, at date: Date) -> String {
        text.replacingOccurrences(of: date.formatted(date: .omitted, time: .shortened), with: clockMarker(date))
    }

    private func limit(_ kind: String = "session", _ percent: Int = 0, severity: Severity = .normal, reset: Date? = nil) -> LimitInfo {
        LimitInfo(kind: kind, group: nil, percent: percent, severity: severity, resetsAt: reset, modelDisplayName: nil, isActive: true)
    }

    private func sample(_ percent: Int? = nil, kind: String = "session", room: Bool? = nil) -> UsageSnapshot {
        var snapshot = UsageSnapshot(limits: percent.map { [limit(kind, $0)] } ?? [], spend: nil, fetchedAt: now)
        snapshot.roomOutsideLimits = room
        return snapshot
    }

    private func accountState(_ state: AccountState) -> JSON {
        func live(_ snapshot: UsageSnapshot, _ kind: String, _ error: String? = nil) -> JSON {
            fields(["kind": kind, "error": error, "roomOutsideLimits": snapshot.roomOutsideLimits,
                    "limits": snapshot.limits.map { ["kind": $0.kind, "percent": $0.percent] as JSON }])
        }
        switch state {
        case .idle: return ["kind": "idle"]
        case .notLoggedIn: return ["kind": "notLoggedIn"]
        case .keychainDenied: return ["kind": "keychainDenied"]
        case .needsReauth: return ["kind": "needsReauth"]
        case .needsCredentialsRepaste: return ["kind": "needsCredentialsRepaste"]
        case .failed(let error): return ["kind": "failed", "error": error]
        case .rateLimited(let date): return ["kind": "rateLimited", "until": date.timeIntervalSince1970]
        case .ok(let snapshot): return live(snapshot, "ok")
        case .stale(let snapshot, let error): return live(snapshot, "stale", error)
        }
    }

    @MainActor
    private func timeAndStatus(_ words: inout Words) throws {
        let offsets: [Double] = [-60, 0, 59.75, 60, 3599, 3600, 86399, 86400, 180_000]
        for offset in offsets {
            let date = now.addingTimeInterval(offset)
            words.add("countdowns at offset \(offset)", "countdowns", ["now": epoch, "date": date.timeIntervalSince1970],
                      ["short": shortCountdown(to: date, now: now), "day": dayCountdown(to: date, now: now)])
        }
        let reset = now.addingTimeInterval(172_801)
        var look = Look()
        for format in ResetFormat.allCases {
            for prefix in ResetPrefix.allCases {
                for slot in [0, 1] {
                    look.resetFormat = format
                    look.resetPrefix = prefix
                    let caption = resetCaption(limit(reset: reset), slot: slot, look: look, now: now)
                    XCTAssertFalse(clockTime(reset).isEmpty)
                    words.add("reset caption \(format.rawValue), \(prefix.rawValue), slot \(slot)", "resetCaption",
                              ["now": epoch, "resetsAt": reset.timeIntervalSince1970, "slot": slot, "format": format.rawValue,
                               "prefix": prefix.rawValue],
                              caption.replacingOccurrences(of: clockTime(reset), with: clockMarker(reset)))
                }
            }
        }
        words.add("standalone localized clock", "clockTime", ["date": reset.timeIntervalSince1970],
                  clockTime(reset).replacingOccurrences(of: clockTime(reset), with: clockMarker(reset)))
        for date in [nil, now, now.addingTimeInterval(-1)] {
            words.add("reset caption for \(date.map { String(Int($0.timeIntervalSince1970)) } ?? "missing reset")", "resetCaption",
                      fields(["now": epoch, "resetsAt": date?.timeIntervalSince1970, "slot": 0, "format": look.resetFormat.rawValue,
                              "prefix": look.resetPrefix.rawValue]), resetCaption(limit(reset: date), slot: 0, look: look, now: now))
        }

        let settings = AppStore.shared.settings
        defer { AppStore.shared.settings = settings }
        for glyph in [false, true] {
            var heatLook = Look()
            heatLook.popoverGlyph = glyph
            heatLook.warnFrom = 70
            heatLook.blockedAt = 98
            AppStore.shared.settings.look = heatLook
            for (name, percent, severity): (String, Int, Severity) in [
                ("calm", 69, .normal), ("at warning", 70, .normal), ("server warning below display threshold", 40, .warning),
                ("server critical below blocked threshold", 80, .critical), ("at blocked", 98, .normal)
            ] {
                let heat = Heat(limit("session", percent, severity: severity))
                words.add("heat \(name), glyph \(glyph)", "heat",
                          ["percent": percent, "severity": severity.rawValue, "look": try Words.encoded(heatLook)],
                          fields(["level": heat.rawValue, "symbol": heat.symbol, "spoken": heat.spoken]))
            }
        }
        let states: [AccountState] = [.idle, .notLoggedIn, .keychainDenied, .needsReauth, .needsCredentialsRepaste,
                                      .rateLimited(until: reset), .failed("Offline"), .ok(sample(20)), .stale(sample(70), error: "Offline")]
        for provider in Provider.allCases {
            for local in [true, false] {
                let account = Account(id: workID, name: "Work", kind: local ? .local(configDirPath: "/profiles/work") : .remote,
                                      provider: provider)
                for state in states {
                    let input = accountState(state)
                    let note = compactNote(account: account, state: state)
                    let text = note.map { note in
                        if case .rateLimited(let date) = state { return shortClock(note.text, at: date) }
                        return note.text
                    }
                    words.add("compact \(provider.rawValue) \(local ? "local" : "remote") \(input["kind"]!)", "compactNote",
                              ["account": try Words.encoded(account), "state": input],
                              fields(["symbol": note?.symbol, "text": text, "tooltip": note?.tooltip]))
                }
            }
        }
        let byStanding: [(String, [AccountState])] = [
            ("zero accounts", []), ("only waiting", [.idle, .rateLimited(until: reset)]),
            ("one with room", [.ok(sample(0))]), ("one near with custom threshold", [.ok(sample(70))]),
            ("one full", [.ok(sample(98))]), ("one fix", [.needsReauth]),
            ("all have room", [.ok(sample(69)), .stale(sample(40), error: "Offline")]),
            ("one has room", [.ok(sample(room: true)), .ok(sample(room: false)), .failed("Offline")]),
            ("two have room", [.ok(sample(60)), .ok(sample(20)), .idle]),
            ("one is near and none has room", [.ok(sample(80, kind: "workspace_limit")), .notLoggedIn]),
            ("two are near and none has room", [.ok(sample(80)), .ok(sample(81)), .keychainDenied]),
            ("no account has room", [.ok(sample(98)), .ok(sample(room: false)), .needsCredentialsRepaste]),
            ("nothing to show besides fixes", [.failed("Offline"), .keychainDenied, .ok(sample())]),
            ("all five categories", [.failed("Offline"), .ok(sample(100)), .ok(sample(89)), .ok(sample(20)), .idle])
        ]
        var standingLook = Look()
        standingLook.warnFrom = 70
        standingLook.blockedAt = 98
        for (name, states) in byStanding {
            let standing = Standing(states, look: standingLook)
            let counts: [JSON] = standing.counts.map { ["role": String(describing: $0.role), "count": $0.count, "words": $0.words] }
            let narrow: [JSON] = standing.counts(narrow: true).map { ["role": String(describing: $0.role), "count": $0.count, "words": $0.words] }
            words.add("standing \(name)", "standing", ["states": states.map(accountState), "look": try Words.encoded(standingLook)],
                      ["sentence": standing.sentence, "counts": counts, "narrow": narrow, "tip": standing.tip, "total": standing.total] as JSON)
        }
        var model = AppStore.MenuBarModel()
        words.add("spoken empty menu bar", "spoken", ["look": try Words.encoded(standingLook), "marks": [], "extras": []],
                  UsageMarks.spoken(model, look: standingLook))
        model.number = 70
        words.add("spoken number with no account", "spoken", ["look": try Words.encoded(standingLook), "number": 70, "marks": [], "extras": []],
                  UsageMarks.spoken(model, look: standingLook))
        model.numberAccount = "Work"
        model.marks = [.init(id: workID, name: "Work", provider: .claude, percent: 98),
                       .init(id: personalID, name: "Personal", provider: .codex, percent: 40, severity: .warning),
                       .init(id: otherID, name: "Client", provider: .gemini, percent: 3)]
        model.extras = ["$5", "o1 80%"]
        let marks: [JSON] = model.marks.map {
            ["id": $0.id.uuidString, "name": $0.name, "provider": $0.provider.rawValue, "percent": $0.percent, "severity": $0.severity.rawValue]
        }
        words.add("spoken menu bar number, marks with levels and extras", "spoken", fields(["look": try Words.encoded(standingLook),
                  "number": model.number, "numberAccount": model.numberAccount, "marks": marks, "extras": model.extras]),
                  UsageMarks.spoken(model, look: standingLook))
    }

    @MainActor
    private func spending(_ words: inout Words) throws {
        for (count, noun) in [(0, "key"), (1, "key"), (2, "key"), (1, "hidden key"), (3, "hidden key")] {
            words.add("count \(count) \(noun)", "keyCount", ["count": count, "noun": noun], keyCount(count, noun))
        }
        for (counted, all) in [(0, 0), (2, 2), (0, 1), (1, 3)] {
            words.add("total label \(counted) of \(all)", "totalLabel", ["counted": counted, "all": all], totalLabel(counted: counted, of: all))
        }
        for (name, today, week, month): (String, Double?, Double?, Double?) in [
            ("all spend amounts", 1.125, 99.995, 1234.5), ("mixed missing spend amounts", nil, -2, nil), ("all spend unknown", nil, nil, nil)
        ] {
            words.add(name, "spendAmounts", fields(["today": today, "week": week, "month": month]),
                      ["text": spendAmounts(today: today, week: week, month: month),
                       "spoken": spendSpoken(today: today, week: week, month: month)])
        }
        for (name, unread, stale, date): (String, Int, Bool, Date?) in [
            ("complete", 0, false, nil), ("one unread", 1, false, nil), ("stale without date", 0, true, nil),
            ("stale with date", 0, true, now), ("unread and stale", 2, true, now), ("date on live total", 0, false, now)
        ] {
            var total = SpendTotal()
            total.unread = unread
            total.stale = stale
            let text = TotalRow.partialWords(total, staleSince: date)
            words.add("partial total \(name)", "partialWords", fields(["unread": unread, "stale": stale, "staleSince": date?.timeIntervalSince1970]),
                      fields(["text": text.map { value in date.map { shortClock(value, at: $0) } ?? value }]))
        }
        for (name, offset): (String, Double?) in [("no estimate", nil), ("older estimate", -3600), ("equal estimate", 0), ("later estimate", 3600)] {
            let usage = offset.map { now.addingTimeInterval($0) }
            let snapshot = AnthropicSpendSnapshot(keys: [], costThrough: now, usageThrough: usage, fetchedAt: now)
            let text = AnthropicSpendSection.asOf(snapshot)
            let normalized = ([now] + (usage.map { [$0] } ?? [])).reduce(text) { text, date in
                text?.replacingOccurrences(of: clockTime(date), with: clockMarker(date))
            }
            words.add("Anthropic as of \(name)", "asOf", fields(["costThrough": epoch, "usageThrough": usage?.timeIntervalSince1970]),
                      fields(["text": normalized]))
        }
        for count in [0.0, 12.5, 999.5, 1000, 1500, -1499, 999_999, 1_000_000, 2_450_000, 1_000_000_000, -1_250_000_000] {
            words.add("compact count \(count)", "compactCount", ["count": count], compactCount(count))
        }
        for name in ["claude-opus-4-1-20250805", "gpt-5.2", "vendor/model-20261201", "claude-sonnet-5-123", "claude-", ""] {
            words.add("short model \(name.isEmpty ? "empty" : name)", "shortModelName", ["model": name], shortModelName(name))
        }
        for (name, label): (String, String?) in [
            ("missing", nil), ("empty", ""), ("matches display name", "Work"), ("plain", "Example"),
            ("OpenRouter prefix", "sk-or-example...1234"), ("generic prefix", "example...5678"), ("multiple separators", "test...more...9000")
        ] {
            words.add("masked label \(name)", "maskedLabelAndTail", fields(["label": label, "displayName": "Work"]),
                      fields(["masked": OpenRouterKeyRow.maskedLabel(label, displayName: "Work"), "tail": APIKeyRow.keyTail(label)]))
        }
        let rows: [APIKeyRow] = [
            .init(id: KeyRef(.openRouter, "work"), name: "Work", tail: "…1234", placement: .menuBar, counted: true),
            .init(id: KeyRef(.anthropic, "personal"), name: "Personal", tail: "…ABCD", placement: .more, counted: true),
            .init(id: KeyRef(.openRouter, "client"), name: "Client", tail: "…AB00", placement: .hidden, counted: false)
        ]
        let inputs: [JSON] = rows.map {
            ["id": $0.id.string, "name": $0.name, "tail": $0.tail, "placement": $0.placement.rawValue, "counted": $0.counted]
        }
        for (name, scope, filter): (String, KeyProvider?, String) in [
            ("all rows", nil, " "), ("provider only", .anthropic, ""), ("case insensitive name with spaces", nil, " WoRK "),
            ("case insensitive tail", nil, "ab"), ("filter and provider intersect", .openRouter, "ab"), ("no matches", .anthropic, "work")
        ] {
            words.add("listed \(name)", "listed", fields(["rows": inputs, "scope": scope?.rawValue, "filter": filter]),
                      APIKeyRow.listed(rows, scope: scope, filter: filter).map { $0.id.string })
        }
    }

    @MainActor
    private func accountSettings(_ words: inout Words) throws {
        let email = "client@example.com"
        let work = Account(id: workID, name: "Work", kind: .remote, desktopAlerts: false,
                           ntfyEnabled: true, ntfyTopicOverride: "work", placement: .popover)
        var personal = Account(id: personalID, name: "Personal", kind: .remote)
        personal.loginEmail = email
        let local = Account(id: otherID, name: "Local", kind: .local(configDirPath: "/profiles/local"))
        let codex = Account(id: codexID, name: email, kind: local.kind, provider: .codex)
        let namedEmail = Account(id: namedID, name: email, kind: .remote)
        let profile = ClaudeProfiles.Profile(path: "/profiles/local", email: email)
        let anonymous = ClaudeProfiles.Profile(path: "/profiles/client", email: nil)
        let known = [work, personal, local]
        func profileInput(_ profile: ClaudeProfiles.Profile) -> JSON { fields(["path": profile.path, "email": profile.email]) }
        func accountOutput(_ account: Account) throws -> Any {
            var copy = account
            if ![workID, personalID, otherID, codexID, namedID].contains(copy.id) { copy.id = generatedID }
            return try Words.encoded(copy)
        }
        func encodedAccounts(_ accounts: [Account]) throws -> [Any] { try accounts.map(accountOutput) }
        func choiceInput(_ choice: ClaudeSignInFlow.Choice) -> JSON {
            switch choice {
            case .newAccount: return ["kind": "newAccount"]
            case .cancel: return ["kind": "cancel"]
            case .existing(let id): return ["kind": "existing", "id": id.uuidString]
            }
        }
        let statuses: [(String, ClaudeProfiles.LoginStatus?)] = [("pending", nil), ("live", .live), ("stale", .stale), ("none", .some(.none))]
        for (name, status) in statuses {
            for added in [false, true] {
                words.add("folder row \(name), added \(added)", "rowActions",
                          fields(["status": status.map { String(describing: $0) }, "added": added]),
                          AddClaudeAccountSheet.rowActions(status: status, added: added).map { String(describing: $0) })
            }
        }
        let matches: [(String, ClaudeProfiles.Profile, [Account], [UUID: String])] = [
            ("same folder before email", profile, [local], [:]),
            ("same remembered email", profile, [personal], [:]),
            ("matching account name is case insensitive", .init(path: "/profiles/new", email: email.uppercased()), [namedEmail], [:]),
            ("matching live folder email", profile, [work], [work.id: email]),
            ("same folder and email on another provider", profile, [codex], [codex.id: email]),
            ("no email and another folder", anonymous, [personal, local], [:]),
            ("mismatched email", .init(path: "/profiles/new", email: "other@example.com"), [known[0], known[1]], [:])
        ]
        for (name, profile, accounts, emails) in matches {
            words.add("already added: \(name)", "isAdded", ["profile": profileInput(profile), "accounts": try Words.encoded(accounts),
                      "accountEmails": Dictionary(uniqueKeysWithValues: emails.map { ($0.key.uuidString, $0.value) })],
                      AddClaudeAccountSheet.isAdded(profile: profile, accounts: accounts, accountEmails: emails))
        }
        let addCases: [(String, ClaudeProfiles.Profile, [Account], ClaudeSignInFlow.Choice)] = [
            ("anonymous profile uses folder name", anonymous, [work], .newAccount),
            ("known email without unclaimed account adds", profile, [personal], .newAccount),
            ("plain add with an existing choice still adds", profile, [personal], .existing(personal.id)),
            ("plain add cancelled", anonymous, [work], .cancel),
            ("ask, then add new", profile, known, .newAccount), ("ask, then cancel", profile, known, .cancel),
            ("ask, then claim existing", profile, known, .existing(work.id)),
            ("ask with missing existing account", profile, [work], .existing(otherID))
        ]
        for (name, profile, accounts, choice) in addCases {
            let plan = AddClaudeAccountSheet.addPlan(profile: profile, accounts: accounts)
            let planOutput: JSON
            switch plan {
            case .add(let account): planOutput = ["kind": "add", "account": try accountOutput(account)]
            case .askWhich(let account, let candidates):
                planOutput = ["kind": "askWhich", "account": try accountOutput(account), "candidates": candidates.map(\.uuidString)]
            }
            let applied = AddClaudeAccountSheet.applyAdd(plan, choice: choice, accounts: accounts, email: profile.email)
            words.add("add profile: \(name)", "addPlanAndApply",
                      ["profile": profileInput(profile), "accounts": try Words.encoded(accounts),
                       "choice": choiceInput(choice), "generatedId": generatedID.uuidString],
                      fields(["plan": planOutput, "accounts": try applied.map(encodedAccounts)]))
        }
        for (name, status) in statuses {
            guard let status else { continue }
            let plan = AccountsTab.convertPlan(status: status, accountEmail: email, folderEmail: "other@example.com")
            let out: JSON
            switch plan {
            case .refuse: out = ["kind": "refuse"]
            case .confirm(let warning): out = ["kind": "confirm", "staleWarning": warning]
            }
            words.add("convert plan for \(name) folder with another email", "convertPlan",
                      ["status": name, "accountEmail": email, "folderEmail": "other@example.com"], out)
        }
        words.add("converted account preserves identity and settings", "converted",
                  ["account": try Words.encoded(work), "path": profile.path], try Words.encoded(AccountsTab.converted(work, toFolder: profile.path)))

        func signPlan(_ plan: ClaudeSignInFlow.Plan) throws -> JSON {
            switch plan {
            case .append(let account): return ["kind": "append", "account": try accountOutput(account)]
            case .replace(let id, let email): return fields(["kind": "replace", "id": id.uuidString, "loginEmail": email])
            case .confirmThenReplace(let id, let email, let name):
                return fields(["kind": "confirmThenReplace", "id": id.uuidString, "loginEmail": email, "accountName": name])
            case .askWhich(let account, let candidates):
                return ["kind": "askWhich", "account": try accountOutput(account), "candidates": candidates.map(\.uuidString)]
            }
        }
        let signCases: [(String, UUID?, String?, String?, [Account], ClaudeSignInFlow.Choice?)] = [
            ("new login with no returned email", nil, nil, nil, known, .newAccount),
            ("new email with no unclaimed accounts", nil, nil, "other@example.com", [personal, local, codex], .newAccount),
            ("expected email replaces duplicate ignoring case", nil, email, email.uppercased(), known, .cancel),
            ("unexpected duplicate and unclaimed accounts, add new", nil, nil, email, known, .newAccount),
            ("unexpected duplicate and unclaimed accounts, claim one", nil, nil, email, known, .existing(work.id)),
            ("unexpected duplicate and unclaimed accounts, cancel", nil, nil, email, known, .cancel),
            ("unclaimed account alone prompts", nil, nil, "other@example.com", [work], .existing(work.id)),
            ("apply unresolved prompt appends as fallback", nil, nil, email, known, nil),
            ("existing local with unknown expected email asks to replace", local.id, nil, email, known, .newAccount),
            ("expected email replaces without prompt", local.id, email, email, known, .newAccount),
            ("replace with no new email keeps stored email", personal.id, email, nil, known, .newAccount),
            ("replace missing account leaves list as is", otherID, nil, email, [personal], .newAccount)
        ]
        for (name, id, expected, result, accounts, choice) in signCases {
            let plan = ClaudeSignInFlow.plan(accountId: id, expectedEmail: expected, resultEmail: result, fallbackName: "Client", accounts: accounts)
            let resolved = choice.map { ClaudeSignInFlow.resolve(plan, choice: $0, resultEmail: result) } ?? plan
            let applied = try resolved.map { try encodedAccounts(ClaudeSignInFlow.apply($0, to: accounts)) }
            words.add("sign-in: \(name)", "signInPlanResolveApply",
                      fields(["accountId": id?.uuidString, "expectedEmail": expected, "resultEmail": result, "fallbackName": "Client",
                              "accounts": try Words.encoded(accounts), "choice": choice.map(choiceInput), "generatedId": generatedID.uuidString]),
                      fields(["plan": try signPlan(plan), "resolved": try resolved.map(signPlan), "accounts": applied]))
        }
        let namedButRemembered = Account(id: workID, name: "other@example.com", kind: .remote, provider: .claude)
        var remembered = namedButRemembered
        remembered.loginEmail = email
        for (name, account, cached): (String, Account, String?) in [
            ("stored email before name", remembered, nil), ("account name used as email", namedEmail, nil),
            ("folder email overrides stored email", remembered, "folder@example.com"), ("local without email", local, nil),
            ("known folder email", local, email), ("non-email name and no cache", work, nil)
        ] {
            let cache = cached.map { [account.id: $0] } ?? [:]
            words.add("expected sign-in email: \(name)", "expectedEmail",
                      ["account": try Words.encoded(account), "accountEmails": Dictionary(uniqueKeysWithValues: cache.map { ($0.key.uuidString, $0.value) })],
                      fields(["expectedEmail": ClaudeSignInFlow.expectedEmail(for: account),
                              "signInAgainExpectedEmail": ClaudeSignInFlow.signInAgainExpectedEmail(for: account, accountEmails: cache)]))
        }
        let unclaimed = [work, personal, local, codex, namedEmail]
        words.add("unclaimed own Claude logins only", "unclaimedOwnLogins", ["accounts": try Words.encoded(unclaimed)],
                  ClaudeSignInFlow.unclaimedOwnLogins(unclaimed).map { $0.id.uuidString })
        let errors: [(String, Error, String?, String?)] = [
            ("cancelled", ClaudeSignIn.Failure.cancelled, nil, nil),
            ("claudeNotFound", ClaudeSignIn.Failure.claudeNotFound, nil, nil),
            ("timedOut", ClaudeSignIn.Failure.timedOut, nil, nil),
            ("exited:2", ClaudeSignIn.Failure.exited(2), nil, nil),
            ("noLogin", ClaudeSignIn.Failure.noLogin, nil, nil),
            ("wrongAccount with expected email", ClaudeSignIn.Failure.wrongAccount("other@example.com"), email, "other@example.com"),
            ("wrongAccount without expected email", ClaudeSignIn.Failure.wrongAccount("other@example.com"), nil, "other@example.com"),
            ("unknownAccount", ClaudeSignIn.Failure.unknownAccount, nil, nil),
            ("other error", NSError(domain: "Example", code: 1, userInfo: [NSLocalizedDescriptionKey: "Test error"]), nil, nil)
        ]
        for (name, error, expected, got) in errors {
            words.add("sign-in message \(name)", "signInMessage",
                      fields(["error": name, "expectedEmail": expected, "resultEmail": got, "localizedDescription": name == "other error" ? error.localizedDescription : nil]),
                      fields(["message": ClaudeSignInFlow.message(error, expected: expected)]))
        }
        for account in [work, local, codex] {
            for state: AccountState in [.needsCredentialsRepaste, .needsReauth, .notLoggedIn, .keychainDenied, .idle, .ok(sample(30))] {
                let stateInput = accountState(state)
                words.add("offers sign in again: \(account.provider.rawValue) \(account.name) \(stateInput["kind"]!)", "offersSignInAgain",
                          ["account": try Words.encoded(account), "state": stateInput],
                          AccountCard.offersSignInAgain(account: account, state: state))
            }
        }
    }
}
