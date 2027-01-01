import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct NoticeStep: Codable, Sendable, Equatable {
    public struct What: RawRepresentable, Codable, Sendable, Hashable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let shown = Self(rawValue: "shown")
        public static let joined = Self(rawValue: "joined")
        public static let shownAgain = Self(rawValue: "shownAgain")
        public static let notShown = Self(rawValue: "notShown")
        public static let snoozed = Self(rawValue: "snoozed")
        public static let acted = Self(rawValue: "acted")
        public static let dismissed = Self(rawValue: "dismissed")
        public static let closed = Self(rawValue: "closed")
        public static let timedOut = Self(rawValue: "timedOut")
        public static let replaced = Self(rawValue: "replaced")
        public static let resolved = Self(rawValue: "resolved")
        public static let runStarted = Self(rawValue: "runStarted")
        public static let runFailed = Self(rawValue: "runFailed")
        public static let agentMark = Self(rawValue: "agentMark")
        public static let phoneSent = Self(rawValue: "phoneSent")
        public static let phoneFailed = Self(rawValue: "phoneFailed")
        public static let phoneAnswered = Self(rawValue: "phoneAnswered")
        public static let interrupted = Self(rawValue: "interrupted")

        fileprivate var setsOrder: Bool { self == .shown || self == .shownAgain || self == .notShown }
        fileprivate var affectsOutcome: Bool {
            self != .phoneSent && self != .phoneFailed && self != .joined && self != .interrupted
        }
        fileprivate var handled: Bool {
            switch self {
            case .acted, .dismissed, .closed, .runStarted, .agentMark, .phoneAnswered, .resolved: true
            default: false
            }
        }
    }

    public struct Who: RawRepresentable, Codable, Sendable, Hashable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let you = Self(rawValue: "you")
        public static let app = Self(rawValue: "app")
        public static let rule = Self(rawValue: "rule")
        public static let agent = Self(rawValue: "agent")
        public static let phone = Self(rawValue: "phone")
        public static let elsewhere = Self(rawValue: "elsewhere")
    }

    public var at: Date
    public var what: What
    public var who: Who
    public var code: String?
    public var name: String? { didSet { name = noticePrefix(name, 80) } }
    public var until: Date?
    private var extra: [String: NoticeJSON] = [:]

    public init(at: Date = Date(), what: What, who: Who, code: String? = nil, name: String? = nil, until: Date? = nil) {
        self.at = at
        self.what = what
        self.who = who
        self.code = code
        self.name = noticePrefix(name, 80)
        self.until = until
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: NoticeKey.self)
        self.init(at: try values.decode(Date.self, forKey: "at"),
                  what: try values.decode(What.self, forKey: "what"),
                  who: try values.decode(Who.self, forKey: "who"),
                  code: try values.decodeIfPresent(String.self, forKey: "code"),
                  name: try values.decodeIfPresent(String.self, forKey: "name"),
                  until: try values.decodeIfPresent(Date.self, forKey: "until"))
        extra = try values.extras(except: ["at", "what", "who", "code", "name", "until"])
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: NoticeKey.self)
        try values.encodeExtras(extra)
        try values.encode(at, forKey: "at")
        try values.encode(what, forKey: "what")
        try values.encode(who, forKey: "who")
        try values.encodeIfPresent(code, forKey: "code")
        try values.encodeIfPresent(name, forKey: "name")
        try values.encodeIfPresent(until, forKey: "until")
    }
}

