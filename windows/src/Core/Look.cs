using System.Text.Json.Nodes;

namespace AgentsMonitor;

// Stored by their Swift names, first letter in lower case (Names.Of, Names.Parse).
public enum CardOrder { Listed, MostRoom, BlockedLast }
public enum BarStyle { Rounded, Square, Segmented, Outlined }
public enum BarColor { Mono, Traffic, Gradient }
public enum ResetPlacement { UnderBar, Inline, OneLine, OnHover, Hidden }
public enum ResetFormat { Smart, Relative, Clock, Both }
public enum ResetPrefix { None, Resets, Arrow }
public enum CaptionColor { Tertiary, Muted, Plain }
public enum ChevronMode { Always, OnHover, None }
public enum MarkScope { All, Claude, None }
public enum MarkStyle { Dot, Ring, Square, Bar }
public enum MarkColor { Gradient, Steps, Mono }
public enum BlockedMark { Solid, Hollow, Slash }
public enum FollowedMark { None, Underline, Outline, Larger }
public enum NumberVisible { Always, FromWarn, Never }
public enum LimitSource { Higher, Session, Week, All }

public static class NumberFollow
{
    public const string MostRoom = "room", Worst = "worst", Local = "local";
}

/// <summary>Swift's raw values of an enum: the case's name with a small first letter.</summary>
public static class Names
{
    public static string Of<T>(T value) where T : struct, Enum
    {
        var name = value.ToString();
        return char.ToLowerInvariant(name[0]) + name[1..];
    }
    /// <summary>Case-sensitive; null for anything unknown.</summary>
    public static T? Parse<T>(string? stored) where T : struct, Enum
    {
        foreach (var value in Enum.GetValues<T>())
            if (Of(value) == stored) return value;
        return null;
    }
}

/// <summary>How the panel and the tray icon look (Settings, Appearance). Display only: the alert thresholds stay in <see cref="Settings.Thresholds"/>.</summary>
public sealed record Look
{
    // Popover: cards
    public int PopoverWidth { get; init; } = 500;  // 420...560 pt
    public int CardGap { get; init; } = 6;  // 0...14 pt
    public int CardPadding { get; init; } = 11;  // 2...14 pt, vertical
    public int CardRadius { get; init; } = 15;  // 0...16 pt
    public int NameWidth { get; init; } = 120;  // 70...150 pt
    public bool ProviderStripe { get; init; } = true;
    public bool ProviderLogo { get; init; } = true;
    public CardOrder Order { get; init; } = CardOrder.Listed;
    public bool DimBlocked { get; init; } = false;
    // Popover: bars
    public int BarThickness { get; init; } = 4;  // 2...10 pt
    public BarStyle BarStyle { get; init; } = BarStyle.Outlined;
    public BarColor BarColor { get; init; } = BarColor.Mono;
    public bool BarLabels { get; init; } = true;
    public int PercentSize { get; init; } = 11;  // 10...15 pt
    // Popover: reset times
    public ResetPlacement ResetPlacement { get; init; } = ResetPlacement.UnderBar;
    public ResetFormat ResetFormat { get; init; } = ResetFormat.Smart;
    public ResetPrefix ResetPrefix { get; init; } = ResetPrefix.None;
    public int CaptionSize { get; init; } = 11;  // 9...12 pt
    public CaptionColor CaptionColor { get; init; } = CaptionColor.Tertiary;
    // Popover: thresholds (colour only)
    public int WarnFrom { get; init; } = 75;  // 50...95 %
    public int BlockedAt { get; init; } = 100;  // 90...100 %
    public bool PopoverGlyph { get; init; } = false;  // triangle / nosign beside a hot percent
    // Popover: detail view
    public ChevronMode Chevron { get; init; } = ChevronMode.OnHover;
    public bool ExpandOne { get; init; } = true;
    public bool DetailEmail { get; init; } = true;
    public bool DetailLimits { get; init; } = true;
    public bool DetailResetDate { get; init; } = true;
    public bool DetailPace { get; init; } = true;
    public bool DetailSparklines { get; init; } = true;
    public bool DetailExtraUsage { get; init; } = true;
    // Menu bar: marks
    public MarkScope MarkScope { get; init; } = MarkScope.All;
    public MarkStyle MarkStyle { get; init; } = MarkStyle.Bar;
    public int MarkSize { get; init; } = 11;  // 5...14 pt
    public int MarkGap { get; init; } = 4;  // 1...8 pt
    public MarkColor MarkColor { get; init; } = MarkColor.Steps;
    public LimitSource MarkSource { get; init; } = LimitSource.Higher;
    public BlockedMark MarkBlocked { get; init; } = BlockedMark.Solid;
    public FollowedMark MarkFollowed { get; init; } = FollowedMark.None;
    public bool MarkProviderGap { get; init; } = false;
    // Menu bar: number
    /// "room" (most room), "worst", "local" (the local Claude account) or an account's UUID string.
    public string NumberFollows { get; init; } = NumberFollow.MostRoom;
    public LimitSource NumberSource { get; init; } = LimitSource.Higher;
    public NumberVisible NumberVisible { get; init; } = NumberVisible.Always;
    public bool NumberGlyph { get; init; } = false;

