import Foundation

// API key visibility, counting and custom totals across OpenRouter and Anthropic.
// Totals use the UTC calendar (day, Monday week, month), "as of the last poll" on both sides.

// MARK: - Types

public enum KeyProvider: String, Codable, CaseIterable, Sendable { case openRouter = "or", anthropic = "an" }

/// One key of either provider. Encodes as "or:<hash | pasted:UUID>" or "an:apikey_…" (the id may hold ":").
public struct KeyRef: Hashable, Codable, Sendable {
    public let provider: KeyProvider
    public let id: String

    public init(_ provider: KeyProvider, _ id: String) {
        self.provider = provider
        self.id = id
    }

    public init?(string: String) {
        guard let colon = string.firstIndex(of: ":"),
              let provider = KeyProvider(rawValue: String(string[..<colon])) else { return nil }
        let id = String(string[string.index(after: colon)...])
        guard !id.isEmpty else { return nil }
        self.init(provider, id)
    }

    public var string: String { "\(provider.rawValue):\(id)" }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let ref = KeyRef(string: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a key ref"))
        }
        self = ref
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(string)
    }
}

/// Anthropic per-key settings. Only non-default entries are stored. Never `.menuBar` (reads as `.popover`).
public struct KeyPrefs: Codable, Equatable, Sendable {
    public var placement: Placement = .more
    public var counted = true

    public init(placement: Placement = .more, counted: Bool = true) {
        self.placement = placement == .menuBar ? .popover : placement
        self.counted = counted
    }

    /// Lenient, like `OpenRouterKeyConfig`: one bad field must not drop the user's prefs.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(placement: ((try? c.decodeIfPresent(Placement.self, forKey: .placement)) ?? nil) ?? .more,
                  counted: ((try? c.decodeIfPresent(Bool.self, forKey: .counted)) ?? nil) ?? true)
    }
}

/// Where a key shows and whether it counts when the app sees it for the first time (Settings › API Keys › New keys).
public struct NewKeyDefaults: Codable, Equatable, Sendable {
    public var placement: Placement = .more
    public var counted = true

    public init(placement: Placement = .more, counted: Bool = true) {
        self.placement = placement
        self.counted = counted
    }

    /// Lenient, as `KeyPrefs`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(placement: ((try? c.decodeIfPresent(Placement.self, forKey: .placement)) ?? nil) ?? .more,
                  counted: ((try? c.decodeIfPresent(Bool.self, forKey: .counted)) ?? nil) ?? true)
    }
}

/// Which keys the app has seen, so that a key is new once only: not after a restart, a failed check or a time away.
/// A provider's first list ever is not new: those keys were there before the app looked.
struct KeyMemory: Codable, Equatable {
    var openRouterListed = false
    /// Managed keys that left OpenRouter's list, with the user's choices and without OpenRouter's name and label.
    var openRouterAway: [OpenRouterKeyConfig] = []
    /// nil until Anthropic's first list.
    var anthropicSeen: Set<String>?
    /// New keys that started hidden, until the user shows them or says to keep them hidden.
    var newHidden: [KeyRef] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        openRouterListed = ((try? c.decodeIfPresent(Bool.self, forKey: .openRouterListed)) ?? nil) ?? true
        openRouterAway = ((try? c.decodeIfPresent([OpenRouterKeyConfig].self, forKey: .openRouterAway)) ?? nil) ?? []
        anthropicSeen = (try? c.decodeIfPresent(Set<String>.self, forKey: .anthropicSeen)) ?? nil
        newHidden = ((try? c.decodeIfPresent([KeyRef].self, forKey: .newHidden)) ?? nil) ?? []
    }

    /// The managed keys of `old` that are not in `ids` any more.
    mutating func leave(_ old: [OpenRouterKeyConfig], except ids: Set<String> = []) {
        for var config in old where config.source == .managed && !ids.contains(config.id) {
            config.lastName = nil
            config.lastLabel = nil
            openRouterAway.removeAll { $0.id == config.id }
            openRouterAway.append(config)
        }
    }

    /// A key that was not in `old`: back with the choices it had, or new.
    mutating func settle(_ configs: [OpenRouterKeyConfig], old: [OpenRouterKeyConfig], new: NewKeyDefaults) -> [OpenRouterKeyConfig] {
        leave(old, except: Set(configs.map(\.id)))
        let known = Set(old.map(\.id))
        let settled = configs.map { config -> OpenRouterKeyConfig in
            guard config.source == .managed, !known.contains(config.id) else { return config }
            var config = config
            if let index = openRouterAway.firstIndex(where: { $0.id == config.id }) {
                let away = openRouterAway.remove(at: index)
                (config.nickname, config.placement, config.counted) = (away.nickname, away.placement, away.counted)
            } else if openRouterListed {
                (config.placement, config.counted) = (new.placement, new.counted)
                if new.placement == .hidden { newHidden.append(KeyRef(.openRouter, config.id)) }
            }
            return config
        }
        openRouterListed = true
        return settled
    }

    /// Anthropic's list as it came in; `prefs` gets the new keys' settings.
    mutating func settle(_ ids: [String], prefs: inout [String: KeyPrefs], new: NewKeyDefaults) {
        guard let seen = anthropicSeen else { anthropicSeen = Set(ids); return }
        for id in ids where !seen.contains(id) {
            anthropicSeen?.insert(id)
            guard prefs[id] == nil else { continue }
            let start = KeyPrefs(placement: new.placement, counted: new.counted)
            if start != KeyPrefs() { prefs[id] = start }
            if start.placement == .hidden { newHidden.append(KeyRef(.anthropic, id)) }
        }
    }
}

