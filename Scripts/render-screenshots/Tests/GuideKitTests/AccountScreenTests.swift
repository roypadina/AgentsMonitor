import XCTest
@testable import AgentsMonitorKit
@testable import render

/// What the account, alert and spend-alert screens decide. Items in memory: no Keychain, no network, no window.
@MainActor
final class AccountScreenTests: XCTestCase {
    private let own = Account(name: "Work", kind: .remote)
    private let local = Account(name: "me@example.com", kind: .local(configDirPath: "/nowhere/.claude"))
    private let codex = Account(name: "codex", kind: .local(configDirPath: "/nowhere/.codex"), provider: .codex)

    private final class Box: @unchecked Sendable { var held: [String: Data] = [:]; var refuses = false }
    private func store(_ box: Box) -> CredentialStore {
        CredentialStore(session: URLSession(configuration: .ephemeral), items: LoginItems(
            read: { if let data = box.held[$0] { return data }; throw CredentialError.notFound },
            write: { if box.refuses { throw CredentialError.badPayload }; box.held[$1] = $0 },
            delete: { box.held[$0] = nil; return true }))
    }
    private func login(_ access: String = "access-1", _ refresh: String? = "refresh-1") -> Data {
        Data(#"{"claudeAiOauth":{"accessToken":"\#(access)"\#(refresh.map { #","refreshToken":"\#($0)""# } ?? "")}}"#.utf8)
    }

    func testRemovingAsksFirst() throws {
        let mine = try XCTUnwrap(AccountsTab.removeQuestion(own))
        XCTAssertEqual(mine.title, "Remove “Work”?")
        XCTAssertEqual(mine.text, "Agents Monitor also deletes the login it keeps for this account. To add it again, you sign in again.")
        XCTAssertTrue(mine.danger)
        for account in [local, codex] {
            let theirs = try XCTUnwrap(AccountsTab.removeQuestion(account))
            XCTAssertEqual(theirs.text, "It leaves the menu bar and the popover. Its sign-in on this Mac stays, so you can add it again.")
            XCTAssertFalse(theirs.danger)
        }
    }

    func testAPastedLoginIsCheckedBeforeItIsSaved() async throws {
        let box = Box()
        let store = store(box)
        box.held[KeychainService.ownedServiceName(accountId: own.id)] = login()
        box.held[try XCTUnwrap(KeychainService.serviceNames(forConfigDir: "/nowhere/.claude").first)] = login("access-c", "refresh-c")
        let accounts = [own, local], folders = ["/nowhere/.claude"]
        func problem(_ data: Data, for id: UUID?) async -> String? {
            await RemoteCredentialsSheet.problem(data, replacing: id, accounts: accounts, folders: folders, store: store)
        }
        let good = await problem(login("access-9", "refresh-9"), for: nil)
        XCTAssertNil(good)
        let again = await problem(login("access-9", "refresh-9"), for: own.id)
        XCTAssertNil(again)
        let same = await problem(login(), for: own.id)
        XCTAssertNil(same, "its own login again changes nothing")
        let twice = await problem(login(), for: nil)
        XCTAssertEqual(twice, "That login is already saved for “Work”.")
        let claudes = await problem(login("access-c", "refresh-c"), for: nil)
        XCTAssertEqual(claudes, "That is the login Claude Code uses in /nowhere/.claude on this Mac. Two programs can't share one login: add that folder instead.")
        let short = await problem(login("access-9", nil), for: own.id)
        XCTAssertEqual(short, "This login can't renew itself. Nothing was saved.")
        let unsigned = Account(name: "Unsigned", kind: .remote)
        let rejected = await RemoteCredentialsSheet.problem(login("access-9", nil), replacing: unsigned.id, accounts: [unsigned],
                                                            folders: [], store: store)
        XCTAssertEqual(rejected, "This login can't renew itself. Nothing was saved.")
        let new = await problem(login("access-9", nil), for: nil)
        XCTAssertNil(new, "as a new account it works until it runs out")
        for junk in [Data("{".utf8), Data("{}".utf8), login("")] {
            let words = await problem(junk, for: nil)
            XCTAssertEqual(words, "That doesn't look like Claude Code credentials JSON (missing claudeAiOauth.accessToken).")
        }
    }

    func testAnOwnLoginThatIsGoneOrLockedOffersSignInAgain() {
        for state in [AccountState.notLoggedIn, .keychainDenied, .needsCredentialsRepaste] {
            XCTAssertTrue(AccountCard.offersSignInAgain(account: own, state: state), "\(state)")
        }
        XCTAssertFalse(AccountCard.offersSignInAgain(account: own, state: .failed("Can't read the saved login")))
        XCTAssertFalse(AccountCard.offersSignInAgain(account: codex, state: .notLoggedIn))
    }

    func testNoFailureMessageHoldsTheSystemsText() {
        let error = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: "The file “/Users/someone/x” couldn’t be opened."])
        for failure in [error as Error, CredentialError.badPayload] {
            XCTAssertEqual(ClaudeSignInFlow.message(failure, expected: nil), "Couldn't save the login in the Keychain. Try again.")
        }
    }

    func testASecretIsSavedOnlyWhenTheUserChangedIt() {
        XCTAssertNil(AlertsTab.changed("", loaded: ""), "it couldn't be read: leaving the page deletes nothing")
        XCTAssertNil(AlertsTab.changed("abc", loaded: "abc"))
        XCTAssertEqual(AlertsTab.changed("abd", loaded: "abc"), "abd")
        XCTAssertEqual(AlertsTab.changed("", loaded: "abc"), "", "cleared by the user")
    }

    func testAnAmountIsANormalNumber() {
        for bad in ["inf", "infinity", "nan", "1e999", "0", "-1", "", "x"] { XCTAssertNil(SpendRuleSheet.amount(bad), bad) }
        XCTAssertEqual(SpendRuleSheet.amount("5,5"), 5.5)
        XCTAssertEqual(SpendRuleSheet.amount(" 20 "), 20)
    }
}
