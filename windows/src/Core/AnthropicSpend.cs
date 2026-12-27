using System.Globalization;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace AgentsMonitor;

/// <summary>
/// The pure half of `AnthropicSpend.swift`: result types and every decoder and calculation. Paging and requests are `AnthropicSpendClient`'s.
/// The decoders' own page types (`CostPage`, `UsagePage`, `ModelUsagePage`, `KeyPage`) are declared here too, as in Swift.
/// </summary>
public static partial class AnthropicSpend
{
    public const string AdminSecret = "AgentsMonitor-anthropic-admin";
    public static readonly TimeSpan PollInterval = TimeSpan.FromMinutes(15);

    internal static AnthropicSpendSnapshot Fetch(CostPage probe, IEnumerable<CostPage> costPages,
        IEnumerable<UsagePage> usagePages, IEnumerable<KeyPage> keyPages, DateTimeOffset now,
        IEnumerable<CostPage>? dailyCostPages = null, IEnumerable<ModelUsagePage>? modelUsagePages = null)
    {
        var windowStart = DayStart(now).AddDays(-30);
        var split = Split(probe.RefreshedAt, windowStart, now);
        var actual = new Dictionary<string, double>(StringComparer.Ordinal);
        if (split > windowStart)
        {
            foreach (var (id, usd, _) in costPages.SelectMany(page => page.Rows))
                if (id is not null) actual[id] = actual.GetValueOrDefault(id) + usd;
        }

        var estimated = new Dictionary<string, double>(StringComparer.Ordinal);
        var estimatedByDay = new Dictionary<DateTimeOffset, double>();
        var estimatedByKeyDay = new Dictionary<string, Dictionary<DateTimeOffset, double>>(StringComparer.Ordinal);
        DateTimeOffset? usageThrough = null;
        foreach (var page in usagePages)
        {
            foreach (var (id, usd, start) in page.Rows)
            {
                if (id is null) continue;
                estimated[id] = estimated.GetValueOrDefault(id) + usd;
                if (start is { } time)
                {
                    var day = DayStart(time);
                    estimatedByDay[day] = estimatedByDay.GetValueOrDefault(day) + usd;
                    AddKeyDay(estimatedByKeyDay, id, day, usd);
                }
            }
            usageThrough = page.Through ?? usageThrough;
        }

        var names = new Dictionary<string, (string Name, string? Hint, bool Active)>(StringComparer.Ordinal);
        foreach (var (id, name, hint, active) in keyPages.SelectMany(page => page.Keys))
            names[id] = (name, hint, active);

        Dictionary<string, Dictionary<DateTimeOffset, double>>? actualByKeyDay = null;
        if (split == windowStart)
            actualByKeyDay = new(StringComparer.Ordinal);
        else if (dailyCostPages is not null)
        {
            // The graph cost report is best-effort, so a bad day bucket leaves the totals intact.
            try { actualByKeyDay = DailyCost(dailyCostPages); }
            catch (UsageException ex) when (ex.Fault == UsageFault.Decode) { }
        }

        Seq<AnthropicDaySpend> daily = [];
        if (actualByKeyDay is not null)
        {
            var actualByDay = new Dictionary<DateTimeOffset, double>();
            foreach (var (day, usd) in actualByKeyDay.Values.SelectMany(days => days))
                actualByDay[day] = actualByDay.GetValueOrDefault(day) + usd;
            daily = Daily(actualByDay, estimatedByDay, windowStart, now);
        }

        var models = modelUsagePages is null ? null : ModelUse(modelUsagePages);
        return Snapshot(actual, names, split, now, estimated, usageThrough, daily,
            actualByKeyDay, estimatedByKeyDay, windowStart, models);
    }

    internal static Dictionary<string, Dictionary<DateTimeOffset, double>> DailyCost(IEnumerable<CostPage> pages)
    {
        var byKeyDay = new Dictionary<string, Dictionary<DateTimeOffset, double>>(StringComparer.Ordinal);
        foreach (var (id, usd, start) in pages.SelectMany(page => page.Rows))
        {
            if (id is null) continue;
            if (start is not { } time)
                throw new UsageException(UsageFault.Decode, detail: "cost report: day bucket without starting_at");
            AddKeyDay(byKeyDay, id, DayStart(time), usd);
        }
        return byKeyDay;
    }