/// A named custom total. Members of either provider; refs that no longer resolve are kept (never pruned).
public struct SpendGroup: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var members: [KeyRef]
    public var showsWhenCollapsed: Bool

    public init(id: UUID = UUID(), name: String, members: [KeyRef] = [], showsWhenCollapsed: Bool = true) {
        self.id = id
        self.name = name
        self.members = members
        self.showsWhenCollapsed = showsWhenCollapsed
    }

    /// Lenient: an unreadable member is skipped, never the whole group.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = ((try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? nil) ?? UUID()
        name = ((try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil) ?? "Total"
        members = (((try? c.decodeIfPresent([String].self, forKey: .members)) ?? nil) ?? []).compactMap(KeyRef.init(string:))
        showsWhenCollapsed = ((try? c.decodeIfPresent(Bool.self, forKey: .showsWhenCollapsed)) ?? nil) ?? true
    }
}

/// How Anthropic key rows and the Anthropic section Total read. The cross-provider Totals always use the calendar.
public enum AnthropicPeriod: String, Codable, CaseIterable, Sendable {
    case last30Days, calendar

    public var label: String {
        switch self {
        case .last30Days: return "Last 30 days"
        case .calendar: return "Today · Week · Month (UTC)"
        }
    }
}

/// One key as the totals see it. A nil amount = this key could not be read.
public struct KeyLine: Hashable, Identifiable, Sendable {
    public let ref: KeyRef
    public let name: String
    public let placement: Placement
    public let counted: Bool
    public let today, week, month: Double?
    public let stale: Bool                      // numbers from an older poll
    public var id: KeyRef { ref }
    public var isRead: Bool { today != nil && week != nil && month != nil }

    public init(ref: KeyRef, name: String, placement: Placement, counted: Bool,
                today: Double?, week: Double?, month: Double?, stale: Bool = false) {
        self.ref = ref; self.name = name; self.placement = placement; self.counted = counted
        self.today = today; self.week = week; self.month = month; self.stale = stale
    }
}

/// What a provider can give right now. Decides what a ref without a line means.
public enum ProviderData: Sendable, Equatable {
    case off                                    // not connected
    case notLoaded                              // connected, no numbers yet (first poll, or failed with nothing kept)
    case ok(stale: Bool)                        // a snapshot, live or kept from an older poll
}

public struct SpendSources: Sendable, Equatable {
    public var openRouter: ProviderData
    public var anthropic: ProviderData

    public init(openRouter: ProviderData, anthropic: ProviderData) {
        self.openRouter = openRouter
        self.anthropic = anthropic
    }