public struct NoticeEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var kind: String
    public var title: String { didSet { title = String(title.prefix(200)) } }
    public var place: String { didSet { place = String(place.prefix(200)) } }
    public var text: String?
    public var refs: [String: String]
    public var steps: [NoticeStep]
    private var extra: [String: NoticeJSON] = [:]

    public init(id: UUID = UUID(), kind: String, title: String, place: String = "", text: String? = nil,
                refs: [String: String] = [:], steps: [NoticeStep] = []) {
        self.id = id
        self.kind = kind
        self.title = String(title.prefix(200))
        self.place = String(place.prefix(200))
        self.text = text
        self.refs = refs
        self.steps = steps
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: NoticeKey.self)
        self.init(id: try values.decode(UUID.self, forKey: "id"),
                  kind: try values.decode(String.self, forKey: "kind"),
                  title: try values.decode(String.self, forKey: "title"),
                  place: try values.decode(String.self, forKey: "place"),
                  text: try values.decodeIfPresent(String.self, forKey: "text"),
                  refs: try values.decode([String: String].self, forKey: "refs"),
                  steps: try values.decode([NoticeStep].self, forKey: "steps"))
        extra = try values.extras(except: ["id", "kind", "title", "place", "text", "refs", "steps"])
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: NoticeKey.self)
        try values.encodeExtras(extra)
        try values.encode(id, forKey: "id")
        try values.encode(kind, forKey: "kind")
        try values.encode(title, forKey: "title")
        try values.encode(place, forKey: "place")
        try values.encodeIfPresent(text, forKey: "text")
        try values.encode(refs, forKey: "refs")
        try values.encode(steps, forKey: "steps")
    }

    /// The last time the notification was shown or held back.
    public var lastShown: Date? { steps.last(where: { $0.what.setsOrder })?.at }

    fileprivate var orderDate: Date { lastShown ?? steps.first?.at ?? .distantPast }

    public var outcomeStep: NoticeStep? {
        var relevant = steps.reversed().lazy.filter { $0.what.affectsOutcome }.makeIterator()
        guard let last = relevant.next() else { return nil }
        // The app that would have brought it back was closed: "Back at …" is not true any more.
        if last.what == .snoozed, let end = steps.last, end.what == .interrupted, end.code == "quit" { return end }
        if last.what == .shown, let previous = relevant.next(), previous.what == .runFailed {
            return previous
        }
        return last
    }

    public func outcome(showing: Bool) -> NoticeOutcome {
        guard let step = outcomeStep else { return .quiet }
        switch step.what {
        case .shown, .shownAgain: return showing ? .showing : .quiet
        case .snoozed: return step.until.map(NoticeOutcome.snoozed) ?? .quiet
        case .timedOut,
             .notShown where step.code == "paused":
            return steps.contains(where: { $0.what.handled }) ? .quiet : .missed
        case .runFailed: return .failed
        case .acted, .runStarted, .agentMark, .phoneAnswered, .resolved: return .handled
        default: return .quiet
        }
    }

    public func spokenSummary(showing: Bool, words: ((NoticeStep) -> String?)? = nil) -> String {
        [title, place, NoticeWords.pill(outcome(showing: showing), step: outcomeStep, words: words)]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

public enum NoticeOutcome: Sendable, Equatable {
    case showing, snoozed(Date), missed, failed, handled, quiet
}

public enum NoticeWords {
    public static func sentence(_ step: NoticeStep, words: ((NoticeStep) -> String?)? = nil,
                                locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        if let supplied = words?(step) { return supplied }
        let name = step.name.map { "“\($0)”" }
        let you = step.who == .you
        switch step.what {
        case .shown: return "Shown"
        case .shownAgain: return "Shown again"
        case .joined: return "More news joined it"
        case .notShown:
            switch step.code {
            case "paused": return "Not shown: alerts were paused"
            case "muted": return "Not shown: muted"
            case "off": return "Not shown: alerts were off"
            case "expired": return "Not shown: expired"
            case "snoozed": return "Not shown: snoozed"
            default: return "Not shown"
            }
        case .snoozed:
            let lead = you ? "You snoozed it" : "Snoozed"
            guard let until = step.until else { return lead }
            let seconds = until.timeIntervalSince(step.at)
            if seconds > 0, seconds < 86_400, seconds.truncatingRemainder(dividingBy: 60) == 0, let minutes = Int(exactly: seconds / 60) {
                let hours = minutes / 60
                if minutes.isMultiple(of: 60) { return "\(lead) for \(hours) \(hours == 1 ? "hour" : "hours")" }
                return "\(lead) for \(minutes) \(minutes == 1 ? "minute" : "minutes")"
            }
            return "\(lead) until \(dayAndTime(until, from: step.at, locale: locale, timeZone: timeZone))"
        case .acted:
            switch step.code {
            case "opened": return you ? "You opened it" : "Opened"
            case "done": return you ? "You marked it done" : "Marked done"
            case "copied": return you ? "You copied it" : "Copied"
            case "reopened": return you ? "You reopened it" : "Reopened"
            case "undone": return you ? "You undid it" : "Undone"
            default: return you ? "You acted on it" : "Action taken"
            }
        case .dismissed: return you ? "You dismissed it" : "Dismissed"
        case .closed: return you ? "You closed it" : "Closed by itself"
        case .timedOut: return "Closed by itself"
        case .replaced:
            switch step.code {
            case "newer": return "Replaced by newer news"
            case "nextTime": return "Replaced by the next alert"
            default: return "Replaced"
            }
        case .resolved:
            switch step.code {
            case "elsewhere": return "Resolved elsewhere"
            case "merged": return "Merged"
            case "rescheduled": return "Rescheduled"
            default: return "Resolved"
            }
        case .runStarted:
            switch step.code {
            case "resume":
                if step.who == .rule { return "Your rule resumed the session" + (name.map { " \($0)" } ?? "") }
                if you { return "You resumed the session" + (name.map { " \($0)" } ?? "") }
                return name.map { "Resumed the session \($0)" } ?? "Resume was started"
            case "new":
                if step.who == .rule { return "Your rule started a session" + (name.map { " \($0)" } ?? "") }
                if you { return "You started a session" + (name.map { " \($0)" } ?? "") }
                return name.map { "Started the session \($0)" } ?? "Session was started"
            case "command":
                if step.who == .rule { return "Your rule started the command" + (name.map { " \($0)" } ?? "") }
                if you { return "You started the command" + (name.map { " \($0)" } ?? "") }
                return name.map { "Started the command \($0)" } ?? "Command was started"
            default: return "Run started"
            }
        case .runFailed:
            switch step.code {
            case "folder": return "The folder could not be found"
            case "session": return "Session did not start"
            case "launcher": return "The launcher could not start"
            case "exit": return "The command ended with an error"
            default: return "Run failed"
            }
        case .agentMark:
            let agent = step.name ?? "An agent"
            switch step.code {
            case "seen": return "\(agent) marked it seen"
            case "done": return "\(agent) marked it done"
            default: return "\(agent) updated it"
            }
        case .phoneSent: return "Sent to your phone"
        case .phoneFailed: return "Could not send to your phone"
        case .phoneAnswered: return "Answered on your phone"
        case .interrupted:
            switch step.code {
            case "quit": return "Interrupted: the app was closed"
            case "refused": return "Your click did nothing: it had changed"
            default: return "Interrupted"
            }
        default: return "Notification updated"
        }
    }

    public static func pill(_ outcome: NoticeOutcome, step: NoticeStep?,
                            words: ((NoticeStep) -> String?)? = nil,
                            locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        switch outcome {
        case .showing: return "Showing"
        case .snoozed(let until):
            let when = dayAndTime(until, from: step?.at ?? until, locale: locale, timeZone: timeZone)
            return when == time(until, locale: locale, timeZone: timeZone) ? "Back at \(when)" : "Back \(when)"
        case .missed:
            let reason = step.flatMap { words?($0) } ?? (step?.what == .notShown ? "alerts were paused" : "closed by itself")
            return "Missed: \(reason)"
        case .handled, .failed, .quiet:
            return step.map { sentence($0, words: words, locale: locale, timeZone: timeZone) } ?? "Recorded"
        }
    }

    /// By most of the letters, not the first one: a Hebrew message often starts with a Latin name ("HOT: החשבונית…").
    public static func isRightToLeft(_ text: String) -> Bool {
        var balance = 0, first = 0   // one step right or left for each letter
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            let right = (0x0590...0x08FF).contains(scalar.value) || (0xFB1D...0xFDFF).contains(scalar.value) || (0xFE70...0xFEFF).contains(scalar.value)
            balance += right ? 1 : -1
            if first == 0 { first = balance }
        }
        return balance == 0 ? first > 0 : balance > 0
    }

    public static func time(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute().locale(locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// The time alone on the same day, "Sat 09:00" within a week, "Sat 16 Jan 09:00" later.
    static func dayAndTime(_ date: Date, from start: Date, locale: Locale, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let clock = time(date, locale: locale, timeZone: timeZone)
        guard !calendar.isDate(date, inSameDayAs: start) else { return clock }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).locale(locale)
        if abs(date.timeIntervalSince(start)) >= 6 * 86_400 { style = style.month(.abbreviated).day() }
        style.timeZone = timeZone
        return "\(date.formatted(style)) \(clock)"
    }
}

private func noticePrefix(_ string: String?, _ limit: Int) -> String? {
    string.map { String($0.prefix(limit)) }
}

// Keep added fields when an older app rewrites a newer app's version 1 entries.
private struct NoticeKey: CodingKey, ExpressibleByStringLiteral {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
    init(stringLiteral value: String) { self.init(stringValue: value) }
}

private enum NoticeJSON: Codable, Sendable, Equatable {
    case null, bool(Bool), number(Decimal), string(String), array([Self]), object([String: Self])

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let flag = try? value.decode(Bool.self) { self = .bool(flag) }
        else if let number = try? value.decode(Decimal.self) { self = .number(number) }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if let array = try? value.decode([Self].self) { self = .array(array) }
        else { self = .object(try value.decode([String: Self].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .bool(let flag): try value.encode(flag)
        case .number(let number): try value.encode(number)
        case .string(let string): try value.encode(string)
        case .array(let array): try value.encode(array)
        case .object(let object): try value.encode(object)
        }
    }
}

private extension KeyedDecodingContainer where Key == NoticeKey {
    func extras(except known: Set<String>) throws -> [String: NoticeJSON] {
        var fields: [String: NoticeJSON] = [:]
        for key in allKeys where !known.contains(key.stringValue) {
            fields[key.stringValue] = try decode(NoticeJSON.self, forKey: key)
        }
        return fields
    }
}

private extension KeyedEncodingContainer where Key == NoticeKey {
    mutating func encodeExtras(_ fields: [String: NoticeJSON]) throws {
        for (key, value) in fields { try encode(value, forKey: NoticeKey(stringValue: key)) }
    }
}

public final class NoticeHistory: @unchecked Sendable {
    public struct Loaded: Sendable, Equatable {
        public let entries: [NoticeEntry]
        public let limited: Bool
        public let problem: String?

        public init(entries: [NoticeEntry] = [], limited: Bool = false, problem: String? = nil) {
            self.entries = entries
            self.limited = limited
            self.problem = problem
        }
    }

    private enum Problem: LocalizedError {
        case newer, read, write

        var errorDescription: String? {
            switch self {
            case .newer: "This history was written by a newer version of the app."
            case .read: "The notification history could not be read."
            case .write: "The notification history could not be saved."
            }
        }
    }

    private struct Stamp: Equatable {
        let size: off_t
        let inode: ino_t
        let device: dev_t
        let seconds: Int
        let nanoseconds: Int

        var modified: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanoseconds) / 1_000_000_000) }
    }

    private struct Record: Codable {
        var entry: NoticeEntry?
        var id: UUID?
        var step: NoticeStep?
    }

    private static let maximumEntries = 50_000
    private static let maximumSteps = 50

    private let url: URL?
    private let queue = DispatchQueue(label: "NoticeHistory", qos: .utility)
    private let observerLock = NSLock()
    private var observer: (@Sendable () -> Void)?
    private var viewedStamp: Stamp?

    // Only the utility queue uses the index, and disk operations take the process lock too.
    private var entries: [UUID: NoticeEntry] = [:]
    private var indexedStamp: Stamp?
    private var indexed = false
    private var headerNeedsNewline = false
    private var needsCompaction = false
    private var header: [String: NoticeJSON] = [:]
    private var limited = false
    private var impatientUntil = DispatchTime(uptimeNanoseconds: 0)

    private let clock = ISO8601DateFormatter()
    private let legacyClock = ISO8601DateFormatter()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(url: URL?) {
        self.url = url
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        clock.timeZone = TimeZone(secondsFromGMT: 0)
        legacyClock.formatOptions = [.withInternetDateTime]
        legacyClock.timeZone = TimeZone(secondsFromGMT: 0)
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { [weak self] date, encoder in
            guard let self, date.timeIntervalSince1970.isFinite else { throw Problem.write }
            var value = encoder.singleValueContainer()
            try value.encode(self.clock.string(from: date))
        }
        decoder.dateDecodingStrategy = .custom { [weak self] decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            guard let self, let date = Self.date(value) ?? self.clock.date(from: value) ?? self.legacyClock.date(from: value) else {
                throw Problem.read
            }
            return date
        }
    }

    public var onChange: (@Sendable () -> Void)? {
        get { observerLock.withLock { observer } }
        set { observerLock.withLock { observer = newValue } }
    }

    public func changedOnDisk() -> Bool {
        guard let url else { return false }
        let lastSeen = observerLock.withLock { viewedStamp }
        do { return try Self.stamp(url) != lastSeen }
        catch { return true }
    }

    public func present(_ entry: NoticeEntry, code: String? = nil, who: NoticeStep.Who = .app, at: Date = Date()) {
        queue.async { self.recordPresent(entry, code: code, who: who, at: at) }
    }

    public func presentNow(_ entry: NoticeEntry, code: String? = nil, who: NoticeStep.Who = .app, at: Date = Date()) {
        queue.sync { recordPresent(entry, code: code, who: who, at: at) }
    }

    public func begin(_ entry: NoticeEntry) {
        queue.async { self.recordBegin(entry) }
    }

    public func beginNow(_ entry: NoticeEntry) {
        queue.sync { recordBegin(entry) }
    }

    public func step(_ id: UUID, _ step: NoticeStep) {
        queue.async { self.recordStep(id, step) }
    }

    public func stepNow(_ id: UUID, _ step: NoticeStep) {
        queue.sync { recordStep(id, step) }
    }

    public func load(_ completion: @escaping @Sendable (Loaded) -> Void) {
        queue.async {
            let loaded = self.read()
            DispatchQueue.global(qos: .utility).async { completion(loaded) }
        }
    }

    public func loadNow() -> Loaded { queue.sync { read() } }

    public func clear() throws {
        try queue.sync {
            try locked {
                try refreshIndex()
                if let brokenURL { try Self.unlinkIfPresent(brokenURL) }
                try replace(with: [:], limited: false)
            }
            didWrite()
        }
    }

    @discardableResult
    public func remove(where predicate: (NoticeEntry) -> Bool) throws -> [NoticeEntry] {
        try queue.sync {
            let removed = try locked {
                try refreshIndex()
                return try removeMatching(predicate)
            }
            if !removed.isEmpty { didWrite() }
            return removed
        }
    }

    public func restore(_ restored: [NoticeEntry]) throws {
        guard !restored.isEmpty else { return }
        try queue.sync {
            try locked {
                try refreshIndex()
                var updated = entries
                // A notification with this id might have started again since the delete.
                for entry in restored where updated[entry.id] == nil {
                    updated[entry.id] = Self.compacted(entry)
                }
                try replace(with: updated, limited: limited)
            }
            didWrite()
        }
    }

    @discardableResult
    public func trim(days: Int, now: Date = Date()) throws -> Int {
        try queue.sync {
            let removed = try locked {
                try refreshIndex()
                let cutoff = Self.cutoff(days: days, now: now)
                if let brokenURL, let stamp = try Self.stamp(brokenURL), stamp.modified < cutoff {
                    try Self.unlinkIfPresent(brokenURL)
                }
                return try removeMatching { ($0.steps.last?.at ?? $0.orderDate) < cutoff }.count
            }
            if removed > 0 { didWrite() }
            return removed
        }
    }

    /// nil: the file could not be read, so nobody knows what a shorter time would delete.
    public func count(olderThanDays days: Int, now: Date = Date()) -> Int? {
        let cutoff = Self.cutoff(days: days, now: now)
        // Not `loadNow`: an open page would take a change it has not shown yet for one it has.
        return queue.sync {
            try? locked {
                try refreshIndex()
                return entries.values.lazy.filter { ($0.steps.last?.at ?? $0.orderDate) < cutoff }.count
            }
        }
    }

    public func interruptOpen(where predicate: @escaping @Sendable (NoticeEntry) -> Bool, now: Date = Date()) {
        queue.async {
            self.recording {
                let additions = self.entries.values.filter { entry in
                    guard let last = entry.steps.last(where: { $0.what.affectsOutcome }),
                          last.what == .shown || last.what == .shownAgain || last.what == .snoozed,
                          entry.steps.last?.what != .interrupted else { return false }
                    return predicate(entry)
                }
                guard !additions.isEmpty else { return false }
                let step = NoticeStep(at: now, what: .interrupted, who: .app, code: "quit")
                let records = additions.map { Record(id: $0.id, step: step) }
                if additions.contains(where: { $0.steps.count >= Self.maximumSteps }) {
                    var updated = self.entries
                    for var entry in additions {
                        entry.steps.append(step)
                        updated[entry.id] = Self.compacted(entry)
                    }
                    try self.replace(with: updated, limited: self.limited)
                } else {
                    try self.append(records)
                    for entry in additions { self.entries[entry.id]?.steps.append(step) }
                }
                return true
            }
        }
    }

    public func flush() { queue.sync {} }

    /// Two FNV-1a 64-bit hashes of a prefix byte (0 and 1 respectively) followed by the
    /// exact UTF-8 bytes. Use offset 14695981039346656037, prime 1099511628211, and
    /// unsigned wrapping multiplication. Concatenate in big-endian order, then set
    /// the version nibble of byte 6 to 8 and the high two bits of byte 8 to binary 10.
    public static func id(from string: String) -> UUID {
        func hash(_ prefix: UInt8) -> UInt64 {
            let prime: UInt64 = 1_099_511_628_211
            let offset: UInt64 = 14_695_981_039_346_656_037
            return string.utf8.reduce((offset ^ UInt64(prefix)) &* prime) { ($0 ^ UInt64($1)) &* prime }
        }
        let first = hash(0)
        let second = hash(1)
        func byte(_ word: UInt64, _ shift: Int) -> UInt8 { UInt8(truncatingIfNeeded: word >> shift) }
        return UUID(uuid: (byte(first, 56), byte(first, 48), byte(first, 40), byte(first, 32),
                           byte(first, 24), byte(first, 16), (byte(first, 8) & 0x0F) | 0x80, byte(first, 0),
                           (byte(second, 56) & 0x3F) | 0x80, byte(second, 48), byte(second, 40), byte(second, 32),
                           byte(second, 24), byte(second, 16), byte(second, 8), byte(second, 0)))
    }

    private var brokenURL: URL? {
        url?.deletingLastPathComponent().appendingPathComponent("notices.broken.jsonl")
    }

    private func didWrite() {
        if let onChange { DispatchQueue.global(qos: .utility).async(execute: onChange) }
    }

    private func read() -> Loaded {
        do {
            return try locked {
                try refreshIndex()
                noteViewed(indexedStamp)
                return Loaded(entries: sortedEntries(), limited: limited)
            }
        } catch {
            if let url, let stamp = try? Self.stamp(url) { noteViewed(stamp) }
            return Loaded(problem: (error as? Problem)?.errorDescription ?? Problem.read.errorDescription)
        }
    }

    private func noteViewed(_ stamp: Stamp?) {
        observerLock.withLock { viewedStamp = stamp }
    }

    private func recordPresent(_ entry: NoticeEntry, code: String?, who: NoticeStep.Who, at: Date) {
        recording {
            if entries[entry.id] != nil {
                return try addSteps([NoticeStep(at: at, what: .shownAgain, who: who, code: code)], to: entry.id)
            }
            var new = entry
            new.steps = [NoticeStep(at: at, what: .shown, who: who, code: code)]
            try insert(new)
            return true
        }
    }

    private func recordBegin(_ entry: NoticeEntry) {
        recording {
            if entries[entry.id] != nil { return try addSteps(entry.steps, to: entry.id) }
            try insert(Self.compacted(entry))
            return true
        }
    }

    private func recordStep(_ id: UUID, _ step: NoticeStep) {
        recording { try addSteps([step], to: id) }
    }

    private func recording(_ body: () throws -> Bool) {
        // Recording is best effort. A file error must never affect the thing being recorded.
        let changed = try? locked {
            try refreshIndex()
            return try body()
        }
        if changed == true { didWrite() }
    }

    private func insert(_ entry: NoticeEntry) throws {
        if entries.count >= Self.maximumEntries {
            var updated = entries
            updated[entry.id] = entry
            try replace(with: updated, limited: limited)
        } else {
            try append([Record(entry: entry)])
            entries[entry.id] = entry
        }
    }

    private func addSteps(_ steps: [NoticeStep], to id: UUID) throws -> Bool {
        guard !steps.isEmpty, var entry = entries[id] else { return false }
        entry.steps.append(contentsOf: steps)
        if entry.steps.count > Self.maximumSteps {
            var updated = entries
            updated[id] = Self.compacted(entry)
            try replace(with: updated, limited: limited)
        } else {
            try append(steps.map { Record(id: id, step: $0) })
            entries[id] = entry
        }
        return true
    }

    private func removeMatching(_ predicate: (NoticeEntry) -> Bool) throws -> [NoticeEntry] {
        let removed = sortedEntries().filter(predicate)
        guard !removed.isEmpty else { return [] }
        var updated = entries
        for entry in removed { updated.removeValue(forKey: entry.id) }
        try replace(with: updated, limited: limited)
        return removed
    }

    private func sortedEntries() -> [NoticeEntry] { entries.values.sorted(by: Self.newestFirst) }

    private static func newestFirst(_ a: NoticeEntry, _ b: NoticeEntry) -> Bool {
        let aDate = a.orderDate
        let bDate = b.orderDate
        return aDate == bDate ? a.id.uuidString < b.id.uuidString : aDate > bDate
    }

    /// "2027-01-01T15:30:00.123Z", the only form this file writes: ten times as fast as ISO8601DateFormatter, which takes the rest.
    private static func date(_ text: String) -> Date? {
        let c = Array(text.utf8)
        guard c.count == 24, c[4] == 45, c[7] == 45, c[10] == 84, c[13] == 58, c[16] == 58, c[19] == 46, c[23] == 90 else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var n = 0
            for i in range {
                guard (48...57).contains(c[i]) else { return nil }
                n = n * 10 + Int(c[i]) - 48
            }
            return n
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10), let hour = number(11..<13),
              let minute = number(14..<16), let second = number(17..<19), let milli = number(20..<23),
              year > 0, (1...12).contains(month), (1...[31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]).contains(day),  // 29 February goes the slow way
              hour < 24, minute < 60, second < 60 else { return nil }
        // Days since 1970-01-01 in the Gregorian calendar, counting the year from March.
        let y = month > 2 ? year : year - 1, m = (month + 9) % 12
        let days = 365 * y + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + day - 719_469
        return Date(timeIntervalSince1970: Double(((days * 24 + hour) * 60 + minute) * 60 + second) + Double(milli) / 1000)
    }

    private static func cutoff(days: Int, now: Date) -> Date {
        now.addingTimeInterval(-Double(min(max(days, 1), 365)) * 86_400)
    }

    private static func compacted(_ entry: NoticeEntry) -> NoticeEntry {
        let steps = entry.steps
        guard steps.count > maximumSteps else { return entry }
        // Keep the evidence needed to compute the same outcome after old steps go away.
        var keep: Set<Int> = [0, steps.count - 1]
        if let shown = steps.lastIndex(where: { $0.what.setsOrder }) { keep.insert(shown) }
        if let last = steps.lastIndex(where: { $0.what.affectsOutcome }) {
            keep.insert(last)
            if steps[last].what == .shown,
               let preceding = steps[..<last].lastIndex(where: { $0.what.affectsOutcome }) {
                keep.insert(preceding)
            }
        }
        if let handled = steps.lastIndex(where: { $0.what.handled }) { keep.insert(handled) }
        for i in steps.indices.reversed() where keep.count < maximumSteps && steps[i].who == .you {
            keep.insert(i)
        }
        for i in steps.indices.reversed() where keep.count < maximumSteps { keep.insert(i) }
        var reduced = entry
        reduced.steps = keep.sorted().map { steps[$0] }
        return reduced
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        guard let url else { return try body() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(url.path + ".lock", O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Problem.write }
        defer { close(fd) }
        // A stopped process can hold the lock for ever. The app and its command line must go on without it.
        // After one wait in vain, the ones queued behind it do not wait again for half a minute.
        let start = DispatchTime.now(), limit = start < impatientUntil ? start : start + .seconds(2)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EINTR || errno == EWOULDBLOCK, DispatchTime.now() < limit else {
                if start >= impatientUntil { impatientUntil = .now() + .seconds(30) }
                throw Problem.write
            }
            usleep(5_000)
        }
        impatientUntil = DispatchTime(uptimeNanoseconds: 0)
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    private static func stamp(_ url: URL) throws -> Stamp? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw Problem.read
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else { throw Problem.read }
        #if canImport(Darwin)
        let time = info.st_mtimespec
        #else
        let time = info.st_mtim
        #endif
        return Stamp(size: info.st_size, inode: info.st_ino, device: info.st_dev,
                     seconds: time.tv_sec, nanoseconds: time.tv_nsec)
    }

    private func refreshIndex() throws {
        guard let url else { return }
        let stamp = try Self.stamp(url)
        guard !indexed || stamp != indexedStamp else { return }
        indexed = false
        guard stamp != nil else {
            resetIndex()
            return
        }
        let data = try Data(contentsOf: url)
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        guard let first = lines.first,
              let fields = try? decoder.decode([String: NoticeJSON].self, from: Data(first)),
              case .number(let version) = fields["notices"], version > 0 else {
            guard let brokenURL, url.path != brokenURL.path, rename(url.path, brokenURL.path) == 0 else { throw Problem.write }
            resetIndex()
            return
        }
        guard version == 1 else { throw Problem.newer }

        var found: [UUID: NoticeEntry] = [:]
        // The last piece has no newline, so it may be a record that was never fully written.
        for line in lines.dropFirst().dropLast() where !line.isEmpty {
            guard let record = try? decoder.decode(Record.self, from: Data(line)) else { continue }
            if let entry = record.entry { found[entry.id] = entry }
            else if let id = record.id, let step = record.step { found[id]?.steps.append(step) }
        }
        header = fields
        headerNeedsNewline = lines.count == 1
        needsCompaction = found.count > Self.maximumEntries || found.values.contains { $0.steps.count > Self.maximumSteps }
        limited = fields["limited"] == .bool(true) || found.count > Self.maximumEntries
        if found.count > Self.maximumEntries {
            for entry in found.values.sorted(by: Self.newestFirst).dropFirst(Self.maximumEntries) {
                found.removeValue(forKey: entry.id)
            }
        }
        entries = found.mapValues(Self.compacted)
        indexedStamp = stamp
        indexed = true
    }

    private func resetIndex() {
        entries = [:]
        header = [:]
        limited = false
        indexedStamp = nil
        indexed = true
        headerNeedsNewline = false
        needsCompaction = false
    }

    private func append(_ records: [Record]) throws {
        guard let url else { return }
        if needsCompaction { try replace(with: entries, limited: limited) }
        var data = Data()
        for record in records { try addLine(record, to: &data) }
        if indexedStamp == nil {
            var initial = try headerData(limited: limited)
            initial.append(data)
            try writeAtomic(initial, to: url)
        } else {
            let fd = open(url.path, O_RDWR | O_APPEND | O_CLOEXEC | O_NOFOLLOW)
            guard fd >= 0 else { throw Problem.write }
            defer { close(fd) }
            guard fchmod(fd, 0o600) == 0, let size = indexedStamp?.size, size > 0 else { throw Problem.write }
            var tail: UInt8 = 0
            guard pread(fd, &tail, 1, size - 1) == 1 else { throw Problem.read }
            if tail != 0x0A {
                // Mark the torn line invalid, even if the crash left a complete object without its newline.
                data.insert(contentsOf: headerNeedsNewline ? [0x0A] : [0x21, 0x0A], at: 0)
            }
            do {
                try Self.writeAll(fd, data)
                guard fsync(fd) == 0 else { throw Problem.write }
            } catch {
                _ = ftruncate(fd, size)
                indexed = false
                throw error
            }
        }
        indexedStamp = try Self.stamp(url)
        headerNeedsNewline = false
    }

    private func replace(with updated: [UUID: NoticeEntry], limited: Bool) throws {
        let overLimit = updated.count > Self.maximumEntries
        let kept = updated.values.sorted(by: Self.newestFirst).prefix(Self.maximumEntries)
        let didLimit = limited || overLimit
        if let url {
            var contents = try headerData(limited: didLimit)
            for entry in kept { try addLine(Record(entry: entry), to: &contents) }
            try writeAtomic(contents, to: url)
            indexedStamp = try Self.stamp(url)
        }
        entries = Dictionary(uniqueKeysWithValues: kept.map { ($0.id, $0) })
        self.limited = didLimit
        headerNeedsNewline = false
        needsCompaction = false
    }

    private func headerData(limited: Bool) throws -> Data {
        var fields = header
        fields["notices"] = .number(1)
        fields["limited"] = limited ? .bool(true) : nil
        var data = Data()
        try addLine(fields, to: &data)
        return data
    }

    private func addLine<T: Encodable>(_ value: T, to data: inout Data) throws {
        data.append(try encoder.encode(value))
        data.append(0x0A)
    }

    private func writeAtomic(_ data: Data, to url: URL) throws {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".notices-\(UUID().uuidString)")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Problem.write }
        defer {
            close(fd)
            _ = unlink(temp.path)
        }
        guard fchmod(fd, 0o600) == 0 else { throw Problem.write }
        try Self.writeAll(fd, data)
        guard fsync(fd) == 0, rename(temp.path, url.path) == 0 else { throw Problem.write }
    }

    private static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let written = write(fd, start.advanced(by: offset), bytes.count - offset)
                if written < 0, errno == EINTR { continue }
                guard written > 0 else { throw Problem.write }
                offset += written
            }
        }
    }

    private static func unlinkIfPresent(_ url: URL) throws {
        if unlink(url.path) != 0, errno != ENOENT { throw Problem.write }
    }
}
