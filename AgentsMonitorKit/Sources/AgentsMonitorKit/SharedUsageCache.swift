import Foundation

/// One usage-endpoint read per Claude account, cached on disk so that polls (and any second
/// process polling the same account) reuse a recent answer. The endpoint rate-limits per account
/// and each extra caller lengthens the 429 window, so there is one file per config dir:
///
///     ~/Library/Caches/<bundle id>/<config-dir-name>.usage.json
///     {"fetched_at": <epoch s>, "body": "<raw 200 response>" | null, "throttled_until": <epoch s>, "owner": "<hash>"}
///
/// A body younger than `minAge` is reused instead of fetched, unless one of its limits has started
/// again since; a 429 parks every reader until `Retry-After` has passed. The directory is created on first write.
enum SharedUsageCache {
    static let minAge: TimeInterval = 180
    static let defaultRetryAfter: TimeInterval = 900
    /// No pause is longer, whatever the server says.
    static let maxRetryAfter: TimeInterval = 86400
    static let lockStale: TimeInterval = 30

    struct Entry: Codable, Equatable {
        var fetched_at: Double?
        var body: String?
        var throttled_until: Double?
        /// Whose answer it is: a short hash, not on files of 1.25.0 and before.
        var owner: String?
    }

    enum Decision: Equatable {
        case use(String)      // cached body is good enough
        case lastKnown        // parked by a 429: the cached body is all there is, however old
        case throttled        // parked by a 429 and nothing cached
        case fetch
    }

    static func directory(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Caches", isDirectory: true)
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.roy.agentsmonitor", isDirectory: true)
    }

    static func file(configDir: String, in dir: URL = directory(), home: String = NSHomeDirectory()) -> URL {
        let folder = URL(fileURLWithPath: configDir).standardizedFileURL
        var name = folder.lastPathComponent
        // Only the folders right in the home folder have names of their own: another one could share its name with one of them.
        if folder.deletingLastPathComponent().path != URL(fileURLWithPath: home).standardizedFileURL.path {
            name += "-" + KeychainService.sha256HexPrefix(folder.path, length: 8)
        }
        return dir.appendingPathComponent("\(name).usage.json")
    }

    static func decide(_ entry: Entry?, now: Date = Date()) -> Decision {
        let t = now.timeIntervalSince1970
        let body = entry?.body
        // Further ahead than any pause: written while the clock was wrong.
        if let until = entry?.throttled_until, t < until, until - t <= maxRetryAfter {
            return body == nil ? .throttled : .lastKnown
        }
        if let body, let fetched = entry?.fetched_at, abs(t - fetched) < minAge, !startedAgain(body, fetched: fetched, now: now) {
            return .use(body)
        }
        return .fetch
    }

    /// A limit's reset time has passed since the body was fetched: its number is the ended window's.
    private static func startedAgain(_ body: String, fetched: Double, now: Date) -> Bool {
        let snapshot = try? UsageSnapshot.decode(Data(body.utf8), fetchedAt: Date(timeIntervalSince1970: fetched))
        return snapshot?.limits.contains { $0.resetsAt.map { $0 <= now } ?? false } ?? false
    }

    /// Who a request is for, as a short hash: the folder's email, else the login itself (unknown is not the same as another unknown one).
    static func owner(email: String?, token: String) -> String {
        KeychainService.sha256HexPrefix(email?.lowercased() ?? "token " + token, length: 16)
    }

    /// What is saved for this owner. Nothing when the folder has another person's login now; a file of an older version names nobody and counts.
    static func read(_ url: URL, owner: String?) -> Entry? {
        read(url).flatMap { $0.owner == nil || $0.owner == owner ? $0 : nil }
    }

    static func read(_ url: URL) -> Entry? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }

    static func write(_ entry: Entry, to url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entry) else { return }
        let tmp = url.appendingPathExtension("\(ProcessInfo.processInfo.processIdentifier)")
        guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        if rename(tmp.path, url.path) != 0 { try? fm.removeItem(at: tmp) }   // atomic for readers
    }

    /// `mkdir` as a cross-process lock. A lock older than
    /// `lockStale` belongs to a reader that died mid-request and is broken.
    static func tryLock(_ url: URL, now: Date = Date()) -> Bool {
        let lock = lockURL(url)
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? fm.createDirectory(at: lock, withIntermediateDirectories: false)) != nil { return true }
        if let made = (try? fm.attributesOfItem(atPath: lock.path))?[.modificationDate] as? Date,
           abs(now.timeIntervalSince(made)) > lockStale {
            try? fm.removeItem(at: lock)
            return (try? fm.createDirectory(at: lock, withIntermediateDirectories: false)) != nil
        }
        return false
    }

    static func unlock(_ url: URL) {
        try? FileManager.default.removeItem(at: lockURL(url))
    }

    private static func lockURL(_ url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("lock")
    }
}
