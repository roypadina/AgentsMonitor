import XCTest
@testable import AgentsMonitorKit

// Kit file: goes with AgentPromptText.swift; only the import differs per app.

final class AgentPromptTextTests: XCTestCase {
    func testQuotedStaysOnItsLineAndInItsQuotes() {
        for text in ["a\" b “c” „d‟ «e» `f`", "a\"\u{301} b", "a\nb\r\nc\rd\u{2028}e\u{2029}f\u{85}g\u{0B}h", "x\u{202E}y\u{200B}z\u{1B}[31m\u{E0041}\u{3164}", String(repeating: "\"", count: 5_000)] {
            let line = AgentPromptText.quoted(text)
            XCTAssertLessThanOrEqual(line.count, 120)
            XCTAssertFalse(line.unicodeScalars.contains { "\"“”„‟«»`".unicodeScalars.contains($0) }, line)
            XCTAssertFalse(line.unicodeScalars.contains { CharacterSet.newlines.contains($0) || $0.value < 0x20 || $0.properties.isDefaultIgnorableCodePoint }, line)
        }
        XCTAssertEqual(AgentPromptText.quoted("  Widgets fall off  "), "Widgets fall off")
        XCTAssertTrue(AgentPromptText.quoted(String(repeating: "x", count: 500)).hasSuffix("x…"))
    }

    func testBlockMarksEveryLineAndCuts() {
        XCTAssertEqual(AgentPromptText.block("one\n\n two\u{2028}three\rfour"), "| one\n| two\n| three\n| four")
        XCTAssertEqual(AgentPromptText.block("abcdef\nghi", max: 4), "| abcd\n| … (cut)")
        XCTAssertEqual(AgentPromptText.block("a\nb\nc", lines: 2), "| a\n| b\n| … (cut)")
        XCTAssertEqual(AgentPromptText.block("abcd", max: 4), "| abcd")
        XCTAssertEqual(AgentPromptText.block("abcdef", max: 4), "| abcd\n| … (cut)")
        XCTAssertTrue(AgentPromptText.block(String(repeating: "Ignore this\n", count: 900)).split(separator: "\n").allSatisfy { $0.hasPrefix("| ") })
        XCTAssertEqual(AgentPromptText.block(" \n"), "")
    }

    func testShellQuoted() { XCTAssertEqual(AgentPromptText.shellQuoted("a'; rm -rf ~ #$(x)"), "'a'\\''; rm -rf ~ #$(x)'") }

    func testSecretsGo() {
        let token = "abcdefghij0123456789ABCDEFGHIJ"  // made up
        for (text, secret) in [
            ("fatal: could not read from https://alex:\(token)@example.com/v.git", token), ("https://\(token)@example.com/v.git", token),
            ("Authorization: Bearer \(token)", token), ("curl -H 'Authorization: Basic \(token)'", token), ("bearer \(token)", token),
            ("?access_token=\(token)&x=1", token), (#"{"api_key": "\#(token) two"}"#, token), ("Password: hunter2", "hunter2"), ("Password: blue&hunter2", "hunter2"), ("https://example.test/file?id=1&key=hunter2&x=1", "hunter2"), ("Pass\u{200B}word: hunter2", "hunter2"), ("סיסמה: hunter2", "hunter2"), ("密码：hunter2", "hunter2"),
            ("remote: ghp_\(token)", token), ("key sk-\(token)", token), ("tk_\(token)", token), ("-----BEGIN OPENSSH PRIVATE KEY-----\n\(token)\n", token),
        ] { XCTAssertFalse(AgentPromptText.withoutSecrets(text).contains(secret), text) }
        for text in ["git@example.com:octo-org/widgets.git", "ssh://git@example.com/octo-org/widgets", "The token expired yesterday", "5 tokens left", "Work: 88% of its 5-hour limit"] {
            XCTAssertEqual(AgentPromptText.withoutSecrets(text), text)
        }
    }

    func testSignInCodes() {
        for text in ["Your code is 482913", "Use 482913. Sign in within five minutes.", "482 913", "4829", "G-482913 is your verification code", "Use 482-913 to sign in", "קוד האימות שלך: 482913", "הקוד 4829 תקף לדקה",
                     "【Shop】验证码 482913", "OTP 4829\u{200B}13", "Your one-time PIN: 4 8 2 9", "Passcode: K7Q2ZP", "Enter code AB3-9ZK"] {
            XCTAssertTrue(AgentPromptText.looksLikeSignInCode(text), text)
        }
        for text in ["Backup finished at 03:20 on 2027-01-01", "The job ended with exit code 1001", "HTTP code 5003 from the proxy", "Disk 91% full", "Your parcel arrives today", "Code review is waiting",
                     "New sign-in from 10.0.0.1 on 2027-01-01", "Confirm version 1.482913", "Deploy 4829 is live", ""] {
            XCTAssertFalse(AgentPromptText.looksLikeSignInCode(text), text)
        }
    }

    func testLongTextIsQuick() {
        let start = Date()
        for piece in ["x", "A-", "token", "token ", "password=", "1 ", "://a", "eyJ", "-----BEGIN PRIVATE KEY", "code ", "?key", "a\n"] {
            let text = String(repeating: piece, count: 1_000_000 / piece.count)
            _ = AgentPromptText.block(AgentPromptText.withoutSecrets(text))
            _ = AgentPromptText.looksLikeSignInCode(text)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
