using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>Stored as "lastHour", "last24h", "utcDay", "utcWeek", "utcMonth".</summary>
public enum SpendWindow { LastHour, Last24h, UtcDay, UtcWeek, UtcMonth }

public static class SpendWindows
{
    public static string Label(this SpendWindow w) => w switch
    {
        SpendWindow.LastHour => "Last hour",
        SpendWindow.Last24h => "Last 24 hours",
        SpendWindow.UtcDay => "Today (UTC)",
        SpendWindow.UtcWeek => "This week (UTC)",
        SpendWindow.UtcMonth => "This month (UTC)",
        _ => throw new ArgumentOutOfRangeException(nameof(w))
    };

    public static string Phrase(this SpendWindow w) => w switch
    {
        SpendWindow.LastHour => "in the last hour",
        SpendWindow.Last24h => "in the last 24 hours",
        SpendWindow.UtcDay => "today (UTC)",
        SpendWindow.UtcWeek => "this week (UTC)",
        SpendWindow.UtcMonth => "this month (UTC)",
        _ => throw new ArgumentOutOfRangeException(nameof(w))
    };

    public static bool IsRolling(this SpendWindow w) => w is SpendWindow.LastHour or SpendWindow.Last24h;
    /// <summary>
    /// Between two saved amounts, at most this much for the earlier one to say where a rolling window starts. An unchanged amount is saved once
    /// an hour, so a longer gap is one in which the PC slept or the app was closed. A day allows a night.
    /// </summary>
    public static TimeSpan MaxSampleGap(this SpendWindow w) => w == SpendWindow.Last24h ? TimeSpan.FromHours(12) : OpenRouterHistory.FlatGap + TimeSpan.FromMinutes(15);

    public static DateTimeOffset Start(this SpendWindow w, DateTimeOffset now) => w switch
    {
        SpendWindow.LastHour => now.AddHours(-1),
        SpendWindow.Last24h => now.AddDays(-1),
        SpendWindow.UtcDay => OpenRouter.UtcWindowStart("daily", now) ?? now,
        SpendWindow.UtcWeek => OpenRouter.UtcWindowStart("weekly", now) ?? now,
        SpendWindow.UtcMonth => OpenRouter.UtcWindowStart("monthly", now) ?? now,
        _ => throw new ArgumentOutOfRangeException(nameof(w))
    };
}

/// <summary>`T` epoch seconds, `U` all-time usage in dollars.</summary>
public sealed record OpenRouterSample(double T, string Id, double U)
{
    public JsonObject Write() => new() { ["t"] = T, ["id"] = Id, ["u"] = U };
    public static OpenRouterSample? Read(JsonNode? n) =>
        Json.NumberOnly(Json.At(n, "t")) is { } t && Json.Str(n, "id") is { } id &&
        Json.NumberOnly(Json.At(n, "u")) is { } u ? new OpenRouterSample(t, id, u) : null;
}

public sealed class OpenRouterHistory(string path)
{
    public const int KeepDays = 3;
    public static readonly TimeSpan MinGap = TimeSpan.FromSeconds(120), FlatGap = TimeSpan.FromHours(1);
    public string FilePath { get; } = path;
    public void Append(IReadOnlyList<OpenRouterSample> samples)
    {
        if (samples.Count == 0) return;
        JsonLines.Append(FilePath, samples.Where(s => double.IsFinite(s.T) && double.IsFinite(s.U)).Select(s => s.Write()));
    }

    public Seq<OpenRouterSample> Load(DateTimeOffset since)
    {
        var cut = Json.Epoch(since);
        return ReadSamples().Where(s => s.T >= cut).ToSeq();
    }

    public void Prune(DateTimeOffset before)
    {
        var cut = Json.Epoch(before);
        var all = ReadSamples().ToArray();
        var kept = all.Where(s => s.T >= cut).ToArray();
        if (kept.Length < all.Length) JsonLines.Rewrite(FilePath, kept.Select(s => s.Write()));
    }

    private IEnumerable<OpenRouterSample> ReadSamples() =>
        JsonLines.Read(FilePath).Select(OpenRouterSample.Read).OfType<OpenRouterSample>();

    /// <summary>`openRouterSpent`. A gap over `maxGap` around `since`: nobody knows when that money went, so counting starts at the first sample after it.</summary>
    public static (double Usd, bool Partial)? Spent(IReadOnlyList<OpenRouterSample> samples, DateTimeOffset since, double nowUsage, TimeSpan maxGap)
    {
        if (samples.Count == 0) return null;
        var cut = Json.Epoch(since);
        var before = samples.LastOrDefault(s => s.T <= cut);
        if (before is not null)
        {
            var next = samples.FirstOrDefault(s => s.T > cut);
            if ((next?.T ?? cut) - before.T > maxGap.TotalSeconds)
                return next is null || nowUsage < next.U ? (0, next is null) : (nowUsage - next.U, true);
        }
        var baseline = before ?? samples[0];
        return nowUsage < baseline.U ? (0, false) : (nowUsage - baseline.U, before is null);
    }
}

public enum SpendRuleKind { Spend, CapRemaining, Balance }
public enum SpendUnit { Usd, Percent }