    private static void AddKeyDay(Dictionary<string, Dictionary<DateTimeOffset, double>> byKeyDay,
        string id, DateTimeOffset day, double usd)
    {
        if (!byKeyDay.TryGetValue(id, out var days)) byKeyDay[id] = days = [];
        days[day] = days.GetValueOrDefault(day) + usd;
    }

    internal static Dictionary<string, Seq<AnthropicModelUse>> ModelUse(IEnumerable<ModelUsagePage> pages)
    {
        var sums = new Dictionary<string, Dictionary<string, AnthropicModelUse>>(StringComparer.Ordinal);
        foreach (var (id, model, tokens, usd) in pages.SelectMany(page => page.Rows))
        {
            if (id is null) continue;
            if (!sums.TryGetValue(id, out var models)) sums[id] = models = new(StringComparer.Ordinal);
            var old = models.GetValueOrDefault(model);
            models[model] = new AnthropicModelUse(model, (old?.Usd ?? 0) + usd,
                (old?.InputTokens ?? 0) + tokens.Input, (old?.OutputTokens ?? 0) + tokens.Output,
                (old?.CacheReadTokens ?? 0) + tokens.CacheRead, (old?.CacheWriteTokens ?? 0) + tokens.CacheWrite5m + tokens.CacheWrite1h);
        }
        return sums.ToDictionary(pair => pair.Key, pair => pair.Value.Values.OrderByDescending(model => model.Usd)
            .ThenBy(model => model.Model, StringComparer.Ordinal).ToSeq(), StringComparer.Ordinal);
    }

    internal static Seq<AnthropicDaySpend> Daily(IReadOnlyDictionary<DateTimeOffset, double>? actual,
        IReadOnlyDictionary<DateTimeOffset, double>? estimated, DateTimeOffset windowStart, DateTimeOffset now)
    {
        var days = new List<AnthropicDaySpend>();
        var today = DayStart(now);
        for (var day = windowStart; day <= today; day = day.AddDays(1))
            days.Add(new AnthropicDaySpend(day, actual?.GetValueOrDefault(day) ?? 0, estimated?.GetValueOrDefault(day) ?? 0));
        return days.ToSeq();
    }

    internal static DateTimeOffset Split(DateTimeOffset? refreshedAt, DateTimeOffset windowStart, DateTimeOffset now)
    {
        if (refreshedAt is not { } refreshed) return windowStart;
        var earlier = refreshed < now ? refreshed : now;
        var hour = new DateTimeOffset(earlier.UtcTicks - (earlier.UtcTicks % TimeSpan.TicksPerHour), TimeSpan.Zero);
        var yesterday = DayStart(now).AddDays(-1);
        var split = hour < yesterday ? hour : yesterday;
        return split > windowStart ? split : windowStart;
    }

    internal static AnthropicSpendSnapshot Snapshot(IReadOnlyDictionary<string, double> actual,
        IReadOnlyDictionary<string, (string Name, string? Hint, bool Active)> names,
        DateTimeOffset costThrough, DateTimeOffset now, IReadOnlyDictionary<string, double>? estimated = null,
        DateTimeOffset? usageThrough = null, Seq<AnthropicDaySpend>? daily = null,
        IReadOnlyDictionary<string, Dictionary<DateTimeOffset, double>>? keyActualByDay = null,
        IReadOnlyDictionary<string, Dictionary<DateTimeOffset, double>>? keyEstimatedByDay = null,
        DateTimeOffset? windowStart = null, IReadOnlyDictionary<string, Seq<AnthropicModelUse>>? models = null)
    {
        var ids = new HashSet<string>(actual.Keys, StringComparer.Ordinal);
        if (estimated is not null) ids.UnionWith(estimated.Keys);
        ids.UnionWith(names.Where(pair => pair.Value.Active).Select(pair => pair.Key));
        var keys = new List<AnthropicKeySpend>();
        foreach (var id in ids)
        {
            var info = names.GetValueOrDefault(id);
            var series = keyActualByDay is not null && windowStart is { } start
                ? Daily(keyActualByDay.GetValueOrDefault(id), keyEstimatedByDay?.GetValueOrDefault(id), start, now)
                : [];
            keys.Add(new AnthropicKeySpend(id, info.Name ?? id, info.Hint,
                actual.GetValueOrDefault(id), estimated?.GetValueOrDefault(id) ?? 0, info.Active,
                series, models?.GetValueOrDefault(id) ?? []));
        }
        return new AnthropicSpendSnapshot(keys.OrderByDescending(key => key.TotalUsd)
            .ThenBy(key => key.Name, StringComparer.Ordinal).ToSeq(), costThrough, usageThrough, now, daily ?? []);
    }