    public JsonObject Write() => new()
    {
        ["popoverWidth"] = PopoverWidth,
        ["cardGap"] = CardGap,
        ["cardPadding"] = CardPadding,
        ["cardRadius"] = CardRadius,
        ["nameWidth"] = NameWidth,
        ["providerStripe"] = ProviderStripe,
        ["providerLogo"] = ProviderLogo,
        ["order"] = Names.Of(Order),
        ["dimBlocked"] = DimBlocked,
        ["barThickness"] = BarThickness,
        ["barStyle"] = Names.Of(BarStyle),
        ["barColor"] = Names.Of(BarColor),
        ["barLabels"] = BarLabels,
        ["percentSize"] = PercentSize,
        ["resetPlacement"] = Names.Of(ResetPlacement),
        ["resetFormat"] = Names.Of(ResetFormat),
        ["resetPrefix"] = Names.Of(ResetPrefix),
        ["captionSize"] = CaptionSize,
        ["captionColor"] = Names.Of(CaptionColor),
        ["warnFrom"] = WarnFrom,
        ["blockedAt"] = BlockedAt,
        ["popoverGlyph"] = PopoverGlyph,
        ["chevron"] = Names.Of(Chevron),
        ["expandOne"] = ExpandOne,
        ["detailEmail"] = DetailEmail,
        ["detailLimits"] = DetailLimits,
        ["detailResetDate"] = DetailResetDate,
        ["detailPace"] = DetailPace,
        ["detailSparklines"] = DetailSparklines,
        ["detailExtraUsage"] = DetailExtraUsage,
        ["markScope"] = Names.Of(MarkScope),
        ["markStyle"] = Names.Of(MarkStyle),
        ["markSize"] = MarkSize,
        ["markGap"] = MarkGap,
        ["markColor"] = Names.Of(MarkColor),
        ["markSource"] = Names.Of(MarkSource),
        ["markBlocked"] = Names.Of(MarkBlocked),
        ["markFollowed"] = Names.Of(MarkFollowed),
        ["markProviderGap"] = MarkProviderGap,
        ["numberFollows"] = NumberFollows,
        ["numberSource"] = Names.Of(NumberSource),
        ["numberVisible"] = Names.Of(NumberVisible),
        ["numberGlyph"] = NumberGlyph,
        ["cards"] = 2,
    };
    /// <summary>Every field optional; an unknown case falls back to its default. Never null for an object.</summary>
    public static Look? Read(JsonNode? n)
    {
        if (n is not JsonObject obj) return null;
        var d = new Look();
        int? Int(string key) => StoredJson.WholeInt(Json.At(obj, key));
        bool? Bool(string key) => StoredJson.Boolean(Json.At(obj, key));
        string? Str(string key) => Json.Str(obj, key);
        T? Case<T>(string key) where T : struct, Enum => Names.Parse<T>(Str(key));

        var cardGap = Int("cardGap") ?? d.CardGap;
        var cardPadding = Int("cardPadding") ?? d.CardPadding;
        var cardRadius = Int("cardRadius") ?? d.CardRadius;
        // Old defaults migrate once; a chosen size stays.
        if (!StoredJson.Contains(obj, "cards"))
        {
            if (cardGap == 8) cardGap = d.CardGap;
            if (cardPadding == 9) cardPadding = d.CardPadding;
            if (cardRadius == 8) cardRadius = d.CardRadius;
        }

        return new Look
        {
            PopoverWidth = Math.Max(420, Int("popoverWidth") ?? d.PopoverWidth),
            CardGap = cardGap,
            CardPadding = cardPadding,
            CardRadius = cardRadius,
            NameWidth = Int("nameWidth") ?? d.NameWidth,
            ProviderStripe = Bool("providerStripe") ?? d.ProviderStripe,
            ProviderLogo = Bool("providerLogo") ?? d.ProviderLogo,
            Order = Case<CardOrder>("order") ?? d.Order,
            DimBlocked = Bool("dimBlocked") ?? d.DimBlocked,
            BarThickness = Int("barThickness") ?? d.BarThickness,
            BarStyle = Case<BarStyle>("barStyle") ?? d.BarStyle,
            BarColor = Case<BarColor>("barColor") ?? d.BarColor,
            BarLabels = Bool("barLabels") ?? d.BarLabels,
            PercentSize = Int("percentSize") ?? d.PercentSize,
            ResetPlacement = Case<ResetPlacement>("resetPlacement") ?? d.ResetPlacement,
            ResetFormat = Case<ResetFormat>("resetFormat") ?? d.ResetFormat,
            ResetPrefix = Case<ResetPrefix>("resetPrefix") ?? d.ResetPrefix,
            CaptionSize = Int("captionSize") ?? d.CaptionSize,
            CaptionColor = Case<CaptionColor>("captionColor") ?? d.CaptionColor,
            WarnFrom = Int("warnFrom") ?? d.WarnFrom,
            BlockedAt = Int("blockedAt") ?? d.BlockedAt,
            PopoverGlyph = Bool("popoverGlyph") ?? d.PopoverGlyph,
            Chevron = Case<ChevronMode>("chevron") ?? d.Chevron,
            ExpandOne = Bool("expandOne") ?? d.ExpandOne,
            DetailEmail = Bool("detailEmail") ?? d.DetailEmail,
            DetailLimits = Bool("detailLimits") ?? d.DetailLimits,
            DetailResetDate = Bool("detailResetDate") ?? d.DetailResetDate,
            DetailPace = Bool("detailPace") ?? d.DetailPace,
            DetailSparklines = Bool("detailSparklines") ?? d.DetailSparklines,
            DetailExtraUsage = Bool("detailExtraUsage") ?? d.DetailExtraUsage,
            MarkScope = Case<MarkScope>("markScope") ?? d.MarkScope,
            MarkStyle = Case<MarkStyle>("markStyle") ?? d.MarkStyle,
            MarkSize = Int("markSize") ?? d.MarkSize,
            MarkGap = Int("markGap") ?? d.MarkGap,
            MarkColor = Case<MarkColor>("markColor") ?? d.MarkColor,
            MarkSource = Case<LimitSource>("markSource") ?? d.MarkSource,
            MarkBlocked = Case<BlockedMark>("markBlocked") ?? d.MarkBlocked,
            MarkFollowed = Case<FollowedMark>("markFollowed") ?? d.MarkFollowed,
            MarkProviderGap = Bool("markProviderGap") ?? d.MarkProviderGap,
            NumberFollows = Str("numberFollows") ?? d.NumberFollows,
            NumberSource = Case<LimitSource>("numberSource") ?? d.NumberSource,
            NumberVisible = Case<NumberVisible>("numberVisible") ?? d.NumberVisible,
            NumberGlyph = Bool("numberGlyph") ?? d.NumberGlyph,
        };
    }
    /// <summary>0 calm, 1 warn, 2 blocked, by the display thresholds (server warnings count as warn).</summary>
    public int Level(int percent, Severity severity = Severity.Normal) => percent >= BlockedAt ? 2 : percent >= WarnFrom || severity >= Severity.Warning ? 1 : 0;
}

public static class LimitSources
{
    public static int? Percent(this LimitSource source, UsageSnapshot s) => source switch
    {
        LimitSource.Higher => s.BlockingPercent,
        LimitSource.Session => s.Limits.FirstOrDefault(l => l.Kind is "session" or "five_hour")?.Percent,
        LimitSource.Week => s.Limits.FirstOrDefault(l => l.Kind is "weekly_all" or "seven_day")?.Percent,
        LimitSource.All => s.Limits.Max(l => (int?)l.Percent),
        _ => null,
    };
}
