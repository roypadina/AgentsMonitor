import Foundation

// MARK: - Usage samples

/// One account's numbers at one poll — the raw material of the usage graphs.
public struct UsageSample: Codable, Sendable, Hashable {
    public let t: Double                 // epoch seconds
    public let id: UUID                  // Account.id
    public private(set) var p: [String: Int]          // LimitInfo.label -> percent: "Session", "Week", "Week · Fable"
    public let spend: Int?               // extra usage used so far, minor units
    public private(set) var r: [String: Double]?      // LimitInfo.label -> resets at, epoch seconds (1.7.2+)

    public var date: Date { Date(timeIntervalSince1970: t) }

    /// Keyed by label rather than kind, so a limit the server adds later is recorded and drawn
    /// with no code change.
    public init(account: UUID, snapshot: UsageSnapshot, at date: Date = Date()) {
        t = date.timeIntervalSince1970
        id = account
        p = snapshot.limits.reduce(into: [:]) { $0[$1.label] = $1.percent }
        spend = snapshot.spend.flatMap { $0.enabled ? $0.usedMinor : nil }
        let resets = snapshot.limits.reduce(into: [String: Double]()) { $0[$1.label] = $1.resetsAt?.timeIntervalSince1970 }
        r = resets.isEmpty ? nil : resets
    }

    /// Moves one limit to another label, unless the sample already has that label.
    fileprivate mutating func rename(_ old: String, to new: String) {
        guard p[new] == nil, r?[new] == nil else { return }
        p[new] = p.removeValue(forKey: old)
        let reset = r?.removeValue(forKey: old)
        r?[new] = reset
    }
}

extension UsageSnapshot {
    /// A sample turned back into rows. It keeps percentages and (since 1.7.2) reset times, so
    /// spend is unknown and severity is graded locally, as for Codex.
    init(sample: UsageSample) {
        func kindAndModel(_ label: String) -> (String, String?) {
            switch label {
            case "Session": return ("session", nil)
            case "Week": return ("weekly_all", nil)
            case "Month": return ("monthly", nil)
            case let l where l.hasPrefix("Week · "): return ("weekly_scoped", String(l.dropFirst("Week · ".count)))
            case let l where l.hasPrefix("Session · "): return ("session_scoped", String(l.dropFirst("Session · ".count)))
            case let l where l.hasPrefix("Month · "): return ("monthly_scoped", String(l.dropFirst("Month · ".count)))
            default:
                let parts = label.components(separatedBy: " · ")
                return (parts[0].lowercased().replacingOccurrences(of: " ", with: "_"),
                        parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : nil)
            }
        }
        let order = ["session": 0, "weekly_all": 1, "monthly": 2, "weekly_scoped": 3]
        let limits = sample.p.map { label, percent -> LimitInfo in
            let (kind, model) = kindAndModel(label)
            return LimitInfo(kind: kind, group: nil, percent: percent,
                             severity: UsageSnapshot.codexSeverity(percent: percent),
                             resetsAt: sample.r?[label].map(Date.init(timeIntervalSince1970:)),
                             modelDisplayName: model, isActive: true)
        }.sorted { (order[$0.kind] ?? 4, $0.label) < (order[$1.kind] ?? 4, $1.label) }
        self.init(limits: limits, spend: nil, fetchedAt: sample.date)
    }
}

/// Append-only JSON lines, one `UsageSample` per line:
///
///     ~/Library/Application Support/AgentsMonitor/history.jsonl
///
/// About 150 bytes per account per poll; lines older than `keepDays` are dropped at launch.
public struct UsageHistory: Sendable {
    public static let keepDays = 90
    /// At most one sample per account this often, whatever the poll interval is set to.
    public static let minGap: TimeInterval = 120

    public let url: URL