    internal sealed record CostPage(Seq<(string? Id, double Usd, DateTimeOffset? Start)> Rows,
        bool HasMore, string? NextPage, DateTimeOffset? RefreshedAt);

    internal sealed record UsagePage(Seq<(string? Id, double Usd, DateTimeOffset? Start)> Rows,
        bool HasMore, string? NextPage, DateTimeOffset? Through);

    internal static UsagePage DecodeUsage(ReadOnlySpan<byte> json)
    {
        var root = DecodeObject(json, "usage: not an object");
        var rows = new List<(string? Id, double Usd, DateTimeOffset? Start)>();
        DateTimeOffset? through = null;
        foreach (var bucket in OpenRouter.ObjectArray(root, "data") ?? [])
        {
            if (OpenRouter.ObjectArray(bucket, "results") is not { Count: > 0 } results) continue;
            var start = ParseDate(Json.Str(bucket, "starting_at"));
            if (ParseDate(Json.Str(bucket, "ending_at")) is { } end && (through is null || end > through))
                through = end;
            foreach (var row in results)
                rows.Add((Json.Str(row, "api_key_id"), UsageRow(row).Usd, start));
        }
        return new UsagePage(rows.ToSeq(), Json.Bool(root, "has_more") ?? false, Json.Str(root, "next_page"), through);
    }

    private static (AnthropicPricing.Tokens Tokens, string Model, double Usd) UsageRow(JsonNode? row)
    {
        var cache = Json.Obj(row, "cache_creation");
        var tokens = new AnthropicPricing.Tokens(Json.Num(row, "uncached_input_tokens") ?? 0,
            Json.Num(row, "output_tokens") ?? 0, Json.Num(row, "cache_read_input_tokens") ?? 0,
            Json.Num(cache, "ephemeral_5m_input_tokens") ?? 0, Json.Num(cache, "ephemeral_1h_input_tokens") ?? 0);
        var model = Json.Str(row, "model") ?? "";
        return (tokens, model, AnthropicPricing.Usd(tokens, model, Json.Str(row, "speed") == "fast"));
    }

    internal sealed record ModelUsagePage(Seq<(string? Id, string Model, AnthropicPricing.Tokens Tokens, double Usd)> Rows,
        bool HasMore, string? NextPage);

    internal static ModelUsagePage DecodeModelUsage(ReadOnlySpan<byte> json)
    {
        var root = DecodeObject(json, "usage: not an object");
        var rows = new List<(string? Id, string Model, AnthropicPricing.Tokens Tokens, double Usd)>();
        foreach (var bucket in OpenRouter.ObjectArray(root, "data") ?? [])
        {
            foreach (var row in OpenRouter.ObjectArray(bucket, "results") ?? [])
            {
                var (tokens, model, usd) = UsageRow(row);
                rows.Add((Json.Str(row, "api_key_id"), model, tokens, usd));
            }
        }
        return new ModelUsagePage(rows.ToSeq(), Json.Bool(root, "has_more") ?? false, Json.Str(root, "next_page"));
    }

    internal sealed record KeyPage(Seq<(string Id, string Name, string? Hint, bool Active)> Keys, bool HasMore, string? LastId);

