// QA harness H-2 (render package copy): the account fixture. Fake data only (`@example.com`).
import Foundation
@testable import AgentsMonitorKit

/// A dictionary behind `readItem` / `deleteItem`. `serveAny` answers every read that has no own entry
/// (the throwaway item's name depends on a folder that is only known during the run).
final class FakeKeychain: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data]
    private let serveAny: Data?
    private var refuse: Bool
    private(set) var reads: [String] = []
    private(set) var deletes: [String] = []

    init(items: [String: Data] = [:], serveAny: Data? = nil, refuseFirstDelete: Bool = false) {
        self.items = items; self.serveAny = serveAny; self.refuse = refuseFirstDelete
    }

    func readItem(_ service: String) throws -> Data {
        try lock.withLock {
            reads.append(service)
            if items[service] == nil, let serveAny { items[service] = serveAny }   // the item now exists, so a refused delete leaves it
            guard let data = items[service] else { throw CredentialError.notFound }
            return data
        }
    }

    @discardableResult
    func deleteItem(_ service: String) -> Bool {
        lock.withLock {
            deletes.append(service)
            if refuse { refuse = false; return false }   // a refused delete: the item stays
            items[service] = nil
            return true
        }
    }

    func has(_ service: String) -> Bool { lock.withLock { items[service] != nil } }
}

/// A `claude` shell script. Records `args`, `env-names` and `config-dir` (the CLAUDE_CONFIG_DIR it saw) in `outDir`.
struct FakeClaude {
    var email: String? = "me@example.com"   // nil: leaves no .claude.json
    var exitCode = 0
    var sleep = 0                           // seconds, before the profile is written
    var addresses = 1                       // 1 or 2 sign-in addresses printed
    var rawJson: String?                    // render copy only: written as .claude.json instead of the email form

    /// Writes the script as `<dir>/claude` (the folder name is what PATH must start with) and returns its path.
    func write(in dir: URL, outDir: URL) throws -> String {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let json = rawJson.map { "printf '\($0)' > \"$CLAUDE_CONFIG_DIR/.claude.json\"" } ?? email.map { #"printf '{"oauthAccount":{"emailAddress":"\#($0)"}}' > "$CLAUDE_CONFIG_DIR/.claude.json""# } ?? ":"
        let second = addresses > 1 ? "sleep 0.3; echo 'https://claude.ai/oauth/authorize?code=true&second=1'" : ":"
        let script = dir.appendingPathComponent("claude")
        try """
        #!/bin/sh
        echo "$@" > "\(outDir.path)/args"
        env | grep -oE '^[A-Za-z_][A-Za-z0-9_]*=' | tr -d '=' | sort | tr '\\n' ' ' > "\(outDir.path)/env-names"
        echo "$CLAUDE_CONFIG_DIR" > "\(outDir.path)/config-dir"
        echo "$PATH" > "\(outDir.path)/path"
        echo 'Opening browser to sign in…'
        echo 'https://claude.ai/oauth/authorize?code=true'
        \(second)
        \(sleep > 0 ? "sleep \(sleep) & wait" : ":")
        \(json)
        exit \(exitCode)
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script.path
    }
}

enum QAPayload {
    /// A Keychain login payload: `claudeAiOauth` (+ optional MCP part). `expiresAt` nil leaves the key out.
    static func login(access: String = "qa-fake-access", refresh: String = "qa-fake-refresh",
                      expiresAt: Double?, mcp: Bool = false) -> Data {
        var oauth: [String: Any] = ["accessToken": access, "refreshToken": refresh]
        if let expiresAt { oauth["expiresAt"] = expiresAt }
        var root: [String: Any] = ["claudeAiOauth": oauth]
        if mcp { root["mcpOAuth"] = ["srv": ["accessToken": "qa-fake-mcp"]] }
        return try! JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    static func mcpOnly() -> Data {
        try! JSONSerialization.data(withJSONObject: ["mcpOAuth": ["srv": ["accessToken": "qa-fake-mcp"]]])
    }
}

/// The field shape: 1 Claude Code login, 6 own logins with plain names and no `loginEmail`, 1 Codex login.
func realShapeAccounts(home: String) -> [Account] {
    var list = [Account(name: "me@example.com", kind: .local(configDirPath: "\(home)/.claude"))]
    for n in 1...6 { list.append(Account(name: "acct#\(n)", kind: .remote)) }
    list.append(Account(name: "codex@example.com", kind: .remote, provider: .codex))
    return list
}

/// Compact text of an account list for evidence files.
func describe(_ accounts: [Account]) -> String {
    accounts.map { a in
        let kind: String
        if case .local(let p) = a.kind { kind = "local(\(p))" } else { kind = "own" }
        return "\(a.id.uuidString.prefix(4)) \(a.name) \(kind) \(a.provider) loginEmail=\(a.loginEmail ?? "nil") placement=\(a.placement) alerts=\(a.desktopAlerts) topic=\(a.ntfyTopicOverride ?? "nil")"
    }.joined(separator: "\n")
}
