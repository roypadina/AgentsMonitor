import Foundation

/// How the popover and the menu-bar item look (Settings › Appearance). Defaults = Roy's tuned redesign (2026-12-14).
/// Display only: the alert thresholds stay in `Settings.thresholds`.
public struct Look: Codable, Equatable, Sendable {
    // Popover: cards
    public var popoverWidth = 500          // 420...560 pt
    public var cardGap = 6                 // 0...14 pt
    public var cardPadding = 11            // 2...14 pt, vertical
    public var cardRadius = 15             // 0...16 pt
    public var nameWidth = 120             // 70...150 pt
    public var providerStripe = true
    public var providerLogo = true
    public var order: CardOrder = .listed
    public var dimBlocked = false
    // Popover: bars
    public var barThickness = 4            // 2...10 pt
    public var barStyle: BarStyle = .outlined
    public var barColor: BarColor = .mono
    public var barLabels = true
    public var percentSize = 11            // 10...15 pt
    // Popover: reset times
    public var resetPlacement: ResetPlacement = .underBar
    public var resetFormat: ResetFormat = .smart
    public var resetPrefix: ResetPrefix = .none
    public var captionSize = 11            // 9...12 pt
    public var captionColor: CaptionColor = .tertiary
    // Popover: thresholds (colour only)
    public var warnFrom = 75               // 50...95 %
    public var blockedAt = 100             // 90...100 %
    public var popoverGlyph = false        // triangle / nosign beside a hot percent
    // Popover: detail view
    public var chevron: ChevronMode = .onHover
    public var expandOne = true
    public var detailEmail = true
    public var detailLimits = true
    public var detailResetDate = true
    public var detailPace = true
    public var detailSparklines = true
    public var detailExtraUsage = true
    // Menu bar: marks
    public var markScope: MarkScope = .all
    public var markStyle: MarkStyle = .bar
    public var markSize = 11               // 5...14 pt
    public var markGap = 4                 // 1...8 pt
    public var markColor: MarkColor = .steps
    public var markSource: LimitSource = .higher
    public var markBlocked: BlockedMark = .solid
    public var markFollowed: FollowedMark = .none
    public var markProviderGap = false
    // Menu bar: number
    /// "room" (most room), "worst", "local" (the local Claude account) or an account's UUID string.
    public var numberFollows = NumberFollow.mostRoom
    public var numberSource: LimitSource = .higher
    public var numberVisible: NumberVisible = .always
    public var numberGlyph = false

    /// The new look (2026-12) has rounder cards. Written with every blob, so its absence says these were saved before it.
    var cards = 2

    public init() {}

