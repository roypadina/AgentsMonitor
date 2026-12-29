import Foundation
import os

/// Claude Code profile folders on this Mac, and whether Claude Code keeps each one's `/login` fresh.
public enum ClaudeProfiles {
    public enum LoginStatus: Equatable, Sendable {
        case live      // Claude Code keeps this login fresh: read it as a local account
        case stale     // a login exists but its token has run out: Claude Code isn't refreshing it
        case none      // no `/login` here (a setup-token, API-key or never-signed-in profile)
    }

    public struct Profile: Equatable, Sendable, Identifiable {
        public let path: String
        public let email: String?
        public var id: String { path }
        public init(path: String, email: String?) { self.path = path; self.email = email }
    }

    /// `~/.claude` plus every `~/.claude-*` folder Claude Code has used (it holds a `.claude.json`).
    public static func discover(home: String = NSHomeDirectory()) -> [Profile] {
        let fm = FileManager.default
        var paths = ["\(home)/.claude"]
        let names = (try? fm.contentsOfDirectory(atPath: home)) ?? []
        for name in names.sorted() where name.hasPrefix(".claude-") {
            let path = "\(home)/\(name)"
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
               fm.fileExists(atPath: "\(path)/.claude.json") { paths.append(path) }
        }
        return paths.filter { fm.fileExists(atPath: $0) }
            .map { Profile(path: $0, email: KeychainService.claudeEmail(configDir: $0, home: home)) }
    }

    /// BLOCKING (Keychain reads, same silent path a local account's poll uses) — call off-main.
    public static func loginStatus(configDir: String, home: String = NSHomeDirectory(),
                                   read: (String) throws -> Data = KeychainService.readPayload(service:)) -> LoginStatus {
        var payloads: [Data] = []
        var sawDenied = false
        for service in KeychainService.serviceNames(forConfigDir: configDir, home: home) {
            do { payloads.append(try read(service)) }
            catch CredentialError.denied { sawDenied = true }
            catch { continue }
        }
        let status = CredentialStore.loginStatus(payloads: payloads)
        // Can't read it: offer both, like a login we can't vouch for, not "no login here".
        return status == .none && sawDenied ? .stale : status
    }
}

/// Signs a Claude account in for Agents Monitor's own use: runs Claude Code's `claude auth login` in a
/// throwaway config folder (the browser does the sign-in), copies the resulting login into Agents
/// Monitor's own Keychain item, then deletes the throwaway folder and its Keychain item. Agents Monitor
/// is then the only user of that login and refreshes it itself — the setup for profiles that run on a
/// `setup-token` or API key, whose own `/login` nothing keeps fresh.
public final class ClaudeSignIn: @unchecked Sendable {
    public struct Result: Sendable {
        public let payload: Data    // `{"claudeAiOauth": …}` only, ready for `storeRemoteCredentials`
        public let email: String?
    }

    public enum Failure: Error, Equatable {
        case claudeNotFound
        case cancelled
        case timedOut
        case exited(Int32)
        case noLogin              // claude exited without leaving a usable login behind
        case wrongAccount(String) // signed in as someone other than the expected email
        case unknownAccount       // signed in, but the email can't be read to check it
    }

    private static let log = Logger(subsystem: "com.roy.agentsmonitor", category: "sign-in")

    private let claudePath: String
    private let workRoot: URL
    private let home: String
    private let readItem: (String) throws -> Data
    private let deleteItem: (String) -> Bool
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    private var timedOut = false

    /// `readItem` / `deleteItem` are injectable for tests; the defaults are the app's usual silent Keychain path.
    public init(claudePath: String, workRoot: URL, home: String = NSHomeDirectory(),
                readItem: @escaping (String) throws -> Data = KeychainService.readPayload(service:),
                deleteItem: @escaping (String) -> Bool = KeychainService.deleteOwnedPayload(service:)) {
        self.claudePath = claudePath
        self.workRoot = workRoot
        self.home = home
        self.readItem = readItem
        self.deleteItem = deleteItem
    }

    /// The Claude Code CLI: a GUI app has no shell PATH, so check the usual install places first.
    public static func findClaude(home: String = NSHomeDirectory(),
                                  path: String? = ProcessInfo.processInfo.environment["PATH"]) -> String? {
        var candidates = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                          "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        candidates += (path ?? "").split(separator: ":").map { "\($0)/claude" }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public func cancel() {
        let p = lock.withLock { cancelled = true; return process }
        if p?.isRunning == true { p?.terminate() }
    }

    /// Runs the sign-in. `onURL` gets the sign-in page address as soon as claude prints it (for an
    /// "open it again" link). `expectedEmail`, when known, is filled in on the page and checked after.
    public func run(expectedEmail: String?, timeout: TimeInterval = 600,
                    onURL: @escaping @Sendable (URL) -> Void = { _ in }) async throws -> Result {
        sweepLeftovers()
        let dir = workRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        defer { discard(dir) }

        let status = try await runClaude(configDir: dir.path, email: expectedEmail, timeout: timeout, onURL: onURL)
        let (wasCancelled, wasTimedOut) = lock.withLock { (cancelled, timedOut) }
        if wasCancelled { throw Failure.cancelled }
        if wasTimedOut { throw Failure.timedOut }
        guard status == 0 else { throw Failure.exited(status) }

        let service = KeychainService.serviceName(forConfigDir: dir.path, home: home)
        guard let raw = try? readItem(service),
              let payload = Self.loginOnly(raw) else { throw Failure.noLogin }
        let email = KeychainService.claudeEmail(configDir: dir.path, home: home)
        if let expectedEmail, let email, email.caseInsensitiveCompare(expectedEmail) != .orderedSame {
            throw Failure.wrongAccount(email)
        }
        if expectedEmail != nil && email == nil { throw Failure.unknownAccount }
        return Result(payload: payload, email: email)
    }