    internal static CostPage DecodeCost(ReadOnlySpan<byte> json)
    {
        var root = DecodeObject(json, "cost: not an object");
        var rows = new List<(string? Id, double Usd, DateTimeOffset? Start)>();
        foreach (var row in OpenRouter.ObjectArray(root, "data") ?? [])
        {
            var amount = Json.At(Json.Obj(row, "cost"), "amount");
            const NumberStyles style = NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint | NumberStyles.AllowExponent;
            var cents = double.TryParse(Json.Str(amount), style, CultureInfo.InvariantCulture, out var number)
                ? number : Json.Num(amount);
            if (cents is not { } value) continue;
            rows.Add((Json.Str(Json.Obj(row, "group"), "api_key_id"), value / 100, ParseDate(Json.Str(row, "starting_at"))));
        }
        return new CostPage(rows.ToSeq(), Json.Bool(root, "has_more") ?? false, Json.Str(root, "next_page"),
            ParseDate(Json.Str(root, "data_refreshed_at")));
    }

    internal static KeyPage DecodeKeys(ReadOnlySpan<byte> json)
    {
        var root = DecodeObject(json, "api_keys: not an object");
        var keys = new List<(string Id, string Name, string? Hint, bool Active)>();
        foreach (var key in OpenRouter.ObjectArray(root, "data") ?? [])
            if (Json.Str(key, "id") is { } id)
                keys.Add((id, Json.Str(key, "name") ?? id, Json.Str(key, "partial_key_hint"), Json.Str(key, "status") == "active"));
        return new KeyPage(keys.ToSeq(), Json.Bool(root, "has_more") ?? false, Json.Str(root, "last_id"));
    }

    private static JsonObject DecodeObject(ReadOnlySpan<byte> json, string detail) =>
        Json.Obj(Json.Parse(json)) ?? throw new UsageException(UsageFault.Decode, detail: detail);

    internal static DateTimeOffset DayStart(DateTimeOffset now) => OpenRouter.UtcDayStart(now);

    internal static string Iso(DateTimeOffset date) =>
        date.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);

    internal static DateTimeOffset? ParseDate(string? text)
    {
        if (text is null) return null;
        var match = IsoPattern().Match(text);
        if (!match.Success) return null;
        // Foundation keeps only the first three fractional digits, even when the API sends more.
        var value = match.Groups[1].Value + match.Groups[2].Value + match.Groups[3].Value;
        return DateTimeOffset.TryParse(value, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal, out var date)
            ? date : null;
    }

    [GeneratedRegex(@"\A([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?:(\.[0-9]{1,3})[0-9]*)?([Zz]|[+-][0-9]{2}(?::?[0-9]{2})?)")]
    private static partial Regex IsoPattern();
}

public sealed record AnthropicDaySpend(DateTimeOffset Day, double ActualUsd, double EstimatedUsd) { public double TotalUsd => ActualUsd + EstimatedUsd; }

public sealed record AnthropicModelUse(string Model, double Usd, double InputTokens, double OutputTokens, double CacheReadTokens, double CacheWriteTokens)
{
    public double TotalTokens => InputTokens + OutputTokens + CacheReadTokens + CacheWriteTokens;
}

public sealed record AnthropicKeySpend(string Id, string Name, string? Hint, double ActualUsd, double EstimatedUsd, bool Active,
    Seq<AnthropicDaySpend> Daily, Seq<AnthropicModelUse> Models)
{
    public double TotalUsd => ActualUsd + EstimatedUsd;
    public double? Spend(SpendWindow w, DateTimeOffset now)
    {
        if (w.IsRolling() || Daily.Count == 0) return null;
        var start = w.Start(now);
        return Daily.Where(day => day.Day >= start && day.Day <= now).Sum(day => day.TotalUsd);
    }
}

public sealed record AnthropicSpendSnapshot(Seq<AnthropicKeySpend> Keys, DateTimeOffset CostThrough, DateTimeOffset? UsageThrough, DateTimeOffset FetchedAt, Seq<AnthropicDaySpend> Daily);

public abstract record AnthropicSpendState
{
    /// <summary>No Admin key stored.</summary>
    public sealed record Off : AnthropicSpendState;
    public sealed record Loading : AnthropicSpendState;
    public sealed record Ok(AnthropicSpendSnapshot Snapshot) : AnthropicSpendState;
    public sealed record Failed(string Message, AnthropicSpendSnapshot? Last) : AnthropicSpendState;
    private AnthropicSpendState() { }
}
