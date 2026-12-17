import XCTest
@testable import AgentsMonitorKit

/// A real sign-in with the installed claude CLI and the real Keychain: opens the browser on claude.ai.
/// Off unless `AM_LIVE_SIGNIN=<expected email>` is set. Stores nothing: it checks the copied login has
/// both tokens and that the throwaway folder and its Keychain item are gone. Prints the email only.
final class ClaudeSignInLiveTests: XCTestCase {
    func testLiveSignIn() async throws {
        guard let expected = ProcessInfo.processInfo.environment["AM_LIVE_SIGNIN"], !expected.isEmpty else {
            throw XCTSkip("set AM_LIVE_SIGNIN=<email> to run a real browser sign-in")
        }
        let claude = try XCTUnwrap(ClaudeSignIn.findClaude(), "claude CLI not found")
        // Same kind of place as the app's (no /tmp → /private/tmp ambiguity in the Keychain item's hash).
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches/am-live-signin", isDirectory: true)
        let itemsBefore = Set(KeychainService.discoverClaudeServices())
        let runner = ClaudeSignIn(claudePath: claude, workRoot: root)
        let result = try await runner.run(expectedEmail: expected) { _ in print("LIVE: sign-in page opened") }

        print("LIVE: signed in as \(result.email ?? "unknown")")
        XCTAssertEqual(result.email?.lowercased(), expected.lowercased())
        let root2 = try XCTUnwrap(JSONSerialization.jsonObject(with: result.payload) as? [String: Any])
        let oauth = try XCTUnwrap(root2["claudeAiOauth"] as? [String: Any])
        XCTAssertFalse((oauth["accessToken"] as? String ?? "").isEmpty)
        XCTAssertFalse((oauth["refreshToken"] as? String ?? "").isEmpty)
        print("LIVE: scopes \((oauth["scopes"] as? [String])?.joined(separator: ",") ?? "none")")

        let left = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        XCTAssertEqual(left, [], "throwaway folder left behind")
        XCTAssertEqual(Set(KeychainService.discoverClaudeServices()).subtracting(itemsBefore), [], "throwaway Keychain item left behind")
        try? FileManager.default.removeItem(at: root)
        for name in left {  // never reached when clean; keeps a failed run from leaving a login behind
            KeychainService.deleteOwnedPayload(service: KeychainService.serviceName(forConfigDir: root.appendingPathComponent(name).path))
        }
    }
}
