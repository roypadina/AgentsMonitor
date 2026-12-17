import XCTest
@testable import AgentsMonitorKit

final class ProfileFoldersQATests: QACase {
    /// PF-02: a real-size epoch (a value counts as milliseconds only above 1e12).
    func test_PF02_loginStatusReadsNoneLiveOrStaleToTheSecond() {
        let nowSec = 1_800_000_000.0
        let now = Date(timeIntervalSince1970: nowSec)
        func status(_ payloads: [Data]) -> ClaudeProfiles.LoginStatus { CredentialStore.loginStatus(payloads: payloads, now: now) }
        func one(_ expiry: Double) -> ClaudeProfiles.LoginStatus { status([QAPayload.login(expiresAt: expiry)]) }

        let rows: [(String, ClaudeProfiles.LoginStatus, ClaudeProfiles.LoginStatus)] = [
            ("expiry now+1s", one(nowSec + 1), .live), ("expiry == now", one(nowSec), .stale), ("expiry now-1s", one(nowSec - 1), .stale),
            ("expiry now+1s (ms)", one((nowSec + 1) * 1000), .live), ("expiry == now (ms)", one(nowSec * 1000), .stale),
            ("expiry now-1s (ms)", one((nowSec - 1) * 1000), .stale),
            ("[blanked, login now+1h]", status([QAPayload.login(access: "", refresh: "", expiresAt: 0), QAPayload.login(expiresAt: nowSec + 3600)]), .live),
            ("[login now+1h after blanked first, reversed]", status([QAPayload.login(expiresAt: nowSec + 3600), QAPayload.login(access: "", refresh: "", expiresAt: 0)]), .live),
            ("[MCP-only, login expired 1h ago]", status([QAPayload.mcpOnly(), QAPayload.login(expiresAt: nowSec - 3600)]), .stale),
            ("[blanked]", status([QAPayload.login(access: "", refresh: "", expiresAt: 0)]), .none),
            // The limit behind PD-2: a setup-token profile's rewritten item looks like a live login.
            ("setup-token-shaped item, fresh expiry", status([QAPayload.login(access: "qa-fake-setup", refresh: "", expiresAt: (nowSec + 3600) * 1000)]), .live),
        ]
        evidence("given-clock-and-rows.txt", "now=\(Int(nowSec))s\n" + rows.map { "\($0.0) -> expect \($0.2)" }.joined(separator: "\n"))
        evidence("then-statuses.txt", rows.map { "\($0.0) -> \($0.1)" }.joined(separator: "\n"))
        for (label, got, want) in rows { XCTAssertEqual(got, want, label) }
    }
}