    public init(url: URL = UsageHistory.defaultURL) {
        self.url = url
    }

    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AgentsMonitor/history.jsonl")
    }

    public func append(_ samples: [UsageSample]) {
        guard !samples.isEmpty else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Self.encodeLines(samples))
    }

    /// Samples at or after `since`, oldest first. Unreadable lines are skipped.
    public func load(since: Date) -> [UsageSample] {
        Self.relabelingOldSessions(jsonLines(UsageSample.self, url: url)).filter { $0.t >= since.timeIntervalSince1970 }
    }

    /// Up to 1.24.1 OpenAI's week or month was saved as "Session". A window seen more than a day before its reset
    /// is not a session. Only what is read changes; the file is not rewritten.
    /// shortcut: a month whose history starts under 14 days before its reset reads as Week until it resets; store the
    /// window length in the sample if that ever matters.
    private static func relabelingOldSessions(_ samples: [UsageSample]) -> [UsageSample] {
        struct Window: Hashable { let id: UUID, reset: Double }
        func window(_ sample: UsageSample) -> (key: Window, left: Double)? {
            sample.r?["Session"].map { (Window(id: sample.id, reset: $0.rounded(.down)), $0 - sample.t) }
        }
        let longest = Dictionary(samples.compactMap(window), uniquingKeysWith: max)
        return samples.map { sample in
            guard let key = window(sample)?.key, let length = longest[key], length > 86400 else { return sample }
            var renamed = sample
            renamed.rename("Session", to: length > 14 * 86400 ? "Month" : "Week")
            return renamed
        }
    }

    /// Rewrites the file without the samples older than `before`; untouched when none are.
    public func prune(before: Date) {
        let all = jsonLines(UsageSample.self, url: url)
        let kept = all.filter { $0.t >= before.timeIntervalSince1970 }
        guard kept.count < all.count else { return }
        try? Self.encodeLines(kept).write(to: url, options: .atomic)
    }

    private static func encodeLines(_ samples: [UsageSample]) -> Data {
        let encoder = JSONEncoder()
        return samples.reduce(into: Data()) { data, sample in
            guard let line = try? encoder.encode(sample) else { return }
            data.append(line)
            data.append(0x0A)
        }
    }
}

func jsonLines<T: Decodable>(_ type: T.Type, url: URL, decoder: JSONDecoder = JSONDecoder()) -> [T] {
    guard let data = try? Data(contentsOf: url) else { return [] }
    return data.split(separator: 0x0A).compactMap { try? decoder.decode(T.self, from: Data($0)) }
}

// MARK: - Burn rate

/// When `limit` hits 100% at the pace of the recent samples — nil when it would not before it
/// resets, is not rising, or there is too little history to tell. Pace is the rise over the last
/// fifth of the window (1h of a session, ~33h of a week), counting only samples since the window
/// last reset, and needs at least a twentieth of the window (15 min / ~8h) of data.
public func projectedFull(_ points: [(date: Date, percent: Int)], limit: LimitInfo, now: Date = Date()) -> Date? {
    guard let resetsAt = limit.resetsAt, limit.windowLength > 0, limit.percent < 100 else { return nil }
    let start = max(resetsAt.addingTimeInterval(-limit.windowLength),
                    now.addingTimeInterval(-limit.windowLength / 5))
    let recent = points.filter { $0.date >= start && $0.date <= now }
    guard let first = recent.first, let last = recent.last else { return nil }
    let span = last.date.timeIntervalSince(first.date)
    guard span >= limit.windowLength / 20, last.percent > first.percent else { return nil }
    let perSecond = Double(last.percent - first.percent) / span
    let full = now.addingTimeInterval(Double(100 - limit.percent) / perSecond)
    return full < resetsAt ? full : nil
}

// MARK: - Extra usage per day / month

/// Extra usage spent per calendar day, oldest first, the last entry today. `UsageSample.spend` is a running
/// "used this month" total, so a day is the rise over the sample before it; a drop means the counter reset,
/// and the new value is that day's spend. The first sample has no baseline, so its own value counts nowhere.
public func extraUsagePerDay(_ samples: [UsageSample], days: Int, now: Date = Date(),
                             calendar: Calendar = .current) -> [Int] {
    let today = calendar.startOfDay(for: now)
    var out = Array(repeating: 0, count: days)
    var last: Int?
    for sample in samples {
        guard let value = sample.spend else { continue }
        defer { last = value }
        guard let previous = last else { continue }
        let back = calendar.dateComponents([.day], from: calendar.startOfDay(for: sample.date), to: today).day ?? days
        if (0..<days).contains(back) { out[days - 1 - back] += value >= previous ? value - previous : value }
    }
    return out
}

/// Extra usage per calendar month, oldest first: the highest running total seen in it (the counter resets
/// monthly). Only months with a sample are listed.
public func extraUsagePerMonth(_ samples: [UsageSample], calendar: Calendar = .current) -> [(month: Date, minor: Int)] {
    var top: [Date: Int] = [:]
    for sample in samples {
        guard let value = sample.spend, let month = calendar.dateInterval(of: .month, for: sample.date)?.start else { continue }
        top[month] = max(top[month] ?? 0, value)
    }
    return top.sorted { $0.key < $1.key }.map { (month: $0.key, minor: $0.value) }
}
