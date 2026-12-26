import Foundation
import os

// Google's plan limits for its Antigravity tools, read by asking Google's own command-line tool: `agy usage --json`,
// documented for scripts since December 2026. The tool uses its own sign-in; this app never sees a Google token, and
// runs no other command of it. The Gemini app's chat limit is a different one that no tool reports.

// MARK: - Running the tool

/// What can go wrong, each with one line on what to do (`message`).
enum GeminiError: Error, Equatable {
    case toolMissing, signedOut, apiKeyLogin, timedOut, unreadable, failed

    var message: String {
        switch self {
        case .toolMissing: return "Not available: install Google's Antigravity tool (brew install --cask antigravity-cli)"
        case .signedOut: return "Not available: sign in with agy login in Terminal"
        case .apiKeyLogin: return "Not available: the tool uses an API key, which has no plan limits. Run agy login in Terminal"
        case .timedOut: return "Not available: Google's tool took too long. It is asked again at the next check"
        case .unreadable: return "Not available: Google's tool sent an answer this version can't read. Check for an update"
        case .failed: return "Not available: Google's tool reported an error. Run agy usage in Terminal to see it"
        }
    }
}

/// Asks the tool at a calm pace and never twice at once.
public actor GeminiUsageClient {
    /// Each run writes a small log in the tool's own folder, so not at every poll.
    static let holdGood: TimeInterval = 10 * 60
    /// A failure is asked again sooner: the user may just have signed in.
    static let holdFailed: TimeInterval = 2 * 60
    static let timeout: TimeInterval = 30
    static let maxOutput = 1_000_000

    private let run: @Sendable () async -> Result<UsageSnapshot, GeminiError>
    private var last: (at: Date, result: Result<UsageSnapshot, GeminiError>)?
    private var running: Task<Result<UsageSnapshot, GeminiError>, Never>?

    public init() { run = { await Self.ask() } }
    init(run: @escaping @Sendable () async -> Result<UsageSnapshot, GeminiError>) { self.run = run }

    /// `fresh` skips the waiting time (the Add sheet's check).
    func usage(fresh: Bool = false, now: Date = Date()) async -> Result<UsageSnapshot, GeminiError> {
        if let running { return await running.value }
        if !fresh, let last {
            let hold = (try? last.result.get()) == nil ? Self.holdFailed : Self.holdGood
            if now.timeIntervalSince(last.at) < hold { return last.result }
        }
        let task = Task { await run() }
        running = task
        let result = await task.value
        running = nil
        last = (Date(), result)
        return result
    }

    /// The tool in its three install places. Never the copy inside Gemini.app, even behind a link: running that one can make
    /// it update itself and break the app's signature.
    static func toolPath(home: String = NSHomeDirectory(), places: [String]? = nil) -> String? {
        (places ?? ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]).first {
            FileManager.default.isExecutableFile(atPath: $0)
                && !URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.contains(".app/")
        }
    }

    static func ask(tool: String? = toolPath(), timeout: TimeInterval = GeminiUsageClient.timeout) async -> Result<UsageSnapshot, GeminiError> {
        guard let tool else { return .failure(.toolMissing) }
        let log = Logger(subsystem: "com.roy.agentsmonitor", category: "gemini")
        // An empty folder of its own: the tool looks at the folder it starts in. Output goes to files there, so a child
        // process that keeps a pipe open can't hold this up.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agentsmonitor-gemini-\(UUID().uuidString)")
        let (outURL, errURL, work) = (dir.appendingPathComponent("out"), dir.appendingPathComponent("err"), dir.appendingPathComponent("work"))
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        guard (try? fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil,
              fm.createFile(atPath: outURL.path, contents: nil), fm.createFile(atPath: errURL.path, contents: nil),
              let out = try? FileHandle(forWritingTo: outURL), let err = try? FileHandle(forWritingTo: errURL) else { return .failure(.failed) }
        defer { try? out.close(); try? err.close() }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["usage", "--json"]  // the only command this app ever gives it
        p.currentDirectoryURL = work
        // No inherited key or setting can steer it, and it must not replace itself while this app asks.
        p.environment = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "LOGNAME": NSUserName(), "PATH": "/usr/bin:/bin",
                         "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8", "AGY_CLI_DISABLE_AUTO_UPDATE": "true"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return .failure(.failed) }

        func size(_ url: URL) -> Int { (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0 }
        let deadline = Date().addingTimeInterval(timeout)
        var stopped: GeminiError?
        while p.isRunning {
            if Date() >= deadline || Task.isCancelled { stopped = .timedOut } else if size(outURL) + size(errURL) > maxOutput { stopped = .unreadable }
            if stopped != nil {
                p.terminate()
                for _ in 0..<10 where p.isRunning { usleep(50_000) }
                if p.isRunning { kill(p.processIdentifier, SIGKILL) }
                break
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if let stopped {
            log.error("usage check stopped: \(String(describing: stopped), privacy: .public)")
            return .failure(stopped)
        }
        let result = read(status: p.terminationReason == .exit ? p.terminationStatus : -1, out: (try? Data(contentsOf: outURL)) ?? Data(), err: (try? Data(contentsOf: errURL)) ?? Data())
        // Only the kind of failure: the tool's own words may hold an account name.
        if case .failure(let error) = result { log.error("usage check: \(String(describing: error), privacy: .public), exit \(p.terminationStatus)") }
        return result
    }

    /// The tool's exit code and words, sorted into an answer or a reason.
    static func read(status: Int32, out: Data, err: Data, now: Date = Date()) -> Result<UsageSnapshot, GeminiError> {
        if status == 2 { return .failure(.apiKeyLogin) }
        guard status == 0 else {
            let words = String(decoding: err.prefix(4000), as: UTF8.self).lowercased()
            let signIn = ["sign in", "authentication required", "not logged in"].contains { words.contains($0) }
            return .failure(signIn ? .signedOut : .failed)
        }
        return (try? UsageSnapshot.decodeGemini(out, fetchedAt: now)).map { .success($0) } ?? .failure(.unreadable)
    }
}

// MARK: - Decoding

public extension UsageSnapshot {
    /// `groups` of `buckets`, each with a window and the share still left. The group named after Gemini gives the main
    /// windows; the others (Claude and GPT models) are limits of their own beside it, as `Week · Claude and GPT`.
    /// Anything not understood becomes a line that says so or is left out, never a number.
    static func decodeGemini(_ data: Data, fetchedAt: Date = Date()) throws -> UsageSnapshot {
        let root = try JSONSerialization.jsonObject(with: data)
        guard let groups = geminiGroups(in: root, depth: 0) else { throw UsageDecodeError.invalidPayload }
        let names = groups.map { ($0["name"] as? String ?? "").trimmingCharacters(in: .whitespaces) }
        let main = names.firstIndex { $0.localizedCaseInsensitiveContains("gemini") }

        var limits: [LimitInfo] = []
        var notes: [String] = []
        var numbers = 0
        for (i, group) in groups.enumerated() {
            let short = names[i].replacingOccurrences(of: #"\s+models?$"#, with: "", options: [.regularExpression, .caseInsensitive])
            let scope = i == main ? nil : short.isEmpty ? "Other models" : short
            for bucket in group["buckets"] as? [[String: Any]] ?? [] where bucket["disabled"] as? Bool != true {
                guard let kind = geminiKind(bucket) else { continue }
                let blank = LimitInfo(kind: scope == nil ? kind : geminiScoped(kind), group: nil, percent: 0, severity: .normal,
                                      resetsAt: nil, modelDisplayName: scope, isActive: true)
                if let left = geminiNumber(bucket["remaining_fraction"] ?? bucket["remainingFraction"]), (0...1).contains(left) {
                    // "100%" means used up, so it is only for nothing left.
                    let percent = left == 0 ? 100 : min(99, Int(((1 - left) * 100).rounded()))
                    let reset = parseDate(bucket["reset_time"] ?? bucket["resetTime"])
                    numbers += 1
                    limits.append(LimitInfo(kind: blank.kind, group: nil, percent: percent, severity: codexSeverity(percent: percent),
                                            resetsAt: reset.flatMap { $0 > fetchedAt ? $0 : nil }, modelDisplayName: scope, isActive: true))
                } else if let amount = geminiAmount(bucket["remaining_amount"] ?? bucket["remainingAmount"]) {
                    numbers += 1
                    notes.append("\(blank.label): \(amount) left. Google sends no percent for it.")
                } else {
                    notes.append("\(blank.label): Google sends no number for it now.")
                }
            }
        }
        guard numbers > 0 else { throw UsageDecodeError.invalidPayload }
        // Two buckets of one window would share a row, a graph line and an alert: the fuller one stands for both.
        var seen = Set<String>()
        let rows = limits.filter { seen.insert($0.id).inserted }.map { first in limits.filter { $0.id == first.id }.max { $0.percent < $1.percent } ?? first }
        var snapshot = UsageSnapshot(limits: rows, spend: nil, fetchedAt: fetchedAt)
        snapshot.notes = notes
        return snapshot
    }

    /// The list wherever the answer keeps it: at the top, inside another object, or as JSON text in a string field.
    private static func geminiGroups(in value: Any, depth: Int) -> [[String: Any]]? {
        guard depth < 6 else { return nil }
        if let dict = value as? [String: Any] {
            if let groups = dict["groups"] as? [[String: Any]], groups.contains(where: { $0["buckets"] is [Any] }) { return groups }
            return dict.sorted { $0.key < $1.key }.lazy.compactMap { geminiGroups(in: $0.value, depth: depth + 1) }.first
        }
        if let list = value as? [Any] { return list.lazy.compactMap { geminiGroups(in: $0, depth: depth + 1) }.first }
        if let text = value as? String, text.contains("\"groups\""), let inner = try? JSONSerialization.jsonObject(with: Data(text.utf8)) {
            return geminiGroups(in: inner, depth: depth + 1)
        }
        return nil
    }

    /// Which window a bucket is, from its window field, then its id and name ("Weekly Limit", "5h", "18000s"). An
    /// unknown window keeps the bucket's own name as its label; nil when it has none.
    private static func geminiKind(_ bucket: [String: Any]) -> String? {
        let texts = [bucket["window"], bucket["id"], bucket["name"]].compactMap { $0 as? String }.filter { !$0.isEmpty }
        for text in texts.map({ $0.lowercased() }) {
            if has(text, #"^\d{3,9}s$"#), let seconds = Double(text.dropLast()) {
                return seconds < 86400 ? "session" : seconds < 14 * 86400 ? "weekly_all" : "monthly"
            }
            if has(text, #"week|\b7[ _-]?d"#) { return "weekly_all" }
            if has(text, #"\b5[ _-]?h|five[ _-]?h|session"#) { return "session" }
            if has(text, #"month|\b30[ _-]?d"#) { return "monthly" }
        }
        return (bucket["name"] as? String ?? texts.first).map { $0.lowercased().replacingOccurrences(of: " ", with: "_") }
    }

    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    private static func geminiScoped(_ kind: String) -> String {
        switch kind {
        case "weekly_all": return "weekly_scoped"
        case "session", "monthly": return kind + "_scoped"
        default: return kind
        }
    }

    /// A JSON number; `true` is not one.
    private static func geminiNumber(_ raw: Any?) -> Double? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    private static func geminiAmount(_ raw: Any?) -> String? {
        if let text = raw as? String { return has(text, #"^\d{1,12}(\.\d{1,4})?$"#) ? text : nil }
        return geminiNumber(raw).flatMap { $0 >= 0 && $0 < 1e12 ? NSNumber(value: $0).stringValue : nil }
    }

    /// For the open card of a Gemini account.
    static let geminiNotes = ["From Google's Antigravity tool, for work in Antigravity. Chats in the Gemini app have their own limit, shown only in that app: Settings › Usage limits."]
}
