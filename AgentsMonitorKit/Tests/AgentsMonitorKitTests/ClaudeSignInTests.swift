import XCTest
@testable import AgentsMonitorKit

final class ClaudeSignInTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("am-signin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    private func login(access: String = "a", refresh: String = "r", expiresAt: Double?) -> Data {
        var oauth: [String: Any] = ["accessToken": access, "refreshToken": refresh]
        if let expiresAt { oauth["expiresAt"] = expiresAt }
        return try! JSONSerialization.data(withJSONObject: ["claudeAiOauth": oauth, "mcpOAuth": ["x": ["accessToken": "m"]]])
    }

    // MARK: login status

    func testLoginStatus() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let mcpOnly = try! JSONSerialization.data(withJSONObject: ["mcpOAuth": ["x": ["accessToken": "m"]]])
        XCTAssertEqual(CredentialStore.loginStatus(payloads: [], now: now), .none)
        XCTAssertEqual(CredentialStore.loginStatus(payloads: [mcpOnly], now: now), .none)
        XCTAssertEqual(CredentialStore.loginStatus(payloads: [login(access: "", refresh: "", expiresAt: 0)], now: now), .none)
        XCTAssertEqual(CredentialStore.loginStatus(payloads: [login(expiresAt: 2_000_000_000)], now: now), .live)  // ms
        XCTAssertEqual(CredentialStore.loginStatus(payloads: [login(expiresAt: 999_000)], now: now), .stale)
        XCTAssertEqual(CredentialStore.loginStatus(payloads: [login(expiresAt: nil)], now: now), .live)
        // The freshest of the two items (hashed + unsuffixed `~/.claude`) decides.
        XCTAssertEqual(CredentialStore.loginStatus(payloads: [login(expiresAt: 999_000), login(expiresAt: 2_000_000)], now: now), .live)
    }

    // MARK: discovery

    func testDiscoverFindsUsedProfilesOnly() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        let work = home.appendingPathComponent(".claude-work")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        try #"{"oauthAccount":{"emailAddress":"me@example.com"}}"#.write(to: work.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: home.appendingPathComponent(".claude-store"), withIntermediateDirectories: true)  // no .claude.json
        try "{}".write(to: home.appendingPathComponent(".claude-notadir"), atomically: true, encoding: .utf8)

        let found = ClaudeProfiles.discover(home: home.path)
        XCTAssertEqual(found.map(\.path), [home.appendingPathComponent(".claude").path, work.path])
        XCTAssertEqual(found.last?.email, "me@example.com")
        XCTAssertNil(found.first?.email)
    }

    func testFindClaudePrefersUserInstall() throws {
        let bin = home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let claude = bin.appendingPathComponent("claude")
        try "#!/bin/sh\n".write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        XCTAssertEqual(ClaudeSignIn.findClaude(home: home.path, path: ""), claude.path)
    }

    // MARK: helpers

    func testSignInURLAndLoginOnly() throws {
        let text = "Opening browser to sign in…\nIf the browser didn't open, visit:\nhttps://claude.ai/oauth/authorize?code=true&login_hint=a%40b.c\nPaste code here if prompted > "
        XCTAssertEqual(ClaudeSignIn.signInURL(in: text)?.host, "claude.ai")
        XCTAssertNil(ClaudeSignIn.signInURL(in: "Opening browser"))

        let kept = try XCTUnwrap(ClaudeSignIn.loginOnly(login(expiresAt: 1)))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: kept) as? [String: Any])
        XCTAssertEqual(Array(root.keys), ["claudeAiOauth"])
        XCTAssertNil(ClaudeSignIn.loginOnly(login(refresh: "", expiresAt: 1)))
    }

    // MARK: the sign-in run, with a fake claude

    /// A fake `claude auth login`: records its args and env, writes the profile email, prints the URL.
    private func fakeClaude(email: String, exit code: Int = 0, sleep: Int = 0) throws -> String {
        let script = home.appendingPathComponent("fake-claude")
        try """
        #!/bin/sh
        echo "$@" > "\(home.path)/args"
        echo "token=${CLAUDE_CODE_OAUTH_TOKEN}key=${ANTHROPIC_API_KEY}" > "\(home.path)/env"
        echo "$CLAUDE_CONFIG_DIR" > "\(home.path)/dir"
        echo 'Opening browser to sign in…'
        echo 'https://claude.ai/oauth/authorize?code=true'
        sleep \(sleep)
        printf '{"oauthAccount":{"emailAddress":"\(email)"}}' > "$CLAUDE_CONFIG_DIR/.claude.json"
        exit \(code)
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script.path
    }

    private final class Calls: @unchecked Sendable {
        var read: [String] = []
        var deleted: [String] = []
        var url: URL?
    }

    private func signIn(_ claude: String, calls: Calls, payload: Data?) -> ClaudeSignIn {
        ClaudeSignIn(claudePath: claude, workRoot: home.appendingPathComponent("sign-in"), home: home.path,
                     readItem: { service in
                         calls.read.append(service)
                         guard let payload else { throw CredentialError.notFound }
                         return payload
                     },
                     deleteItem: { calls.deleted.append($0); return true })
    }

    func testRunCopiesLoginAndCleansUp() async throws {
        let calls = Calls()
        let runner = signIn(try fakeClaude(email: "Me@Example.com"), calls: calls, payload: login(expiresAt: 1))
        let result = try await runner.run(expectedEmail: "me@example.com") { calls.url = $0 }

        XCTAssertEqual(result.email, "Me@Example.com")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: result.payload) as? [String: Any])
        XCTAssertEqual(Array(root.keys), ["claudeAiOauth"])
        XCTAssertEqual(calls.url?.host, "claude.ai")

        let dir = try String(contentsOf: home.appendingPathComponent("dir"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let service = KeychainService.serviceName(forConfigDir: dir, home: home.path)
        XCTAssertEqual(calls.read, [service])
        XCTAssertTrue(calls.deleted.contains(service))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir))
        XCTAssertEqual(try String(contentsOf: home.appendingPathComponent("args"), encoding: .utf8),
                       "auth login --claudeai --email me@example.com\n")
        XCTAssertEqual(try String(contentsOf: home.appendingPathComponent("env"), encoding: .utf8), "token=key=\n")
    }

    func testWrongAccountIsRefusedAndCleanedUp() async throws {
        let calls = Calls()
        let runner = signIn(try fakeClaude(email: "other@example.com"), calls: calls, payload: login(expiresAt: 1))
        do {
            _ = try await runner.run(expectedEmail: "me@example.com")
            XCTFail("expected wrongAccount")
        } catch ClaudeSignIn.Failure.wrongAccount(let got) {
            XCTAssertEqual(got, "other@example.com")
        }
        XCTAssertEqual(calls.deleted.count, 1)
    }

    func testFailedOrEmptyLoginThrows() async throws {
        let calls = Calls()
        do {
            _ = try await signIn(try fakeClaude(email: "a@b.c", exit: 1), calls: calls, payload: nil).run(expectedEmail: nil)
            XCTFail("expected exited")
        } catch ClaudeSignIn.Failure.exited(let code) { XCTAssertEqual(code, 1) }
        do {
            _ = try await signIn(try fakeClaude(email: "a@b.c"), calls: calls, payload: nil).run(expectedEmail: nil)
            XCTFail("expected noLogin")
        } catch ClaudeSignIn.Failure.noLogin {}
    }

    func testCancelStopsTheRunAndSweepsLeftovers() async throws {
        let calls = Calls()
        let leftover = home.appendingPathComponent("sign-in/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-ClaudeSignIn.leftoverAge - 60)], ofItemAtPath: leftover.path)
        let running = home.appendingPathComponent("sign-in/\(UUID().uuidString)")  // another sheet's sign-in
        try FileManager.default.createDirectory(at: running, withIntermediateDirectories: true)
        let runner = signIn(try fakeClaude(email: "a@b.c", sleep: 30), calls: calls, payload: login(expiresAt: 1))
        let task = Task { try await runner.run(expectedEmail: nil) }
        try await Task.sleep(nanoseconds: 500_000_000)
        runner.cancel()
        do { _ = try await task.value; XCTFail("expected cancelled") } catch ClaudeSignIn.Failure.cancelled {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("sign-in").path),
                       [running.lastPathComponent])
    }

    /// Today's saved accounts have no `loginEmail`: they must still decode (a throw drops the whole list).
    func testAccountLoginEmailRoundTrip() throws {
        let old = #"[{"id":"1C5FEF4A-2C34-4C1E-98AC-393CAE9BD057","name":"side","kind":{"remote":{}},"provider":"claude"}]"#
        let decoded = try JSONDecoder().decode([Account].self, from: Data(old.utf8))
        XCTAssertEqual(decoded.first?.kind, .remote)
        XCTAssertNil(decoded.first?.loginEmail)
        var account = try XCTUnwrap(decoded.first)
        account.loginEmail = "me@example.com"
        let again = try JSONDecoder().decode(Account.self, from: JSONEncoder().encode(account))
        XCTAssertEqual(again.loginEmail, "me@example.com")
        XCTAssertEqual(again.id, account.id)
    }

    func testTimeout() async throws {
        let calls = Calls()
        let runner = signIn(try fakeClaude(email: "a@b.c", sleep: 30), calls: calls, payload: login(expiresAt: 1))
        do { _ = try await runner.run(expectedEmail: nil, timeout: 0.5); XCTFail("expected timedOut") }
        catch ClaudeSignIn.Failure.timedOut {}
    }
}