    public subscript(_ provider: KeyProvider) -> ProviderData {
        provider == .openRouter ? openRouter : anthropic
    }
}

public struct SpendTotal: Hashable, Sendable {
    public var today = 0.0, week = 0.0, month = 0.0
    public var keys = 0                         // members that resolved and were summed
    public var unread = 0                       // no amounts: key error, per-day cost missing, or provider .notLoaded
    public var loading = 0                      // the part of `unread` whose provider has no numbers yet
    public var missing = 0                      // provider .ok, but the id is not in its list (deleted key)
    public var off = 0                          // refs of a provider that is not connected
    public var hidden = 0                       // summed members whose placement is .hidden
    public var stale = false
    public var isPartial: Bool { unread > 0 || stale }
    public var isWaiting: Bool { keys == 0 && unread > 0 && unread == loading }   // first poll only: placeholder, not "$0.00"

    public init() {}

    mutating func add(_ line: KeyLine) {
        guard let t = line.today, let w = line.week, let m = line.month else { unread += 1; return }
        today += t; week += w; month += m
        keys += 1
        if line.placement == .hidden { hidden += 1 }
        if line.stale { stale = true }
    }
}

// MARK: - Math

public enum SpendTotals {
    /// OpenRouter lines in config order (from the configs: a config without fresh usage is unread), then
    /// Anthropic lines in snapshot order with windows cut at the snapshot's `fetchedAt`.
    /// A provider without a snapshot gives no lines (`sources` says why).
    public static func lines(openRouter configs: [OpenRouterKeyConfig], state: OpenRouterState,
                             anthropic: AnthropicSpendState, prefs: [String: KeyPrefs]) -> [KeyLine] {
        var lines: [KeyLine] = []
        let orSnapshot: OpenRouterSnapshot?, orStale: Bool
        switch state {
        case .ok(let s): (orSnapshot, orStale) = (s, false)
        case .stale(let s, _): (orSnapshot, orStale) = (s, true)
        case .idle, .failed: (orSnapshot, orStale) = (nil, false)
        }
        if let orSnapshot {
            let usages = Dictionary(orSnapshot.keys.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for config in configs {
                let usage = usages[config.id].flatMap { $0.error == nil ? $0 : nil }
                lines.append(KeyLine(ref: KeyRef(.openRouter, config.id), name: config.displayName,
                                     placement: config.placement, counted: config.counted,
                                     today: usage?.usageDaily, week: usage?.usageWeekly, month: usage?.usageMonthly,
                                     stale: orStale))
            }
        }
        let anSnapshot: AnthropicSpendSnapshot?, anStale: Bool
        switch anthropic {
        case .ok(let s): (anSnapshot, anStale) = (s, false)
        case .failed(_, let last): (anSnapshot, anStale) = (last, true)
        case .off, .loading: (anSnapshot, anStale) = (nil, false)
        }
        if let anSnapshot {
            let now = anSnapshot.fetchedAt
            for key in anSnapshot.keys {
                let p = prefs[key.id] ?? KeyPrefs()
                lines.append(KeyLine(ref: KeyRef(.anthropic, key.id), name: key.name, placement: p.placement, counted: p.counted,
                                     today: key.spend(in: .utcDay, now: now), week: key.spend(in: .utcWeek, now: now),
                                     month: key.spend(in: .utcMonth, now: now), stale: anStale))
            }
        }
        return lines
    }

    public static func sources(openRouterState: OpenRouterState, configured: Bool,
                               anthropicState: AnthropicSpendState) -> SpendSources {
        let openRouter: ProviderData
        switch openRouterState {
        case _ where !configured: openRouter = .off
        case .idle, .failed: openRouter = .notLoaded
        case .ok: openRouter = .ok(stale: false)
        case .stale: openRouter = .ok(stale: true)
        }
        let anthropic: ProviderData
        switch anthropicState {
        case .off: anthropic = .off
        case .loading, .failed(_, last: nil): anthropic = .notLoaded
        case .ok: anthropic = .ok(stale: false)
        case .failed: anthropic = .ok(stale: true)
        }
        return SpendSources(openRouter: openRouter, anthropic: anthropic)
    }

    /// Every counted key (hidden ones too). A connected provider with no numbers yet adds one `unread`,
    /// so the Total is never a silent one-provider sum.
    public static func main(_ lines: [KeyLine], sources: SpendSources) -> SpendTotal {
        var total = SpendTotal()
        for line in lines where line.counted { total.add(line) }
        for provider in KeyProvider.allCases where sources[provider] == .notLoaded { total.unread += 1; total.loading += 1 }
        return total
    }

    /// The group's members, whatever their `counted` flag. A ref without a line reads through its provider.
    public static func group(_ group: SpendGroup, lines: [KeyLine], sources: SpendSources) -> SpendTotal {
        let byRef = Dictionary(lines.map { ($0.ref, $0) }, uniquingKeysWith: { first, _ in first })
        var total = SpendTotal()
        for ref in group.members {
            if let line = byRef[ref] { total.add(line); continue }
            switch sources[ref.provider] {
            case .ok: total.missing += 1
            case .off: total.off += 1
            case .notLoaded: total.unread += 1; total.loading += 1
            }
        }
        return total
    }

    /// A total's card: visible members largest month first (unread last), hidden members folded without names.
    public static func breakdown(_ group: SpendGroup, lines: [KeyLine]) -> (rows: [KeyLine], hiddenCount: Int, hiddenMonth: Double) {
        let members = Set(group.members)
        let mine = lines.filter { members.contains($0.ref) }
        let hidden = mine.filter { $0.placement == .hidden }
        let rows = mine.filter { $0.placement != .hidden }.sorted { ($0.month ?? -1) > ($1.month ?? -1) }
        return (rows, hidden.count, hidden.reduce(0) { $0 + ($1.month ?? 0) })
    }

    /// The Anthropic section graph: counted keys' own per-day series summed. Empty when any of them has none.
    public static func countedDaily(_ keys: [AnthropicKeySpend], prefs: [String: KeyPrefs]) -> [AnthropicDaySpend] {
        let counted = keys.filter { prefs[$0.id]?.counted ?? true }
        guard !counted.isEmpty, !counted.contains(where: { $0.daily.isEmpty }) else { return [] }
        var byDay: [Date: (actual: Double, estimated: Double)] = [:]
        for day in counted.flatMap(\.daily) {
            byDay[day.day, default: (0, 0)].actual += day.actualUSD
            byDay[day.day, default: (0, 0)].estimated += day.estimatedUSD
        }
        return byDay.keys.sorted().map { AnthropicDaySpend(day: $0, actualUSD: byDay[$0]!.actual, estimatedUSD: byDay[$0]!.estimated) }
    }
}

public enum KeyVisibility {
    /// Collapsed: rows with `showsInPopover`; expanded: every visible row. `more` = visible rows not shown
    /// (0 when expanded); hidden rows are never shown nor in `more`.
    public static func rows(_ lines: [KeyLine], collapsed: Bool) -> (shown: [KeyLine], more: Int, hidden: Int) {
        let visible = lines.filter { $0.placement.showsOnMore }
        let shown = collapsed ? visible.filter { $0.placement.showsInPopover } : visible
        return (shown, visible.count - shown.count, lines.count - visible.count)
    }
}

public enum KeyPrefsMigration {
    /// The old "pinned while collapsed" list (space-separated Anthropic key ids) as prefs: each pin = `.popover`.
    public static func fromPins(_ raw: String) -> [String: KeyPrefs] {
        Dictionary(raw.split(separator: " ").map { (String($0), KeyPrefs(placement: .popover)) },
                   uniquingKeysWith: { first, _ in first })
    }
}

// MARK: - Store

extension AppStore {
    static let anthropicKeyPrefsKey = "AgentsMonitor.anthropicKeyPrefs"
    static let spendGroupsKey = "AgentsMonitor.spendGroups"
    static let keyMemoryKey = "AgentsMonitor.keyMemory"
    static let anthropicPeriodKey = "AgentsMonitor.anthropicPeriod"
    /// Written by app versions before custom totals (popover Anthropic section pins); left in place for a downgrade.
    static let legacyAnthropicPinsKey = "anthropicSpendPinnedKeys"

