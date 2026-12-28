import XCTest
@testable import AgentsMonitorKit

final class AccountStatesQATests: QACase {
    /// ST-01: the poll's error ladder, by login kind.
    func test_ST01_expiredLoginStateDependsOnKind() {
        let local = Account(name: "L", kind: .local(configDirPath: "/qa/home/.claude"))
        let own = Account(name: "X", kind: .remote)
        let rows: [(String, Error, AccountState, AccountState)] = [
            ("unauthorized", UsageError.unauthorized, .needsReauth, .needsCredentialsRepaste),
            ("notFound", CredentialError.notFound, .notLoggedIn, .notLoggedIn),
            ("denied", CredentialError.denied, .keychainDenied, .keychainDenied),
            ("refreshFailed(401)", CredentialError.refreshFailed(401), .needsCredentialsRepaste, .needsCredentialsRepaste),
            ("badPayload", CredentialError.badPayload, .failed("Can't read the saved login"), .failed("Can't read the saved login")),
        ]
        var log: [String] = []
        for (label, err, wantL, wantX) in rows {
            let l = AppStore.state(forError: err, account: local), x = AppStore.state(forError: err, account: own)
            log.append("\(label): Claude Code login -> \(l); own login -> \(x)")
            XCTAssertEqual(l, wantL, "\(label) for the Claude Code login")
            XCTAssertEqual(x, wantX, "\(label) for the own login")
        }
        evidence("given-errors.txt", rows.map(\.0).joined(separator: "\n"))
        evidence("then-states.txt", log.joined(separator: "\n"))
    }

    /// ST-08 (F-2 variant guard): a Keychain item with only MCP logins is no Claude Code login; a blanked login still reads as one that ran out.
    func test_ST08_mcpOnlyItemIsNotALogin() {
        let mcp = QAPayload.mcpOnly()
        let live = QAPayload.login(expiresAt: 2_000_000_000_000)
        let blank = QAPayload.login(access: "", refresh: "", expiresAt: 0)
        let got: [(String, Data?)] = [("mcp only", CredentialStore.freshestLogin([mcp])), ("none", CredentialStore.freshestLogin([])),
                                      ("mcp + live", CredentialStore.freshestLogin([mcp, live])), ("blank", CredentialStore.freshestLogin([blank]))]
        evidence("given-input.txt", "payloads: MCP-only item; no item; MCP-only + live login; blanked login (empty tokens, expiresAt 0)")
        evidence("then-picks.txt", got.map { "\($0.0): \($0.1 == nil ? "nothing (notFound)" : "a login")" }.joined(separator: "\n"))
        XCTAssertNil(got[0].1, "an MCP-only item must read as not logged in, not as an unreadable login")
        XCTAssertNil(got[1].1)
        XCTAssertEqual(got[2].1, live)
        XCTAssertEqual(got[3].1, blank, "a blanked login stays a login that ran out (Sign in again link)")
    }

    /// ST-05: a refresh that fails on the server side is not "sign in again".
    func test_ST05_serverSideRefreshFailureDoesNotAskToSignInAgain() {
        let own = Account(name: "X", kind: .remote)
        let codes = [503, 429, 400, 401]
        // The store tells them apart (OwnLoginTests): only 400 and 401 are the server's word on the login.
        let errors: [Error] = [UsageError.http(503), UsageError.rateLimited, CredentialError.refreshFailed(400), CredentialError.refreshFailed(401)]
        let got = errors.map { AppStore.state(forError: $0, account: own) }
        evidence("given-errors.txt", errors.map { "\($0)" }.joined(separator: "\n"))
        evidence("then-states.txt", zip(codes, got).map { "\($0.0): \($0.1)" }.joined(separator: "\n"))
        XCTAssertNotEqual(got[0], .needsCredentialsRepaste, "503")
        XCTAssertNotEqual(got[1], .needsCredentialsRepaste, "429")
        XCTAssertEqual(got[2], .needsCredentialsRepaste, "400")
        XCTAssertEqual(got[3], .needsCredentialsRepaste, "401")
    }
}
