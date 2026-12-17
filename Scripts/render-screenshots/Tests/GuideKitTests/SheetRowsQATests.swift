import XCTest
import AgentsMonitorKit
@testable import render

/// SH: what each folder row of Add Claude Account offers, and when a folder counts as added.
@MainActor
final class SheetRowsQATests: QACase {
    private typealias Sheet = AddClaudeAccountSheet

    /// SH-01: Added, a spinner, Add + Sign In, or Sign In alone.
    func test_SH01_rowOffersActionsByLoginStatus() {
        let statuses: [(String, ClaudeProfiles.LoginStatus?)] = [("unchecked", nil), ("none", .none), ("stale", .stale), ("live", .live)]
        var lines: [String] = []
        for (label, st) in statuses {
            for added in [true, false] { lines.append("\(label) added=\(added) -> \(Sheet.rowActions(status: st, added: added))") }
        }
        evidence("given-statuses.txt", statuses.map(\.0).joined(separator: ", ") + " x added true/false")
        evidence("then-actions.txt", lines.joined(separator: "\n"))
        for (label, st) in statuses { XCTAssertEqual(Sheet.rowActions(status: st, added: true), [.added], "added, \(label)") }
        XCTAssertEqual(Sheet.rowActions(status: nil, added: false), [.spinner])
        XCTAssertEqual(Sheet.rowActions(status: .stale, added: false), [.add, .signIn])
        XCTAssertEqual(Sheet.rowActions(status: ClaudeProfiles.LoginStatus.none, added: false), [.signIn])
    }

    /// SH-02 (DECISION PD-2, default A = today): a live folder offers Add only.
    func test_SH02_liveFolderOffersAddOnly() {
        let got = Sheet.rowActions(status: .live, added: false)
        evidence("given-status.txt", "status live, not added; PD-2 default A: Add only")
        evidence("then-actions.txt", "\(got)")
        XCTAssertEqual(got, [.add])
    }

    /// SH-03: four ways to match, four near misses.
    func test_SH03_folderCountsAsAddedByPathOrEmail() {
        let folder = ClaudeProfiles.Profile(path: "/qa/home/.claude-work", email: "me@example.com")
        let noEmail = ClaudeProfiles.Profile(path: "/qa/home/.claude-work", email: nil)
        func own(_ name: String, login: String? = nil, provider: Provider = .claude) -> Account {
            var a = Account(name: name, kind: .remote, provider: provider); a.loginEmail = login; return a
        }
        let local = Account(name: "x", kind: .local(configDirPath: folder.path))
        let otherLocal = Account(name: "y", kind: .local(configDirPath: "/qa/home/.claude-other"))
        let rows: [(String, ClaudeProfiles.Profile, [Account], [UUID: String], Bool)] = [
            ("local login on the folder's path", folder, [local], [:], true),
            ("own login named ME@example.com", folder, [own("ME@example.com")], [:], true),
            ("own login with loginEmail me@example.com", folder, [own("acct#1", login: "me@example.com")], [:], true),
            ("local login elsewhere, polled email me@example.com", folder, [otherLocal], [otherLocal.id: "me@example.com"], true),
            ("codex account named me@example.com", folder, [own("me@example.com", provider: .codex)], [:], false),
            ("own login acct#1 without email", folder, [own("acct#1")], [:], false),
            ("claude account with another email", folder, [own("other@example.com")], [:], false),
            ("folder without email, account elsewhere", noEmail, [own("me@example.com"), otherLocal], [otherLocal.id: "me@example.com"], false),
            ("folder without email, account on its path", noEmail, [local], [:], true),
        ]
        evidence("given-cases.txt", rows.map { "\($0.0) -> expect added=\($0.4)" }.joined(separator: "\n"))
        let got = rows.map { Sheet.isAdded(profile: $0.1, accounts: $0.2, accountEmails: $0.3) }
        evidence("then-isAdded.txt", zip(rows, got).map { "\($0.0.0) -> \($0.1)" }.joined(separator: "\n"))
        for (row, g) in zip(rows, got) { XCTAssertEqual(g, row.4, row.0) }
    }

