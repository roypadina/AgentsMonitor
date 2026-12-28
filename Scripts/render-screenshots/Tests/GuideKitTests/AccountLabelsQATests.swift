import XCTest
import AgentsMonitorKit
@testable import render

/// ST (app side): how an account is labelled and when its card offers a sign-in.
@MainActor
final class AccountLabelsQATests: QACase {
    private let claudeCode = Account(name: "cc@example.com", kind: .local(configDirPath: "/qa/home/.claude"))
    private let codex = Account(name: "codex@example.com", kind: .local(configDirPath: "/qa/home/.codex"), provider: .codex)
    private let own = Account(name: "acct#1", kind: .remote)

    private func states() -> [(String, AccountState)] {
        [("needsCredentialsRepaste", .needsCredentialsRepaste), ("needsReauth", .needsReauth), ("keychainDenied", .keychainDenied),
         ("notLoggedIn", .notLoggedIn), ("ok", .ok(UsageSnapshot(limits: [], spend: nil)))]
    }

    /// ST-02: labels by kind and provider; the link where only a sign-in brings the login back; the notes.
    func test_ST02_labelsAndSignInAgainLinkByKindAndState() {
        let kinds: [(String, Account)] = [("Claude Code login", claudeCode), ("Codex login", codex), ("Own login", own)]
        var lines: [String] = []
        for (want, account) in kinds {
            XCTAssertEqual(AccountsTab.loginLabel(account), want)
            for (label, state) in states() {
                let link = AccountCard.offersSignInAgain(account: account, state: state)
                lines.append("\(want) | \(label) | link=\(link) | note=\(compactNote(account: account, state: state)?.text ?? "nil")")
                XCTAssertEqual(link, label == "needsCredentialsRepaste" || (want == "Claude Code login" && ["needsReauth", "notLoggedIn"].contains(label))
                    || (want == "Own login" && ["keychainDenied", "notLoggedIn"].contains(label)), "link \(want) \(label)")
            }
        }
        evidence("given-kinds-and-states.txt", "3 kinds x 5 states")
        evidence("then-labels-links-notes.txt", lines.joined(separator: "\n"))
        func note(_ a: Account, _ s: AccountState) -> String? { compactNote(account: a, state: s)?.text }
        XCTAssertEqual(note(own, .needsCredentialsRepaste), "Credentials expired")
        XCTAssertEqual(note(claudeCode, .needsReauth), "Login token expired — open Claude Code in this profile")
        XCTAssertEqual(note(codex, .needsReauth), "Login token expired — run codex in this profile")
        XCTAssertEqual(note(claudeCode, .keychainDenied), "Keychain access denied")
        XCTAssertEqual(note(claudeCode, .notLoggedIn), "Not logged in")
    }

    /// ST-04 (DECISION PD-1, answered B): a Claude Code login that ran out, or has none (setup-token profile), offers a sign-in.
    func test_ST04_claudeCodeLoginThatRanOutOffersSignIn() {
        let offered = AccountCard.offersSignInAgain(account: claudeCode, state: .needsReauth)
        let noLoginOffered = AccountCard.offersSignInAgain(account: claudeCode, state: .notLoggedIn)
        let codexOffered = AccountCard.offersSignInAgain(account: codex, state: .needsReauth)
        let others = [("ok", AccountState.ok(UsageSnapshot(limits: [], spend: nil))), ("keychainDenied", .keychainDenied)]
            .map { ($0.0, AccountCard.offersSignInAgain(account: claudeCode, state: $0.1)) }
        evidence("given-cases.txt", "Claude Code login in needsReauth; Codex login in needsReauth; Claude Code login in ok, keychainDenied, notLoggedIn")
        evidence("then-offers.txt", "claudeCode needsReauth: \(offered)\ncodex needsReauth: \(codexOffered)\n" + others.map { "claudeCode \($0.0): \($0.1)" }.joined(separator: "\n"))
        XCTAssertTrue(offered, "a Claude Code login in needsReauth offers a sign-in that keeps the account")
        XCTAssertTrue(noLoginOffered, "a Claude Code folder with no login (setup-token profile) offers a sign-in")
        XCTAssertFalse(codexOffered)
        for (label, v) in others { XCTAssertFalse(v, label) }
    }

    /// ST-06 (F-2 guard): the account menu offers Sign In Again… for Claude accounts of both kinds, never for Codex.
    func test_ST06_accountMenuOffersSignInAgainForClaudeAccountsOnly() {
        let got = [own, claudeCode, codex].map { ClaudeSignInFlow.offersSignInAgainInMenu($0) }
        evidence("given-accounts.txt", "own login, Claude Code login, Codex login")
        evidence("then-offers.txt", "\(got)")
        XCTAssertEqual(got, [true, true, false])
    }

    /// ST-07 (F-2 guard): a pasted login at Sign In Again… turns a Claude Code login into an own login; "other Mac" only appends.
    func test_ST07_pastedLoginTurnsAClaudeCodeLoginIntoAnOwnLogin() {
        let before = [own, claudeCode]
        let again = RemoteCredentialsSheet.savedList(mode: .repaste(accountId: claudeCode.id, accountName: "x"), accountId: claudeCode.id, accounts: before)
        let add = RemoteCredentialsSheet.savedList(mode: .add, accountId: UUID(), accounts: before)
        evidence("given-input.txt", "own login + Claude Code login; paste at Sign In Again for the Claude Code login; paste at Add from Another Mac")
        evidence("then-lists.txt", "again: \(again.map(\.kind))\nadd: \(add.map(\.name))")
        XCTAssertEqual(again.map(\.id), before.map(\.id))
        XCTAssertEqual(again[1].kind, .remote)
        XCTAssertEqual(again[0], own)
        XCTAssertEqual(add.count, 3)
        XCTAssertEqual(add[2].kind, .remote)
        XCTAssertEqual(add[2].name, "Claude Account (other Mac)")
        XCTAssertEqual(Array(add.prefix(2)), before, "the other accounts keep their kinds")
    }
}
