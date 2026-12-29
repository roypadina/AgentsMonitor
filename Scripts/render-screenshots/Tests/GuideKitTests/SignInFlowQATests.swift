import XCTest
import AgentsMonitorKit
@testable import render

/// SF: what the app does with a finished sign-in (the plan and its effect on the list), and the failure texts.
@MainActor
final class SignInFlowQATests: QACase {
    private typealias Flow = ClaudeSignInFlow

    /// SF-01: a new sign-in adds one own login named by its email, no question.
    func test_SF01_newSignInAddsOneOwnLoginNamedByEmail() {
        let plan = Flow.plan(accountId: nil, expectedEmail: nil, resultEmail: "new@example.com", fallbackName: ".claude-work", accounts: [])
        let list = Flow.apply(plan, to: [])
        evidence("given-input.txt", "empty list; no account id; result new@example.com; fallback .claude-work")
        evidence("then-list.txt", describe(list))
        guard case .append = plan else { return XCTFail("plan is \(plan), want append") }
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.kind, .remote)
        XCTAssertEqual(list.first?.provider, .claude)
        XCTAssertEqual(list.first?.name, "new@example.com")
        XCTAssertEqual(list.first?.loginEmail, "new@example.com")
        XCTAssertEqual(plan.accountId, list.first?.id)
    }

    /// SF-02: sign in again with a known email replaces that account's login only.
    func test_SF02_signInAgainWithKnownEmailReplacesTheSameAccount() {
        var x = Account(name: "Work", kind: .remote, desktopAlerts: false, ntfyTopicOverride: "qa-topic", placement: .popover)
        x.loginEmail = "x@example.com"
        let a = Account(name: "a@example.com", kind: .local(configDirPath: "/qa/home/.claude"))
        let b = Account(name: "acct#2", kind: .remote)
        let before = [a, x, b]
        let plan = Flow.plan(accountId: x.id, expectedEmail: "x@example.com", resultEmail: "X@Example.com", fallbackName: "n", accounts: before)
        let after = Flow.apply(plan, to: before)
        evidence("given-list.txt", describe(before) + "\naccount id of Work; expected x@example.com; result X@Example.com")
        evidence("then-plan-and-list.txt", "\(plan)\n" + describe(after))
        XCTAssertEqual(plan, .replace(x.id, loginEmail: "X@Example.com"))
        XCTAssertEqual(after.map(\.id), before.map(\.id))
        XCTAssertEqual(after[0], a)
        XCTAssertEqual(after[2], b)
        var want = x; want.loginEmail = "X@Example.com"
        XCTAssertEqual(after[1], want, "name, placement, alerts and override kept")
    }

    /// SF-03: the expected email is the remembered one, else a name that is an email, else nobody.
    func test_SF03_expectedEmailIsRememberedThenNameThenNobody() {
        var a = Account(name: "b@example.com", kind: .remote); a.loginEmail = "a@example.com"
        let b = Account(name: "b@example.com", kind: .remote)
        let c = Account(name: "acct#1", kind: .remote)
        let got = [a, b, c].map { Flow.expectedEmail(for: $0) }
        evidence("given-accounts.txt", "a: loginEmail a@example.com, name b@example.com\nb: no loginEmail, name b@example.com\nc: no loginEmail, name acct#1")
        evidence("then-expected.txt", got.map { $0 ?? "nil" }.joined(separator: "\n"))
        XCTAssertEqual(got[0], "a@example.com")
        XCTAssertEqual(got[1], "b@example.com")
        XCTAssertNil(got[2])
    }

    /// SF-04: without a known email the user is asked who signed in, before anything is saved.
    func test_SF04_signInAgainWithoutKnownEmailAsksFirst() {
        let list = realShapeAccounts(home: "/qa/home")
        let acct2 = list[2]
        XCTAssertEqual(acct2.name, "acct#2")
        let asks = Flow.plan(accountId: acct2.id, expectedEmail: nil, resultEmail: "p2@example.com", fallbackName: "n", accounts: list)
        let silent = Flow.plan(accountId: acct2.id, expectedEmail: "p2@example.com", resultEmail: "p2@example.com", fallbackName: "n", accounts: list)
        evidence("given-input.txt", "real-shape list; account acct#2; result p2@example.com; expected nil, then expected p2@example.com")
        evidence("then-plans.txt", "no expected email: \(asks)\nexpected p2@example.com: \(silent)")
        XCTAssertEqual(asks, .confirmThenReplace(acct2.id, loginEmail: "p2@example.com", accountName: "acct#2"))
        XCTAssertEqual(silent, .replace(acct2.id, loginEmail: "p2@example.com"))
    }

    /// SF-08: every failure has its own plain text; a cancel has none.
    func test_SF08_eachFailureHasItsOwnMessageAndCancelHasNone() {
        struct Other: LocalizedError { var errorDescription: String? { "disk full" } }
        func m(_ e: Error) -> String? { Flow.message(e, expected: "a@example.com") }
        let cases: [(String, Error)] = [("cancelled", ClaudeSignIn.Failure.cancelled), ("claudeNotFound", ClaudeSignIn.Failure.claudeNotFound),
            ("timedOut", ClaudeSignIn.Failure.timedOut), ("exited(1)", ClaudeSignIn.Failure.exited(1)), ("noLogin", ClaudeSignIn.Failure.noLogin),
            ("wrongAccount(b)", ClaudeSignIn.Failure.wrongAccount("b@example.com")), ("other error", Other()),
            ("unknownAccount", ClaudeSignIn.Failure.unknownAccount)]
        let texts = cases.map { m($0.1) }
        evidence("given-inputs.txt", cases.map(\.0).joined(separator: "\n") + "\nexpected a@example.com")
        evidence("then-messages.txt", zip(cases, texts).map { "\($0.0): \($0.1 ?? "nil")" }.joined(separator: "\n"))
        XCTAssertNil(texts[0])
        XCTAssertTrue(texts[1]?.contains("Couldn't start Claude Code") == true)
        XCTAssertTrue(texts[2]?.contains("10 minutes") == true)
        XCTAssertTrue(texts[3]?.contains("nothing was saved") == true)
        XCTAssertTrue(texts[4]?.contains("nothing was saved") == true)
        for want in ["b@example.com", "a@example.com", "Nothing was saved"] { XCTAssertTrue(texts[5]?.contains(want) == true, want) }
        XCTAssertTrue(texts[6]?.hasPrefix("Couldn't save the login") == true)
        XCTAssertTrue(texts[7]?.contains("nothing was saved") == true)
        XCTAssertEqual(Set(texts.compactMap { $0 }).count, 6, "six different texts")
    }

    /// ST-03 (F-2): a sign-in for an account on a Claude Code login turns it into an own login.
    func test_ST03_signInForClaudeCodeLoginTurnsAccountIntoOwnLogin() {
        let first = Account(name: "first@example.com", kind: .remote)
        var l = Account(name: "l@example.com", kind: .local(configDirPath: "/qa/home/.claude-l"), desktopAlerts: false, placement: .popover)
        l.loginEmail = nil
        let last = Account(name: "acct#9", kind: .remote)
        let before = [first, l, last]
        let plan = Flow.plan(accountId: l.id, expectedEmail: "l@example.com", resultEmail: "l@example.com", fallbackName: "n", accounts: before)
        let after = Flow.apply(plan, to: before)
        evidence("given-list.txt", describe(before) + "\naccount id of l@example.com (needsReauth, setup-token profile); expected and result l@example.com")
        evidence("then-plan-and-list.txt", "\(plan)\n" + describe(after))
        XCTAssertEqual(after.map(\.id), before.map(\.id))
        XCTAssertEqual(after[1].name, "l@example.com")
        XCTAssertEqual(after[1].desktopAlerts, false)
        XCTAssertEqual(after[1].placement, .popover)
        XCTAssertEqual(after[1].loginEmail, "l@example.com")
        XCTAssertEqual(after[1].kind, .remote, "the account becomes an own login")
    }

    /// SF-19 (F-2 guard): Sign In Again… for a Claude Code login expects the folder's email; an email-less own login still expects nobody.
    func test_SF19_signInAgainForAClaudeCodeLoginExpectsTheFoldersEmail() {
        let l = Account(name: "Work", kind: .local(configDirPath: "/qa/home/.claude-l"))
        let blank = Account(name: "acct#4", kind: .remote)
        var own = Account(name: "Own", kind: .remote); own.loginEmail = "own@example.com"
        let emails = [l.id: "l@example.com", own.id: "own@example.com"]
        let got = [Flow.signInAgainExpectedEmail(for: l, accountEmails: emails), Flow.signInAgainExpectedEmail(for: blank, accountEmails: emails),
                   Flow.signInAgainExpectedEmail(for: own, accountEmails: [:])]
        evidence("given-input.txt", "Claude Code login 'Work' (folder email l@example.com); own login 'acct#4' with no email; own login with loginEmail own@example.com and no known email")
        evidence("then-expected.txt", "\(got)")
        XCTAssertEqual(got[0], "l@example.com")
        XCTAssertNil(got[1], "an email-less own login with a plain name asks first (SF-04)")
        XCTAssertEqual(got[2], "own@example.com")
    }

    // MARK: - B4: the run against a fake claude (SF-05), the plan on the real-shape list (SF-06, SF-07), the flow environment (SF-09, SF-11)

    private var home: URL { sandbox.appendingPathComponent("home") }
    private var workRoot: URL { sandbox.appendingPathComponent("work") }

    /// SF-05: a result without a readable email is never saved silently when an email was expected.
    func test_SF05_unreadableEmailIsNeverSavedSilentlyWhenOneWasExpected() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let x = Account(name: "acct#1", kind: .remote)
        enum Outcome { case threw(String), plan(Flow.Plan) }
        func outcome(_ label: String, _ fake: FakeClaude, accountId: UUID?) async throws -> Outcome {
            let dir = sandbox.appendingPathComponent(label)
            let claude = try fake.write(in: dir.appendingPathComponent("bin"), outDir: dir.appendingPathComponent("out"))
            let kc = FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))
            let runner = ClaudeSignIn(claudePath: claude, workRoot: workRoot, home: home.path, readItem: kc.readItem(_:), deleteItem: kc.deleteItem(_:))
            do {
                let r = try await runner.run(expectedEmail: "me@example.com")
                return .plan(Flow.plan(accountId: accountId, expectedEmail: "me@example.com", resultEmail: r.email, fallbackName: "n", accounts: [x]))
            } catch { return .threw("\(error)") }
        }
        let noFile = FakeClaude(email: nil), emptyJson = FakeClaude(email: nil, rawJson: "{}")
        let cases: [(String, Outcome)] = [
            ("noClaudeJson-withAccount", try await outcome("a", noFile, accountId: x.id)),
            ("noClaudeJson-newAccount", try await outcome("b", noFile, accountId: nil)),
            ("emptyJson-withAccount", try await outcome("c", emptyJson, accountId: x.id)),
            ("emptyJson-newAccount", try await outcome("d", emptyJson, accountId: nil)),
        ]
        let withEmail = try await outcome("e", FakeClaude(email: "me@example.com"), accountId: x.id)
        let withEmailNew = try await outcome("f", FakeClaude(email: "me@example.com"), accountId: nil)
        func text(_ o: Outcome) -> String { switch o { case .threw(let m): "threw \(m)"; case .plan(let p): "plan \(p)" } }
        evidence("given-input.txt", "expected me@example.com; fake claude: no .claude.json, or {}; each with an account id and without; control: email me@example.com")
        evidence("then-outcomes.txt", cases.map { "\($0.0): \(text($0.1))" }.joined(separator: "\n") + "\ncontrol withAccount: \(text(withEmail))\ncontrol newAccount: \(text(withEmailNew))")
        var silent: [String] = []
        for (label, o) in cases {
            switch o {
            case .threw: break
            case .plan(let p): if case .confirmThenReplace = p {} else { silent.append(label) }
            }
        }
        XCTAssertEqual(silent, [], "saved with no check")
        guard case .plan(let pw) = withEmail, case .plan(let pn) = withEmailNew else { return XCTFail("control run failed: \(text(withEmail)) / \(text(withEmailNew))") }
        XCTAssertEqual(pw, .replace(x.id, loginEmail: "me@example.com"))
        // x is an own login without an email, so a new account's sign-in asks (SF-06); its answer decides.
        if case .askWhich(let a, let c) = pn { XCTAssertEqual(a.loginEmail, "me@example.com"); XCTAssertEqual(c, [x.id]) } else { XCTFail("control new account is \(pn)") }
    }

    /// SF-13 (F-1 guard): with no expected email, an unreadable email still returns the login.
    func test_SF13_noExpectedEmailStillReturnsTheLoginWhenItsEmailIsUnreadable() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let dir = sandbox.appendingPathComponent("n")
        let claude = try FakeClaude(email: nil).write(in: dir.appendingPathComponent("bin"), outDir: dir.appendingPathComponent("out"))
        let kc = FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))
        let runner = ClaudeSignIn(claudePath: claude, workRoot: workRoot, home: home.path, readItem: kc.readItem(_:), deleteItem: kc.deleteItem(_:))
        let r = try await runner.run(expectedEmail: nil)
        evidence("given-input.txt", "expected nil; fake claude writes no .claude.json")
        evidence("then-result.txt", "email: \(r.email ?? "nil")")
        XCTAssertNil(r.email)
        XCTAssertFalse(r.payload.isEmpty)
    }

    /// SF-06 (PD-3 default B): a sign-in from a folder row, with email-less own logins in the list, asks first.
    func test_SF06_folderRowSignInDoesNotSilentlyAddASecondAccount() {
        let real = realShapeAccounts(home: "/qa/home")
        let plan = Flow.plan(accountId: nil, expectedEmail: "p3@example.com", resultEmail: "p3@example.com", fallbackName: "n", accounts: real)
        let empty = Flow.plan(accountId: nil, expectedEmail: "p3@example.com", resultEmail: "p3@example.com", fallbackName: "n", accounts: [])
        var withEmails = realShapeAccounts(home: "/qa/home")
        for i in withEmails.indices where withEmails[i].kind == .remote && withEmails[i].provider == .claude { withEmails[i].loginEmail = "own\(i)@example.com" }
        let other = Flow.plan(accountId: nil, expectedEmail: "p3@example.com", resultEmail: "p3@example.com", fallbackName: "n", accounts: withEmails)
        evidence("given-input.txt", describe(real) + "\nno account id; expected and result p3@example.com\nalso: empty list; list whose own logins all have another loginEmail")
        evidence("then-plans.txt", "real-shape: \(plan)\nempty: \(empty)\nall own logins with other emails: \(other)")
        var asked: [UUID]?
        if case .askWhich(_, let c) = plan { asked = c }
        XCTAssertEqual(asked.map(Set.init), Set(real.filter { $0.kind == .remote && $0.provider == .claude }.map(\.id)), "ask which of the 6 own logins, not a silent 7th")
        for (label, p) in [("empty", empty), ("other emails", other)] {
            guard case .append(let a) = p else { XCTFail("\(label): plan is \(p), want append"); continue }
            XCTAssertEqual(a.loginEmail, "p3@example.com", label)
        }
    }

    /// SF-07: a new sign-in as an email an own login already has updates that account.
    func test_SF07_newSignInAsKnownEmailUpdatesThatAccount() {
        var x = Account(name: "Work", kind: .remote); x.loginEmail = "x@example.com"
        let y = Account(name: "y@example.com", kind: .local(configDirPath: "/qa/home/.claude"))
        let before = [y, x]
        let asked = Flow.plan(accountId: nil, expectedEmail: nil, resultEmail: "X@Example.com", fallbackName: "n", accounts: before)
        guard case .askWhich = asked, let plan = Flow.resolve(asked, choice: .existing(x.id), resultEmail: "X@Example.com") else { return XCTFail("plan is \(asked)") }
        let after = Flow.apply(plan, to: before)
        let otherPlan = Flow.plan(accountId: nil, expectedEmail: nil, resultEmail: "other@example.com", fallbackName: "n", accounts: before)
        evidence("given-input.txt", describe(before) + "\nno account id; no expected email; result X@Example.com, then other@example.com")
        evidence("then-plan-and-list.txt", "asked: \(asked)\nanswer X: \(plan)\n" + describe(after) + "\nother: \(otherPlan)")
        XCTAssertEqual(after.map(\.id), before.map(\.id), "no second account")
        XCTAssertEqual(plan.accountId, x.id, "X gets the login")
        guard case .append(let a) = otherPlan else { return XCTFail("other email plan is \(otherPlan)") }
        XCTAssertEqual(a.loginEmail, "other@example.com")
    }

    /// SF-18 (F-3 review): Sign In to Another Account… as an email an own login has asks; the default keeps both.
    func test_SF18_anotherAccountSignInAsKnownEmailAsksBeforeReplacing() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var x = Account(name: "Work", kind: .remote); x.loginEmail = "x@example.com"
        let y = Account(name: "y@example.com", kind: .local(configDirPath: "/qa/home/.claude"))
        let before = [y, x]
        let plan = Flow.plan(accountId: nil, expectedEmail: nil, resultEmail: "X@Example.com", fallbackName: "n", accounts: before)
        // The row's Sign In… names the folder's email: the match is silent there.
        let row = Flow.plan(accountId: nil, expectedEmail: "x@example.com", resultEmail: "x@example.com", fallbackName: "n", accounts: before)
        var log = ["plan: \(plan)", "row door: \(row)"]
        guard case .askWhich(let newAccount, let candidates) = plan else { return XCTFail("plan is \(plan), want askWhich") }
        XCTAssertEqual(candidates, [x.id])
        XCTAssertEqual(row, .replace(x.id, loginEmail: "x@example.com"))
        XCTAssertNil(Flow.resolve(plan, choice: .cancel, resultEmail: "X@Example.com"))
        XCTAssertEqual(Flow.resolve(plan, choice: .newAccount, resultEmail: "X@Example.com"), .append(newAccount))

        // Through the flow: each answer stores for the right account (or nothing).
        for (label, answer) in [("cancel", Flow.Choice.cancel), ("new", .newAccount), ("existing", .existing(x.id))] {
            let box = Box(before); box.chooseAnswer = answer
            let f = Flow(environment: environment(box, claude: try makeClaude("s18\(label)", FakeClaude(email: "X@Example.com")), kc: FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))))
            f.start(expectedEmail: nil, accountId: nil)
            await waitIdle(f)
            log.append("\(label): asked \(box.choices), stored for \(box.stored.map(\.1)), list \(box.accounts.count)")
            XCTAssertEqual(box.choices, ["X@Example.com / Work"], label)
            switch answer {
            case .cancel: XCTAssertEqual(box.stored.count, 0); XCTAssertEqual(box.accounts, before)
            case .newAccount:
                XCTAssertEqual(box.accounts.count, 3); XCTAssertEqual(box.stored.first?.1, box.accounts.last?.id)
                XCTAssertEqual(box.accounts.last?.loginEmail, "X@Example.com"); XCTAssertEqual(box.accounts[2 - 1], x, "X untouched")
            case .existing: XCTAssertEqual(box.accounts.map(\.id), before.map(\.id)); XCTAssertEqual(box.stored.first?.1, x.id)
            }
        }
        evidence("given-input.txt", describe(before) + "\nno account id; no expected email; result X@Example.com; answers Cancel / A new account / existing X; row door: expected x@example.com")
        evidence("then-log.txt", log.joined(separator: "\n"))
    }

    /// SF-20 (F-3 guard): a folder row's sign-in on the real-shape list asks; Cancel stores nothing, the picked account gets the login, a removed pick stores nothing.
    func test_SF20_chooserAnswersDecideWhereTheLoginGoes() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let real = realShapeAccounts(home: home.path)
        let third = real.first { $0.name == "acct#3" }!
        var log: [String] = []
        for (label, answer) in [("cancel", Flow.Choice.cancel), ("new", .newAccount), ("acct3", .existing(third.id)), ("removed", .existing(third.id))] {
            let box = Box(real); box.chooseAnswer = answer
            if label == "removed" { box.onChoose = { box.accounts.removeAll { $0.id == third.id } } }
            let f = Flow(environment: environment(box, claude: try makeClaude("s20\(label)", FakeClaude(email: "p3@example.com")), kc: FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))))
            f.start(expectedEmail: "p3@example.com", accountId: nil)
            await waitIdle(f)
            log.append("\(label): asked \(box.choices.count), stored for \(box.stored.map(\.1)), list \(box.accounts.count), email on acct#3: \(box.accounts.first { $0.id == third.id }?.loginEmail ?? "nil")")
            XCTAssertEqual(box.choices.count, 1, label)
            switch label {
            case "cancel": XCTAssertEqual(box.stored.count, 0); XCTAssertEqual(box.accounts, real)
            case "new":
                XCTAssertEqual(box.accounts.count, real.count + 1); XCTAssertEqual(box.stored.first?.1, box.accounts.last?.id)
                XCTAssertEqual(box.accounts.filter { $0.loginEmail != nil }.count, 1, "acct#3 untouched")
            case "acct3":
                XCTAssertEqual(box.accounts.map(\.id), real.map(\.id)); XCTAssertEqual(box.stored.first?.1, third.id)
                XCTAssertEqual(box.accounts.first { $0.id == third.id }?.loginEmail, "p3@example.com")
            default: XCTAssertEqual(box.stored.count, 0, "a pick removed while the question was open stores nothing")
            }
        }
        evidence("given-input.txt", describe(real) + "\nrow Sign In for p3@example.com; answers Cancel / A new account / acct#3 / acct#3 removed during the question")
        evidence("then-log.txt", log.joined(separator: "\n"))
    }

    /// SF-21 (run C review guard): the chooser's pop-up keeps repeated names and maps each item to its own account.
    func test_SF21_chooserMapsEachPickToItsOwnAccountWhenNamesRepeat() {
        let list = [Account(name: "Work", kind: .remote), Account(name: "Work", kind: .remote), Account(name: "Home", kind: .remote), Account(name: "A new account", kind: .remote)]
        let popup = Flow.chooserPopup(candidates: list)
        let titles = popup.itemTitles
        let got = (0..<popup.numberOfItems).map { i in Flow.choice(forTag: popup.item(at: i)!.tag, candidates: list) }
        evidence("given-input.txt", "candidates [Work, Work, Home, 'A new account']")
        evidence("then-items.txt", "\(titles)\nselected tag \(popup.selectedTag())\n\(got)")
        XCTAssertEqual(titles, ["A new account", "Work", "Work", "Home", "A new account"])
        XCTAssertEqual(popup.selectedTag(), 0)
        XCTAssertEqual(got, [.newAccount] + list.map { Flow.Choice.existing($0.id) })
    }

    /// SF-14 (F-3 guard): an email that only a Claude Code login has still adds an own login.
    func test_SF14_signInAsAClaudeCodeLoginsEmailStillAddsAnOwnLogin() {
        let y = Account(name: "y@example.com", kind: .local(configDirPath: "/qa/home/.claude-y"))
        let plan = Flow.plan(accountId: nil, expectedEmail: nil, resultEmail: "y@example.com", fallbackName: "n", accounts: [y])
        evidence("given-input.txt", "list [Claude Code login y@example.com]; no account id; result y@example.com")
        evidence("then-plan.txt", "\(plan)")
        guard case .append(let a) = plan else { return XCTFail("plan is \(plan)") }
        XCTAssertEqual(a.kind, .remote)
        XCTAssertEqual(a.loginEmail, "y@example.com")
    }

    // MARK: H-9 environment

    /// An in-memory stand-in for the app: account list, login store, confirm answer, refresh counter.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        var accounts: [Account]
        var frontmost = false
        var confirmAnswer = true
        var chooseAnswer = Flow.Choice.newAccount
        var onChoose: (() -> Void)?
        private var _choices: [String] = []
        private var _stored: [(Data, UUID)] = []
        private var _asked: [String] = []
        private var _refreshed = 0
        private var _reports: [String] = []
        init(_ accounts: [Account]) { self.accounts = accounts }
        var stored: [(Data, UUID)] { lock.withLock { _stored } }
        var asked: [String] { lock.withLock { _asked } }
        var refreshed: Int { lock.withLock { _refreshed } }
        var reports: [String] { lock.withLock { _reports } }
        var choices: [String] { lock.withLock { _choices } }
        func choose(_ e: String?, _ c: [Account]) -> Flow.Choice {
            lock.withLock { _choices.append("\(e ?? "nil") / \(c.map(\.name).joined(separator: ","))") }
            onChoose?()
            return chooseAnswer
        }
        func report(_ m: String) { lock.withLock { _reports.append(m) } }
        func store(_ d: Data, _ id: UUID) { lock.withLock { _stored.append((d, id)) } }
        func ask(_ e: String?, _ n: String) -> Bool { lock.withLock { _asked.append("\(e ?? "nil") / \(n)") }; return confirmAnswer }
        func refresh() { lock.withLock { _refreshed += 1 } }
    }

    private func environment(_ box: Box, claude: String, kc: FakeKeychain) -> Flow.Environment {
        var env = Flow.Environment()
        env.findClaude = { claude }
        env.workRoot = workRoot
        env.readItem = kc.readItem(_:)
        env.deleteItem = kc.deleteItem(_:)
        env.storeLogin = { box.store($0, $1) }
        env.accounts = { box.accounts }
        env.setAccounts = { list, _ in box.accounts = list }
        env.refresh = { box.refresh() }
        env.confirm = { box.ask($0, $1) }
        env.choose = { box.choose($0, $1) }
        env.report = { box.report($0) }
        env.isFrontmost = { box.frontmost }
        return env
    }

    private func waitIdle(_ flow: Flow) async {
        let end = Date().addingTimeInterval(20)
        while flow.running && Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
        if flow.running { XCTFail("HARNESS: the flow did not finish in 20 s") }
    }

    private func makeClaude(_ label: String, _ fake: FakeClaude) throws -> String {
        let dir = sandbox.appendingPathComponent(label)
        return try fake.write(in: dir.appendingPathComponent("bin"), outDir: dir.appendingPathComponent("out"))
    }

    private func leftovers() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: workRoot.path)) ?? []) }

    /// Quitting from a menu: AppKit waits inside a main-queue block, so only the run loop goes on.
    private func quit(for seconds: TimeInterval = 5, limit: TimeInterval = 80, browserLimit: TimeInterval = 10) {
        let ready = Flow.finishForQuit(limit: limit, browserLimit: browserLimit) {}
        var ended = false
        Task.detached { await ready.value; onMainRunLoop { ended = true } }
        let end = Date().addingTimeInterval(seconds)
        while !ended && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(ended, "quitting still waits after \(seconds) s")
    }

    private func waitFor(_ what: String, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(10)
        while !done() && Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(done(), "HARNESS: \(what)")
    }

    /// SF-30: quitting while a finished sign-in is being saved: the account is in the list, once.
    func test_SF30_quitWhileALoginIsSavedStillListsItsAccount() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        for refused in [false, true] {
            let box = Box([])
            var env = environment(box, claude: try makeClaude("s30\(refused)", FakeClaude(email: "new@example.com")), kc: FakeKeychain(serveAny: QAPayload.login(expiresAt: 1)))
            env.storeLogin = { @Sendable data, id in
                box.store(data, id)
                try await Task.sleep(nanoseconds: 500_000_000)
                if refused { throw CredentialError.denied }
            }
            let flow = Flow(environment: env)
            flow.start(expectedEmail: nil, accountId: nil)
            await waitFor("the login is being saved") { !box.stored.isEmpty }
            quit()
            XCTAssertEqual(box.accounts.map(\.id), refused ? [] : box.stored.map(\.1))
            await waitIdle(flow)
            XCTAssertEqual(box.accounts.count, refused ? 0 : 1, "listed twice")
            XCTAssertEqual(box.refreshed, 0)
            XCTAssertEqual(box.reports, [], "no alert while quitting")
        }
    }

    /// SF-31: quitting while the browser is open: the throwaway folder and its Keychain item are gone, nothing is saved.
    func test_SF31_quitDuringTheBrowserStepLeavesNothingBehind() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let box = Box([]), kc = FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))
        let flow = Flow(environment: environment(box, claude: try makeClaude("s31", FakeClaude(sleep: 8)), kc: kc))
        flow.start(expectedEmail: nil, accountId: nil)
        await waitFor("claude runs") { flow.url != nil }
        XCTAssertEqual(leftovers().count, 1)
        quit()
        XCTAssertEqual(leftovers(), [])
        XCTAssertEqual(kc.deletes.count, 1)
        await waitIdle(flow)
        XCTAssertEqual(box.stored.count, 0)
        XCTAssertEqual(box.accounts, [])
    }

    /// SF-32: a browser step that will not stop does not cost another sign-in its account, and the quit still ends.
    func test_SF32_aHangingBrowserStepDoesNotCostAnotherLoginItsAccount() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let hangs = sandbox.appendingPathComponent("hangs")
        try "#!/bin/sh\ntrap '' TERM\necho 'https://claude.ai/oauth/authorize?code=true'\nfor i in 1 2 3 4; do sleep 1; done\n".write(to: hangs, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hangs.path)
        let stuckBox = Box([]), box = Box([])
        let stuck = Flow(environment: environment(stuckBox, claude: hangs.path, kc: FakeKeychain()))
        stuck.start(expectedEmail: nil, accountId: nil)
        await waitFor("the browser step runs") { stuck.url != nil }
        var env = environment(box, claude: try makeClaude("s32", FakeClaude(email: "new@example.com")), kc: FakeKeychain(serveAny: QAPayload.login(expiresAt: 1)))
        env.storeLogin = { @Sendable data, id in
            box.store(data, id)
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let flow = Flow(environment: env)
        flow.start(expectedEmail: nil, accountId: nil)
        await waitFor("the login is being saved") { !box.stored.isEmpty }
        let start = Date()
        quit(browserLimit: 0.2)  // the save takes longer than this
        XCTAssertEqual(box.accounts.map(\.id), box.stored.map(\.1))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.5, "waited for the browser step")
        await waitIdle(flow)
        await waitIdle(stuck)
    }

    /// SF-09: the flow stores the login although nothing holds the sheet's reference any more.
    func test_SF09_flowStoresAfterItsSheetIsGone() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let list = realShapeAccounts(home: home.path)
        var log: [String] = []

        // 1. a new account; the only reference to the flow is dropped at once.
        let box1 = Box(list), kc1 = FakeKeychain(serveAny: QAPayload.login(expiresAt: 1, mcp: true))
        var flow: Flow? = Flow(environment: environment(box1, claude: try makeClaude("c1", FakeClaude(email: "new@example.com", sleep: 1)), kc: kc1))
        weak var weakFlow = flow
        flow!.start(expectedEmail: nil, accountId: nil, fallbackName: "n")
        let probe = flow!
        flow = nil
        await waitIdle(probe)
        let end = Date().addingTimeInterval(5)
        while box1.refreshed == 0 && Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
        _ = weakFlow
        let keys = box1.stored.first.flatMap { try? JSONSerialization.jsonObject(with: $0.0) as? [String: Any] }.map { Array($0.keys) }
        log.append("new account: stored \(box1.stored.count), keys \(keys ?? []), list \(list.count) -> \(box1.accounts.count), refreshed \(box1.refreshed), leftovers \(leftovers()), deletes \(kc1.deletes.count)")
        XCTAssertEqual(box1.stored.count, 1, "login store calls")
        XCTAssertEqual(keys, ["claudeAiOauth"])
        XCTAssertEqual(box1.accounts.count, list.count + 1)
        XCTAssertEqual(box1.stored.first?.1, box1.accounts.last?.id, "stored for the new account's id")
        XCTAssertEqual(box1.accounts.last?.name, "new@example.com")
        XCTAssertEqual(leftovers(), [], "throwaway folder")
        XCTAssertEqual(kc1.deletes.count, 1)
        XCTAssertFalse(kc1.deletes.first.map(kc1.has) ?? true, "throwaway item deleted")

        // 2. sign in again with no known email: Cancel stores nothing, Use This Login stores once.
        let acct2 = list[2]
        for (label, answer) in [("cancel", false), ("use", true)] {
            let box = Box(list); box.confirmAnswer = answer
            let f = Flow(environment: environment(box, claude: try makeClaude("c2\(label)", FakeClaude(email: "p2@example.com")), kc: FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))))
            f.start(expectedEmail: nil, accountId: acct2.id)
            await waitIdle(f)
            log.append("again/\(label): asked \(box.asked), stored \(box.stored.count), list changed \(box.accounts != list)")
            XCTAssertEqual(box.asked, ["p2@example.com / acct#2"], label)
            XCTAssertEqual(box.stored.count, answer ? 1 : 0, label)
            if answer { XCTAssertEqual(box.accounts[2].loginEmail, "p2@example.com") }
            else { XCTAssertEqual(box.accounts, list, "cancel leaves the list unchanged"); XCTAssertEqual(box.refreshed, 0) }
        }

        // 3. wrong account.
        let boxW = Box(list)
        let fw = Flow(environment: environment(boxW, claude: try makeClaude("c3", FakeClaude(email: "other@example.com")), kc: FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))))
        var x = list[3]; x.loginEmail = "p3@example.com"
        boxW.accounts[3] = x
        fw.start(expectedEmail: "p3@example.com", accountId: x.id)
        await waitIdle(fw)
        log.append("wrong account: stored \(boxW.stored.count), error \(fw.error ?? "nil")")
        XCTAssertEqual(boxW.stored.count, 0)
        XCTAssertTrue(fw.error?.contains("other@example.com") == true, "error \(fw.error ?? "nil")")

        evidence("given-input.txt", "real-shape list; fake claude waits 1 s; (1) new account new@example.com, flow released at once; (2) acct#2, no expected email, answer Cancel / Use This Login, result p2@example.com; (3) acct#3 expects p3@example.com, browser signs in as other@example.com")
        evidence("then-log.txt", log.joined(separator: "\n"))
    }

    /// SF-11: a sign-in that ends after its account was removed stores nothing.
    func test_SF11_signInFinishingAfterRemovalStoresNothing() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var x = Account(name: "Work", kind: .remote); x.loginEmail = "x@example.com"
        let a = Account(name: "a@example.com", kind: .local(configDirPath: "/qa/home/.claude"))
        let b = Account(name: "acct#2", kind: .remote)
        let box = Box([a, x, b])
        let flow = Flow(environment: environment(box, claude: try makeClaude("c", FakeClaude(email: "x@example.com", sleep: 1)), kc: FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))))
        flow.start(expectedEmail: Flow.expectedEmail(for: x), accountId: x.id)
        box.accounts.removeAll { $0.id == x.id }
        await waitIdle(flow)
        evidence("given-input.txt", "list [a, Work(x@example.com), acct#2]; sign in again for Work; Work removed while the fake claude waits 1 s; result x@example.com")
        evidence("then-state.txt", "login store calls: \(box.stored.count)\nlist:\n" + describe(box.accounts) + "\nerror: \(flow.error ?? "nil")")
        XCTAssertEqual(box.accounts, [a, b], "the list is unchanged")
        XCTAssertEqual(box.stored.count, 0, "an orphan Keychain item for a removed account")
    }

    /// SF-15 (F-6 guard): removing an unrelated account meanwhile does not stop a new-account sign-in.
    func test_SF15_newAccountSignInStoresEvenWhenAnotherAccountIsRemoved() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let a = Account(name: "a@example.com", kind: .local(configDirPath: "/qa/home/.claude"))
        let b = Account(name: "acct#2", kind: .remote)
        let box = Box([a, b])
        let flow = Flow(environment: environment(box, claude: try makeClaude("c", FakeClaude(email: "new@example.com", sleep: 1)), kc: FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))))
        flow.start(expectedEmail: nil, accountId: nil)
        box.accounts.removeAll { $0.id == b.id }
        await waitIdle(flow)
        evidence("given-input.txt", "list [a, acct#2]; new account sign-in; acct#2 removed while the fake waits 1 s; result new@example.com")
        evidence("then-state.txt", "login store calls: \(box.stored.count)\nlist:\n" + describe(box.accounts))
        XCTAssertEqual(box.stored.count, 1)
        XCTAssertEqual(box.accounts.map(\.name), ["a@example.com", "new@example.com"])
    }

    /// SF-16 (F-6 guard): an account removed while its login is being stored loses that login again.
    func test_SF16_accountRemovedDuringStoreLosesTheLoginAgain() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var x = Account(name: "Work", kind: .remote); x.loginEmail = "x@example.com"
        let a = Account(name: "a@example.com", kind: .local(configDirPath: "/qa/home/.claude"))
        let box = Box([a, x])
        let kc = FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))
        var env = environment(box, claude: try makeClaude("c", FakeClaude(email: "x@example.com")), kc: kc)
        env.storeLogin = { box.store($0, $1); box.accounts.removeAll { $0.id == x.id } }   // removal lands during the store
        let flow = Flow(environment: env)
        flow.start(expectedEmail: Flow.expectedEmail(for: x), accountId: x.id)
        await waitIdle(flow)
        evidence("given-input.txt", "list [a, Work(x@example.com)]; sign in again for Work; Work removed during the login store; result x@example.com")
        evidence("then-state.txt", "keychain deletes: \(kc.deletes)\nlist:\n" + describe(box.accounts))
        XCTAssertTrue(kc.deletes.contains("AgentsMonitor-account-\(x.id.uuidString)"), "\(kc.deletes)")
        XCTAssertEqual(box.accounts, [a])
        XCTAssertEqual(box.refreshed, 0)
    }

    /// SF-12 (XFAIL-S): a failed sign-in whose sheet is gone still reports why.
    func test_SF12_failureAfterSheetClosedIsReported() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var x = Account(name: "Work", kind: .remote); x.loginEmail = "a@example.com"
        let a = Account(name: "me@example.com", kind: .local(configDirPath: "/qa/home/.claude"))
        let list = [a, x]
        func run(_ label: String, email: String, cancelAfter: Bool = false) async throws -> Box {
            let box = Box(list)
            let kc = FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))
            var flow: Flow? = Flow(environment: environment(box, claude: try makeClaude(label, FakeClaude(email: email, sleep: 1)), kc: kc))
            flow!.start(expectedEmail: Flow.expectedEmail(for: x), accountId: x.id)
            let probe = flow!
            flow = nil  // the sheet is gone: nobody reads flow.error
            if cancelAfter { try await Task.sleep(nanoseconds: 300_000_000); probe.cancel() }
            await waitIdle(probe)
            return box
        }
        let wrong = try await run("w", email: "b@example.com")
        let good = try await run("g", email: "a@example.com")
        let cancelled = try await run("c", email: "a@example.com", cancelAfter: true)
        let want = Flow.message(ClaudeSignIn.Failure.wrongAccount("b@example.com"), expected: "a@example.com")
        evidence("given-input.txt", "list [me@example.com, Work(a@example.com)]; sign in again for Work; flow released at once; fake claude waits 1 s and signs in as b@example.com; controls: a@example.com, and a cancel")
        evidence("then-reports.txt", "wrong: \(wrong.reports)\nwanted: \([want ?? "nil"])\ngood: \(good.reports), stored \(good.stored.count)\ncancelled: \(cancelled.reports), stored \(cancelled.stored.count)\nwrong stored \(wrong.stored.count), list unchanged \(wrong.accounts == list)")
        XCTAssertNotNil(want)
        XCTAssertEqual(wrong.stored.count, 0)
        XCTAssertEqual(wrong.accounts, list)
        XCTAssertEqual(good.reports, [], "a good end reports nothing")
        XCTAssertEqual(cancelled.reports, [], "a cancel reports nothing")
        XCTAssertEqual(wrong.reports, [want ?? ""], "the failure is lost with the sheet")
    }

    /// SF-17 (F-10 guard): a failure shown by an open sheet in front is not also raised as an alert; one the user can't see is.
    func test_SF17_reportOnlyWhenNoSheetIsInFront() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var x = Account(name: "Work", kind: .remote); x.loginEmail = "a@example.com"
        func run(_ label: String, email: String, viewers: Int, frontmost: Bool, cancel: Bool = false) async throws -> (Box, Flow) {
            let box = Box([x]); box.frontmost = frontmost
            let kc = FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))
            let flow = Flow(environment: environment(box, claude: try makeClaude(label, FakeClaude(email: email, sleep: 1)), kc: kc))
            flow.viewers = viewers
            flow.start(expectedEmail: "a@example.com", accountId: x.id)
            if cancel { try await Task.sleep(nanoseconds: 300_000_000); flow.cancel() }
            await waitIdle(flow)
            return (box, flow)
        }
        let (sheetFront, f1) = try await run("a", email: "b@example.com", viewers: 1, frontmost: true)
        let (sheetBehind, f2) = try await run("b", email: "b@example.com", viewers: 1, frontmost: false)
        let (noSheet, _) = try await run("c", email: "b@example.com", viewers: 0, frontmost: true)
        let (cancelled, _) = try await run("d", email: "a@example.com", viewers: 0, frontmost: false, cancel: true)
        evidence("then-reports.txt", "sheet open + in front: \(sheetFront.reports.count), error set \(f1.error != nil)\nsheet open, app not in front: \(sheetBehind.reports.count), error set \(f2.error != nil)\nno sheet: \(noSheet.reports.count)\ncancelled, no sheet: \(cancelled.reports.count)")
        XCTAssertEqual(sheetFront.reports, [], "the sheet shows it")
        XCTAssertNotNil(f1.error)
        XCTAssertEqual(sheetBehind.reports.count, 1, "the sheet is not in front")
        XCTAssertNotNil(f2.error)
        XCTAssertEqual(noSheet.reports.count, 1)
        XCTAssertEqual(cancelled.reports, [])
    }

    /// SF-22 (F-10 guard): the sheet's own Cancel stops a running sign-in and raises no alert later; without it the sign-in runs on.
    func test_SF22_sheetCancelStopsARunningSignIn() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var x = Account(name: "Work", kind: .remote); x.loginEmail = "a@example.com"
        func run(_ label: String, viaSheetCancel: Bool) async throws -> (box: Box, closed: Bool, stillRunning: Bool) {
            let box = Box([x]); box.frontmost = false
            let flow = Flow(environment: environment(box, claude: try makeClaude(label, FakeClaude(email: "b@example.com", sleep: 3)), kc: FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))))
            flow.start(expectedEmail: "a@example.com", accountId: x.id)
            try await Task.sleep(nanoseconds: 300_000_000)
            var closed = false
            if viaSheetCancel { flow.cancelAndClose { closed = true } } else { closed = true }  // the control: the sheet closes and nothing cancels
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let stillRunning = flow.running
            await waitIdle(flow)
            return (box, closed, stillRunning)
        }
        let cancelled = try await run("a", viaSheetCancel: true)
        let control = try await run("b", viaSheetCancel: false)
        evidence("then-log.txt", "sheet Cancel: closed \(cancelled.closed), running after 1s \(cancelled.stillRunning), reports \(cancelled.box.reports.count)\nsheet closed alone: running after 1s \(control.stillRunning), reports \(control.box.reports.count)")
        XCTAssertTrue(cancelled.closed)
        XCTAssertFalse(cancelled.stillRunning, "Cancel stops the run")
        XCTAssertEqual(cancelled.box.reports, [], "a cancelled sign-in raises no alert")
        XCTAssertTrue(control.stillRunning, "control: closing alone lets it run")
        XCTAssertEqual(control.box.reports.count, 1, "control: it finishes and, with no sheet, alerts")
    }
}