    /// SH-04: Add names the account by the folder's email, else by the folder.
    func test_SH04_addMakesClaudeCodeLoginNamedByEmailOrFolder() {
        let path = "/qa/home/.claude-work"
        let withEmail = Sheet.newLocalAccount(for: .init(path: path, email: "me@example.com"))
        let without = Sheet.newLocalAccount(for: .init(path: path, email: nil))
        evidence("then-accounts.txt", describe([withEmail, without]))
        for a in [withEmail, without] {
            XCTAssertEqual(a.kind, .local(configDirPath: path))
            XCTAssertEqual(a.provider, .claude)
            XCTAssertNil(a.loginEmail)
        }
        XCTAssertEqual(withEmail.name, "me@example.com")
        XCTAssertEqual(without.name, ".claude-work")
    }

    /// SH-05 (F-3 part 2): Add on a folder an email-less own login already monitors asks first.
    func test_SH05_addDoesNotSilentlyAddASecondAccount() {
        let real = realShapeAccounts(home: "/qa/home")
        let folder = ClaudeProfiles.Profile(path: "/qa/home/.claude-p3", email: "p3@example.com")
        let noEmail = ClaudeProfiles.Profile(path: "/qa/home/.claude-p3", email: nil)
        var withEmails = real
        for i in withEmails.indices where withEmails[i].kind == .remote && withEmails[i].provider == .claude { withEmails[i].loginEmail = "own\(i)@example.com" }
        let plan = Sheet.addPlan(profile: folder, accounts: real)
        let empty = Sheet.addPlan(profile: folder, accounts: [])
        let other = Sheet.addPlan(profile: folder, accounts: withEmails)
        let nothingToName = Sheet.addPlan(profile: noEmail, accounts: real)
        evidence("given-input.txt", describe(real) + "\nfolder .claude-p3 (p3@example.com); also: empty list; own logins with other loginEmails; folder without email")
        evidence("then-plans.txt", "real-shape: \(plan)\nempty: \(empty)\nother emails: \(other)\nno folder email: \(nothingToName)")
        let ownIds = real.filter { $0.kind == .remote && $0.provider == .claude }.map(\.id)
        var asked: [UUID]?
        if case .askWhich(_, let c) = plan { asked = c }
        XCTAssertEqual(asked.map(Set.init), Set(ownIds), "ask which of the 6 own logins")
        for (label, p) in [("empty", empty), ("other emails", other), ("no folder email", nothingToName)] {
            guard case .add(let a) = p else { XCTFail("\(label): plan is \(p), want a plain add"); continue }
            XCTAssertEqual(a.kind, .local(configDirPath: folder.path), label)
        }
    }

    /// SH-06 (F-3 guard): the answer at Add: an existing own login learns the folder's email and nothing is added; "new" adds the folder.
    func test_SH06_addAnswerRecordsTheEmailOnTheExistingAccountOrAddsTheFolder() {
        let real = realShapeAccounts(home: "/qa/home")
        let folder = ClaudeProfiles.Profile(path: "/qa/home/.claude-p3", email: "p3@example.com")
        let plan = Sheet.addPlan(profile: folder, accounts: real)
        let third = real.first { $0.name == "acct#3" }!
        let picked = Sheet.applyAdd(plan, choice: .existing(third.id), accounts: real, email: folder.email)
        let new = Sheet.applyAdd(plan, choice: .newAccount, accounts: real, email: folder.email)
        let cancel = Sheet.applyAdd(plan, choice: .cancel, accounts: real, email: folder.email)
        evidence("given-input.txt", describe(real) + "\nfolder .claude-p3 (p3@example.com); answers: acct#3, A new account, Cancel")
        evidence("then-lists.txt", "picked: \(picked.map(describe) ?? "nil")\nnew: \(new.map(describe) ?? "nil")\ncancel: \(cancel == nil)")
        XCTAssertEqual(picked?.map(\.id), real.map(\.id), "nothing added")
        XCTAssertEqual(picked?.first { $0.id == third.id }?.loginEmail, "p3@example.com")
        XCTAssertEqual(picked?.first { $0.id == third.id }?.kind, .remote, "its login stays its own")
        XCTAssertEqual(picked?.filter { $0.loginEmail != nil }.count, 1, "no other account learns the email")
        XCTAssertEqual(new?.count, real.count + 1)
        XCTAssertEqual(new?.last?.kind, .local(configDirPath: folder.path))
        XCTAssertNil(cancel)
    }
}