    private func runClaude(configDir: String, email: String?, timeout: TimeInterval,
                           onURL: @escaping @Sendable (URL) -> Void) async throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: claudePath)
        p.arguments = ["auth", "login", "--claudeai"] + (email.map { ["--email", $0] } ?? [])
        // A clean environment: no inherited token, API key or config dir can steer the login.
        let env = ProcessInfo.processInfo.environment
        // claude's own folder first: an npm install starts with `#!/usr/bin/env node`.
        let path = [(claudePath as NSString).deletingLastPathComponent, "/opt/homebrew/bin", "/usr/local/bin",
                    "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        p.environment = ["HOME": home, "USER": env["USER"] ?? NSUserName(), "LOGNAME": env["LOGNAME"] ?? NSUserName(),
                         "PATH": path, "LANG": "en_US.UTF-8",
                         "TMPDIR": NSTemporaryDirectory(), "CLAUDE_CONFIG_DIR": configDir]
        p.standardInput = Pipe()  // kept open: claude waits at "Paste code here" instead of reading EOF
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        let scan = URLScan(onURL)
        out.fileHandleForReading.readabilityHandler = { scan.feed($0.availableData) }

        return try await withCheckedThrowingContinuation { continuation in
            p.terminationHandler = { proc in
                out.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: proc.terminationStatus)
            }
            let stop = lock.withLock { () -> Bool in
                if !cancelled { process = p }
                return cancelled
            }
            if stop { continuation.resume(throwing: Failure.cancelled); return }
            do { try p.run() } catch {
                p.terminationHandler = nil
                continuation.resume(throwing: Failure.claudeNotFound)
                return
            }
            if lock.withLock({ cancelled }) { p.terminate() }  // `cancel` came before there was a process to stop
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self, weak p] in
                guard let p, p.isRunning else { return }
                Self.log.info("sign-in timed out")
                self?.lock.withLock { self?.timedOut = true }
                p.terminate()
            }
        }
    }

    /// Collects claude's output until the sign-in address shows up, then reports it once.
    private final class URLScan: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = ""
        private var sent = false
        private let onURL: @Sendable (URL) -> Void
        init(_ onURL: @escaping @Sendable (URL) -> Void) { self.onURL = onURL }

        func feed(_ chunk: Data) {
            guard !chunk.isEmpty else { return }
            let url: URL? = lock.withLock {
                guard !sent else { return nil }
                buffer += String(decoding: chunk, as: UTF8.self)
                let found = ClaudeSignIn.signInURL(in: buffer)
                if found != nil { sent = true }
                return found
            }
            if let url { onURL(url) }
        }
    }

    /// The first `https://…/oauth/authorize…` address claude printed.
    static func signInURL(in text: String) -> URL? {
        for word in text.split(whereSeparator: { $0.isWhitespace }) where word.hasPrefix("https://") && word.contains("/oauth/authorize") {
            return URL(string: String(word))
        }
        return nil
    }

    /// Keeps only `claudeAiOauth` (the item may also hold MCP logins) and insists on both tokens.
    static func loginOnly(_ raw: Data) -> Data? {
        guard let root = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let access = oauth["accessToken"] as? String, !access.isEmpty,
              let refresh = oauth["refreshToken"] as? String, !refresh.isEmpty else { return nil }
        return try? JSONSerialization.data(withJSONObject: ["claudeAiOauth": oauth], options: [.sortedKeys])
    }

    private func discard(_ dir: URL) {
        // The folder stays when the item could not be deleted, so a later run's sweep tries the item again.
        guard deleteItem(KeychainService.serviceName(forConfigDir: dir.path, home: home)) else {
            Self.log.error("sign-in item delete failed, kept folder for retry")
            return
        }
        try? FileManager.default.removeItem(at: dir)
    }

    /// A sign-in cut short by a quit or crash, or a Keychain delete that failed, leaves its folder (and maybe a Keychain item) behind. Only folders
    /// older than the longest sign-in go: a newer one belongs to a sign-in still running (another sheet).
    public func sweepLeftovers(now: Date = Date()) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: workRoot.path)) ?? [] where UUID(uuidString: name) != nil {
            let dir = workRoot.appendingPathComponent(name, isDirectory: true)
            let made = (try? fm.attributesOfItem(atPath: dir.path)[.creationDate] as? Date) ?? .distantPast
            if now.timeIntervalSince(made) > Self.leftoverAge { discard(dir) }
        }
    }

    static let leftoverAge: TimeInterval = 20 * 60
}