extension ProfileFoldersQATests {
    private func mkdir(_ p: String) { try? FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true) }
    private func profile(_ home: String, _ name: String, email: String?) {
        mkdir("\(home)/\(name)")
        if let email { try? #"{"oauthAccount":{"emailAddress":"\#(email)"}}"#.write(toFile: "\(home)/\(name)/.claude.json", atomically: true, encoding: .utf8) }
    }

    /// PF-01: ~/.claude first, then used ~/.claude-* by name, each with its email.
    func test_PF01_listIsDefaultFirstThenUsedFoldersByName() throws {
        let home = sandbox.appendingPathComponent("home").path
        mkdir(home)
        profile(home, ".claude-zeta", email: "z@example.com")   // created first
        profile(home, ".claude-alpha", email: "a@example.com")
        mkdir("\(home)/.claude")                                // no .claude.json inside
        try #"{"oauthAccount":{"emailAddress":"main@example.com"}}"#.write(toFile: "\(home)/.claude.json", atomically: true, encoding: .utf8)
        evidence("given-home-folders.txt", ".claude (email only in <home>/.claude.json)\n.claude-zeta (created first) z@example.com\n.claude-alpha a@example.com")

        let all = ClaudeProfiles.discover(home: home)
        let names = all.map { ($0.path as NSString).lastPathComponent }
        evidence("then-discover.txt", all.map { "\(($0.path as NSString).lastPathComponent) \($0.email ?? "nil")" }.joined(separator: "\n"))
        XCTAssertEqual(names, [".claude", ".claude-alpha", ".claude-zeta"])
        XCTAssertEqual(all.map(\.email), ["main@example.com", "a@example.com", "z@example.com"])

        try FileManager.default.removeItem(atPath: "\(home)/.claude")
        let without = ClaudeProfiles.discover(home: home).map { ($0.path as NSString).lastPathComponent }
        evidence("then-discover-without-default.txt", without.joined(separator: "\n"))
        XCTAssertEqual(without, [".claude-alpha", ".claude-zeta"])
    }

    /// PF-03: a denied read is not "no login".
    func test_PF03_deniedKeychainReadIsNotNoLogin() {
        let home = sandbox.appendingPathComponent("home").path
        let dir = "\(home)/.claude-x"
        var asked: [String] = []
        let denied = ClaudeProfiles.loginStatus(configDir: dir, home: home, read: { asked.append($0); throw CredentialError.denied })
        let missing = ClaudeProfiles.loginStatus(configDir: dir, home: home, read: { _ in throw CredentialError.notFound })
        evidence("given-reader.txt", "reader A throws denied, reader B throws notFound, for items:\n" + asked.joined(separator: "\n"))
        evidence("then-statuses.txt", "denied -> \(denied)\nnotFound -> \(missing)")
        XCTAssertFalse(asked.isEmpty, "HARNESS: the reader was never called")
        XCTAssertNotEqual(denied, .none)
        XCTAssertEqual(missing, .none)
    }

    /// PF-05: a folder with two items reads its status from the readable one; denied only counts when nothing else says.
    func test_PF05_deniedItemNextToReadableOneReadsFromTheReadableOne() {
        let home = sandbox.appendingPathComponent("home").path
        let dir = "\(home)/.claude"
        let services = KeychainService.serviceNames(forConfigDir: dir, home: home)
        let hashed = services[0]
        let nowMs = (Date().timeIntervalSince1970 + 3600) * 1000
        func status(_ other: Data?) -> ClaudeProfiles.LoginStatus {
            ClaudeProfiles.loginStatus(configDir: dir, home: home, read: { service in
                if service == hashed { throw CredentialError.denied }
                guard let other else { throw CredentialError.notFound }
                return other
            })
        }
        let rows: [(String, ClaudeProfiles.LoginStatus, ClaudeProfiles.LoginStatus)] = [
            ("denied + live", status(QAPayload.login(expiresAt: nowMs)), .live),
            ("denied + notFound", status(nil), .stale),
            ("denied + blanked login", status(QAPayload.login(access: "", refresh: "", expiresAt: 0)), .stale),
        ]
        evidence("given-items.txt", "~/.claude: hashed item denied; unsuffixed item: live login | missing | blanked login")
        evidence("then-statuses.txt", rows.map { "\($0.0) -> \($0.1)" }.joined(separator: "\n"))
        XCTAssertEqual(services.count, 2, "HARNESS: ~/.claude has two items")
        for (label, got, want) in rows { XCTAssertEqual(got, want, label) }
    }

    /// PF-04: install places before PATH; only an executable file counts.
    func test_PF04_claudeIsFoundInInstallPlacesBeforePath() throws {
        let fm = FileManager.default
        let home = sandbox.appendingPathComponent("home").path
        let pathDir = sandbox.appendingPathComponent("pathdir").path
        func make(_ p: String, exec: Bool = true) throws {
            try fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fm.createFile(atPath: p, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: exec ? 0o755 : 0o644])
        }
        let system = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"].first { fm.isExecutableFile(atPath: $0) }
        let a = "\(home)/.local/bin/claude", b = "\(home)/.claude/local/claude", c = "\(pathDir)/claude"
        try make(a); try make(b); try make(c)
        var got = [ClaudeSignIn.findClaude(home: home, path: pathDir)]
        try fm.removeItem(atPath: a)
        got.append(ClaudeSignIn.findClaude(home: home, path: pathDir))
        try fm.removeItem(atPath: b)
        got.append(ClaudeSignIn.findClaude(home: home, path: pathDir))
        evidence("given-candidates.txt", "\(a)\n\(b)\n\(c)\nsystem-wide claude on this Mac: \(system ?? "none")")
        evidence("then-found.txt", got.map { $0 ?? "nil" }.joined(separator: "\n"))
        XCTAssertEqual(got[0], a)
        XCTAssertEqual(got[1], b)
        XCTAssertEqual(got[2], system ?? c)

        // A file without the execute bit is skipped.
        let home2 = sandbox.appendingPathComponent("home2").path
        let plain = "\(home2)/.local/bin/claude"
        try make(plain, exec: false)
        let skipped = ClaudeSignIn.findClaude(home: home2, path: pathDir)
        evidence("then-non-executable-skipped.txt", "non-executable \(plain) -> \(skipped ?? "nil")")
        XCTAssertEqual(skipped, system ?? c)
        try fm.removeItem(atPath: c)
        if system == nil {
            let none = ClaudeSignIn.findClaude(home: home2, path: pathDir)
            evidence("then-nothing-found.txt", "\(none ?? "nil")")
            XCTAssertNil(none)
        }
    }
}