    /// Saved prefs; without any (first launch of this version), the old pins once. `save()` always writes the
    /// key, so the migration never runs again.
    static func loadAnthropicKeyPrefs(_ defaults: UserDefaults) -> [String: KeyPrefs] {
        guard let data = defaults.data(forKey: anthropicKeyPrefsKey) else {
            return KeyPrefsMigration.fromPins(defaults.string(forKey: legacyAnthropicPinsKey) ?? "")
        }
        return (try? JSONDecoder().decode([String: KeyPrefs].self, from: data)) ?? [:]
    }

    /// `managed`: keys listed by a version that kept no memory.
    static func loadKeyMemory(managed: Bool, _ defaults: UserDefaults) -> KeyMemory {
        if let memory = defaults.data(forKey: keyMemoryKey).flatMap({ try? JSONDecoder().decode(KeyMemory.self, from: $0) }) { return memory }
        var memory = KeyMemory()
        memory.openRouterListed = managed
        return memory
    }

    static func loadSpendGroups(_ defaults: UserDefaults) -> [SpendGroup] {
        defaults.data(forKey: spendGroupsKey).flatMap { try? JSONDecoder().decode([SpendGroup].self, from: $0) } ?? []
    }

    static func loadAnthropicPeriod(_ defaults: UserDefaults) -> AnthropicPeriod {
        defaults.string(forKey: anthropicPeriodKey).flatMap(AnthropicPeriod.init(rawValue:)) ?? .last30Days
    }