    /// Every field optional, and an unknown case falls back to its default: a newer or older blob never wipes the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Look()
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        popoverWidth = max(420, v(.popoverWidth, d.popoverWidth)); cardGap = v(.cardGap, d.cardGap)
        cardPadding = v(.cardPadding, d.cardPadding); cardRadius = v(.cardRadius, d.cardRadius)
        // A size nobody changed was saved as the old default: it moves to the new one, once. A chosen size stays.
        if !c.contains(.cards) {
            if cardGap == 8 { cardGap = d.cardGap }
            if cardPadding == 9 { cardPadding = d.cardPadding }
            if cardRadius == 8 { cardRadius = d.cardRadius }
        }
        nameWidth = v(.nameWidth, d.nameWidth); providerStripe = v(.providerStripe, d.providerStripe)
        providerLogo = v(.providerLogo, d.providerLogo); order = v(.order, d.order); dimBlocked = v(.dimBlocked, d.dimBlocked)
        barThickness = v(.barThickness, d.barThickness); barStyle = v(.barStyle, d.barStyle); barColor = v(.barColor, d.barColor)
        barLabels = v(.barLabels, d.barLabels); percentSize = v(.percentSize, d.percentSize)
        resetPlacement = v(.resetPlacement, d.resetPlacement); resetFormat = v(.resetFormat, d.resetFormat)
        resetPrefix = v(.resetPrefix, d.resetPrefix); captionSize = v(.captionSize, d.captionSize)
        captionColor = v(.captionColor, d.captionColor)
        warnFrom = v(.warnFrom, d.warnFrom); blockedAt = v(.blockedAt, d.blockedAt); popoverGlyph = v(.popoverGlyph, d.popoverGlyph)
        chevron = v(.chevron, d.chevron); expandOne = v(.expandOne, d.expandOne)
        detailEmail = v(.detailEmail, d.detailEmail); detailLimits = v(.detailLimits, d.detailLimits)
        detailResetDate = v(.detailResetDate, d.detailResetDate); detailPace = v(.detailPace, d.detailPace)
        detailSparklines = v(.detailSparklines, d.detailSparklines); detailExtraUsage = v(.detailExtraUsage, d.detailExtraUsage)
        markScope = v(.markScope, d.markScope); markStyle = v(.markStyle, d.markStyle); markSize = v(.markSize, d.markSize)
        markGap = v(.markGap, d.markGap); markColor = v(.markColor, d.markColor); markSource = v(.markSource, d.markSource)
        markBlocked = v(.markBlocked, d.markBlocked); markFollowed = v(.markFollowed, d.markFollowed)
        markProviderGap = v(.markProviderGap, d.markProviderGap)
        numberFollows = v(.numberFollows, d.numberFollows); numberSource = v(.numberSource, d.numberSource)
        numberVisible = v(.numberVisible, d.numberVisible); numberGlyph = v(.numberGlyph, d.numberGlyph)
    }

    /// The name column of the cards: `nameWidth`, and more when the longest name (`widest` points, with its icons) needs
    /// it and the three bars keep 96 pt each, enough for "Thu 9:44 PM". Reset times beside the bars leave nothing over.
    public func nameColumn(widest: Double) -> Int {
        guard resetPlacement != .inline else { return nameWidth }
        return max(nameWidth, min(Int(widest.rounded(.up)), popoverWidth - 362))
    }

    /// 0 calm, 1 warn, 2 blocked, by the display thresholds (server warnings count as warn).
    public func level(_ percent: Int, severity: Severity = .normal) -> Int {
        percent >= blockedAt ? 2 : percent >= warnFrom || severity >= .warning ? 1 : 0
    }
}

public enum NumberFollow {
    public static let mostRoom = "room", worst = "worst", local = "local"
}

public enum CardOrder: String, Codable, CaseIterable, Sendable { case listed, mostRoom, blockedLast }
public enum BarStyle: String, Codable, CaseIterable, Sendable { case rounded, square, segmented, outlined }
public enum BarColor: String, Codable, CaseIterable, Sendable { case mono, traffic, gradient }
public enum ResetPlacement: String, Codable, CaseIterable, Sendable { case underBar, inline, oneLine, onHover, hidden }
public enum ResetFormat: String, Codable, CaseIterable, Sendable { case smart, relative, clock, both }
public enum ResetPrefix: String, Codable, CaseIterable, Sendable { case none, resets, arrow }
public enum CaptionColor: String, Codable, CaseIterable, Sendable { case tertiary, muted, plain }
public enum ChevronMode: String, Codable, CaseIterable, Sendable { case always, onHover, none }
public enum MarkScope: String, Codable, CaseIterable, Sendable { case all, claude, none }
public enum MarkStyle: String, Codable, CaseIterable, Sendable { case dot, ring, square, bar }
public enum MarkColor: String, Codable, CaseIterable, Sendable { case gradient, steps, mono }
public enum BlockedMark: String, Codable, CaseIterable, Sendable { case solid, hollow, slash }
public enum FollowedMark: String, Codable, CaseIterable, Sendable { case none, underline, outline, larger }
public enum NumberVisible: String, Codable, CaseIterable, Sendable { case always, fromWarn, never }
/// Which limit a mark or the number shows.
public enum LimitSource: String, Codable, CaseIterable, Sendable {
    case higher, session, week, all

    public func percent(_ snapshot: UsageSnapshot) -> Int? {
        func kind(_ kinds: Set<String>) -> Int? { snapshot.limits.first { kinds.contains($0.kind) }?.percent }
        switch self {
        case .higher: return snapshot.blockingPercent
        case .session: return kind(["session", "five_hour"])
        case .week: return kind(["weekly_all", "seven_day"])
        case .all: return snapshot.limits.map(\.percent).max()
        }
    }
}