/// <summary>Stored as {"allKeys":{}}, {"eachKey":{}} or {"key":{"_0":"id"}}.</summary>
public abstract record SpendScope
{
    public sealed record AllKeys : SpendScope;
    public sealed record EachKey : SpendScope;
    public sealed record Key(string Id) : SpendScope;
    private SpendScope() { }
}

public sealed record SpendRule
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public bool Enabled { get; init; } = true;
    public SpendRuleKind Kind { get; init; } = SpendRuleKind.Spend;
    public SpendScope Scope { get; init; } = new SpendScope.AllKeys();
    public SpendWindow Window { get; init; } = SpendWindow.UtcDay;
    public SpendUnit Unit { get; init; } = SpendUnit.Usd;
    public double Threshold { get; init; } = 10;
    public AlertLevel Level { get; init; } = AlertLevel.Warning;
    public string Summary(Func<string, string> names)
    {
        var who = Scope switch
        {
            SpendScope.AllKeys => "All keys",
            SpendScope.EachKey => "Each key",
            SpendScope.Key key => names(key.Id),
            _ => throw new InvalidOperationException()
        };
        return Kind switch
        {
            SpendRuleKind.Spend => $"{who} · over {OpenRouter.FormatUsd(Threshold)} {Window.Phrase()}",
            SpendRuleKind.CapRemaining => $"{who} · cap below {ThresholdText()} left",
            SpendRuleKind.Balance => $"Balance below {OpenRouter.FormatUsd(Threshold)}",
            _ => throw new ArgumentOutOfRangeException(nameof(Kind))
        };
    }

    internal string ThresholdText() => Unit == SpendUnit.Percent && Kind == SpendRuleKind.CapRemaining
        ? Threshold.ToString("g6", CultureInfo.InvariantCulture) + "%"
        : OpenRouter.FormatUsd(Threshold);

    public JsonObject Write() => new()
    {
        ["id"] = Json.Id(Id),
        ["enabled"] = Enabled,
        ["kind"] = Stored(Kind),
        ["scope"] = Scope switch
        {
            SpendScope.AllKeys => new JsonObject { ["allKeys"] = new JsonObject() },
            SpendScope.EachKey => new JsonObject { ["eachKey"] = new JsonObject() },
            SpendScope.Key key => new JsonObject { ["key"] = new JsonObject { ["_0"] = key.Id } },
            _ => throw new InvalidOperationException()
        },
        ["window"] = Stored(Window),
        ["unit"] = Stored(Unit),
        ["threshold"] = Threshold,
        ["level"] = (int)Level
    };

    /// <summary>null when Swift's decoder would throw.</summary>
    public static SpendRule? Read(JsonNode? n)
    {
        if (n is not JsonObject) return null;

        var idNode = Json.At(n, "id");
        var enabledNode = Json.At(n, "enabled");
        var kindNode = Json.At(n, "kind");
        var scopeNode = Json.At(n, "scope");
        var windowNode = Json.At(n, "window");
        var unitNode = Json.At(n, "unit");
        var thresholdNode = Json.At(n, "threshold");
        var levelNode = Json.At(n, "level");
        var id = Json.Id(idNode);
        var enabled = enabledNode is JsonValue v && v.TryGetValue<bool>(out var b) ? b : (bool?)null;
        var kind = Parse<SpendRuleKind>(kindNode);
        var scope = ReadScope(scopeNode);
        var window = Parse<SpendWindow>(windowNode);
        var unit = Parse<SpendUnit>(unitNode);
        var threshold = Json.NumberOnly(thresholdNode);
        var level = Json.Int(levelNode);
        if ((idNode is not null && id is null) || (enabledNode is not null && enabled is null) ||
            (kindNode is not null && kind is null) || (scopeNode is not null && scope is null) ||
            (windowNode is not null && window is null) || (unitNode is not null && unit is null) ||
            (thresholdNode is not null && threshold is null) || (levelNode is not null && level is not (>= 0 and <= 2)))
            return null;

        return new SpendRule
        {
            Id = id ?? Guid.NewGuid(),
            Enabled = enabled ?? true,
            Kind = kind ?? SpendRuleKind.Spend,
            Scope = scope ?? new SpendScope.AllKeys(),
            Window = window ?? SpendWindow.UtcDay,
            Unit = unit ?? SpendUnit.Usd,
            Threshold = threshold ?? 10,
            Level = level is { } rawLevel ? (AlertLevel)rawLevel : AlertLevel.Warning
        };
    }

    private static string Stored<T>(T value) where T : struct, Enum =>
        JsonNamingPolicy.CamelCase.ConvertName(value.ToString());

    private static T? Parse<T>(JsonNode? node) where T : struct, Enum
    {
        if (Json.Str(node) is not { } raw) return null;
        foreach (var value in Enum.GetValues<T>())
            if (raw == Stored(value)) return value;
        return null;
    }

    private static SpendScope? ReadScope(JsonNode? node)
    {
        if (node is not JsonObject obj) return null;
        var cases = obj.Where(field => field.Key is "allKeys" or "eachKey" or "key").ToArray();
        if (cases.Length != 1 || cases[0].Value is not JsonObject value) return null;
        return cases[0].Key switch
        {
            "allKeys" => new SpendScope.AllKeys(),
            "eachKey" => new SpendScope.EachKey(),
            "key" when Json.Str(value, "_0") is { } id => new SpendScope.Key(id),
            _ => null
        };
    }
}