    func saveKeyTotals() {
        if let data = try? JSONEncoder().encode(anthropicKeyPrefs) { defaults.set(data, forKey: Self.anthropicKeyPrefsKey) }
        if let data = try? JSONEncoder().encode(spendGroups) { defaults.set(data, forKey: Self.spendGroupsKey) }
        if let data = try? JSONEncoder().encode(keyMemory) { defaults.set(data, forKey: Self.keyMemoryKey) }
        defaults.set(anthropicPeriod.rawValue, forKey: Self.anthropicPeriodKey)
    }

    // MARK: Per-key settings

    public func anthropicPrefs(_ id: String) -> KeyPrefs { anthropicKeyPrefs[id] ?? KeyPrefs() }

    /// Either provider; Anthropic `.menuBar` is stored as `.popover`. One save for a whole selection.
    public func setPlacement(_ placement: Placement, for refs: [KeyRef]) {
        for ref in refs {
            switch ref.provider {
            case .openRouter:
                if let i = openRouterKeys.firstIndex(where: { $0.id == ref.id }) { openRouterKeys[i].placement = placement }
            case .anthropic:
                updateAnthropicPrefs(ref.id) { $0 = KeyPrefs(placement: placement, counted: $0.counted) }
            }
        }
        keyMemory.newHidden.removeAll(where: refs.contains)
        save()
    }

    public func setCounted(_ counted: Bool, for refs: [KeyRef]) {
        for ref in refs {
            switch ref.provider {
            case .openRouter:
                if let i = openRouterKeys.firstIndex(where: { $0.id == ref.id }) { openRouterKeys[i].counted = counted }
            case .anthropic:
                updateAnthropicPrefs(ref.id) { $0.counted = counted }
            }
        }
        save()
    }

    /// OpenRouter key, like `setPlacement(_:forKey:)`.
    public func setCounted(_ counted: Bool, forKey id: String) { setCounted(counted, for: [KeyRef(.openRouter, id)]) }
    public func setAnthropicPlacement(_ placement: Placement, forKey id: String) { setPlacement(placement, for: [KeyRef(.anthropic, id)]) }
    public func setAnthropicCounted(_ counted: Bool, forKey id: String) { setCounted(counted, for: [KeyRef(.anthropic, id)]) }

    /// Only non-default entries are stored.
    private func updateAnthropicPrefs(_ id: String, _ change: (inout KeyPrefs) -> Void) {
        var prefs = anthropicPrefs(id)
        change(&prefs)
        anthropicKeyPrefs[id] = prefs == KeyPrefs() ? nil : prefs
    }

    // MARK: New keys

    /// Before Anthropic's numbers show.
    func settleAnthropicKeys(_ snapshot: AnthropicSpendSnapshot) {
        let before = keyMemory
        keyMemory.settle(snapshot.keys.map(\.id), prefs: &anthropicKeyPrefs, new: settings.newKeys)
        if keyMemory != before { save() }
    }

    /// Keys that started hidden and that the user has not looked at, in the lists the app has now.
    public func newHiddenKeys(_ provider: KeyProvider? = nil) -> [KeyLine] {
        guard !keyMemory.newHidden.isEmpty else { return [] }
        return keyLines.filter { $0.placement == .hidden && keyMemory.newHidden.contains($0.ref) && (provider ?? $0.ref.provider) == $0.ref.provider }
    }

    /// In the open list and in the Total, as a new key is without the user's setting.
    public func showNewKeys() {
        let refs = newHiddenKeys().map(\.ref)
        setCounted(true, for: refs)
        setPlacement(.more, for: refs)
    }

    /// As if these keys had just appeared, for the pictures.
    public func setNewKeysForTesting(_ refs: [KeyRef]) {
        setPlacement(settings.newKeys.placement, for: refs)
        setCounted(settings.newKeys.counted, for: refs)
        keyMemory.newHidden = refs
    }

    public func keepNewKeysHidden() {
        keyMemory.newHidden = []
        save()
    }

    // MARK: Custom totals

    /// Appended (custom totals list in creation order). Returns the new id so the UI can open its editor.
    @discardableResult
    public func addSpendGroup(name: String = "New Total", members: [KeyRef] = []) -> UUID {
        let group = SpendGroup(name: name, members: Self.unique(members))
        spendGroups.append(group)
        save()
        return group.id
    }

    /// Trimmed; a blank name keeps the old one.
    public func renameSpendGroup(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = spendGroups.firstIndex(where: { $0.id == id }) else { return }
        spendGroups[i].name = trimmed
        save()
    }

    /// Duplicates dropped, order kept.
    /// `opened`: the members when an editor opened. What a command added or took out since then stays so.
    public func setSpendGroupMembers(_ id: UUID, _ members: [KeyRef], editedFrom opened: [KeyRef]? = nil) {
        guard let i = spendGroups.firstIndex(where: { $0.id == id }) else { return }
        let now = spendGroups[i].members, opened = opened ?? now
        spendGroups[i].members = Self.unique(members.filter { now.contains($0) || !opened.contains($0) } + now.filter { !opened.contains($0) })
        save()
    }

    public func setShowsWhenCollapsed(_ on: Bool, forGroup id: UUID) {
        guard let i = spendGroups.firstIndex(where: { $0.id == id }) else { return }
        spendGroups[i].showsWhenCollapsed = on
        save()
    }

    public func removeSpendGroup(_ id: UUID) {
        spendGroups.removeAll { $0.id == id }
        save()
    }

    private static func unique(_ refs: [KeyRef]) -> [KeyRef] {
        var seen = Set<KeyRef>()
        return refs.filter { seen.insert($0).inserted }
    }

    // MARK: What the views read

    public var keyLines: [KeyLine] {
        SpendTotals.lines(openRouter: openRouterKeys, state: openRouterState, anthropic: anthropicSpend, prefs: anthropicKeyPrefs)
    }

    public var spendSources: SpendSources {
        SpendTotals.sources(openRouterState: openRouterState, configured: openRouterConfigured, anthropicState: anthropicSpend)
    }

    public var mainSpendTotal: SpendTotal { SpendTotals.main(keyLines, sources: spendSources) }

    /// Every custom total in list order with its sum (lines computed once).
    public var spendGroupTotals: [(group: SpendGroup, total: SpendTotal)] {
        let lines = keyLines, sources = spendSources
        return spendGroups.map { ($0, SpendTotals.group($0, lines: lines, sources: sources)) }
    }
}
