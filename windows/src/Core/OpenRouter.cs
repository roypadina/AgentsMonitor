using System.Globalization;
using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>`OpenRouter.swift` without the client: names, money, UTC periods, models and the decoding of answers.</summary>
public static class OpenRouter
{
    public static readonly Guid AlertAccountId = new("0B2E6C1A-7D7A-4C1E-9D1B-5F3A6E8C2A11");
    public const string ManagementSecret = "AgentsMonitor-openrouter-management";
    public static string PastedSecret(Guid id) => $"AgentsMonitor-openrouter-key-{Json.Id(id)}";
    public static string PastedId(Guid id) => $"pasted:{Json.Id(id)}";
    public static Guid? PastedGuid(string id) =>
        id.Length == 43 && id.StartsWith("pasted:", StringComparison.Ordinal) &&
        Guid.TryParseExact(id.AsSpan(7), "D", out var guid) ? guid : null;

    /// <summary>US money whatever the PC's language: "$1,234.50", "-$3.20".</summary>
    public static string Money(double usd, int fractionDigits)
    {
        if (double.IsNaN(usd)) return "NaN";
        if (double.IsPositiveInfinity(usd)) return "+∞";
        if (double.IsNegativeInfinity(usd)) return "-∞";

        var culture = CultureInfo.InvariantCulture;
        var magnitude = Math.Abs(usd);
        var format = "N" + fractionDigits.ToString(culture);
        // Round the shortest decimal representation, as NumberFormatter does for currency.
        var amount = fractionDigits <= 28 && decimal.TryParse(magnitude.ToString("R", culture),
                NumberStyles.Float, culture, out var exact)
            ? decimal.Round(exact, fractionDigits, MidpointRounding.ToEven).ToString(format, culture)
            : magnitude.ToString(format, culture);
        return (double.IsNegative(usd) ? "-$" : "$") + amount;
    }

    public static string FormatUsd(double usd) => Money(usd, 2);
    public static string FormatUsdCompact(double usd) => Math.Abs(usd) >= 99.995 ? Money(usd, 0) : FormatUsd(usd);

    /// <summary>"daily", "weekly" (from Monday), "monthly", in UTC; null for anything else.</summary>
    public static DateTimeOffset? NextUtcReset(string? interval, DateTimeOffset now)
    {
        var start = UtcWindowStart(interval, now);
        return interval switch
        {
            "daily" => start?.AddDays(1),
            "weekly" => start?.AddDays(7),
            "monthly" => start?.AddMonths(1),
            _ => null
        };
    }

    public static DateTimeOffset? UtcWindowStart(string? interval, DateTimeOffset now)
    {
        var day = UtcDayStart(now);
        return interval switch
        {
            "daily" => day,
            "weekly" => day.AddDays(-(((int)day.DayOfWeek + 6) % 7)),
            "monthly" => day.AddDays(1 - day.Day),
            _ => null
        };
    }

    internal static DateTimeOffset UtcDayStart(DateTimeOffset now) => new(now.UtcDateTime.Date);

    /// <summary>One page of the key list; `RawCount` counts the unreadable entries too. All decoders throw <see cref="UsageException"/> (Decode).</summary>
    public static (Seq<OpenRouterKeyUsage> Keys, int RawCount) DecodeKeyPage(ReadOnlySpan<byte> json, DateTimeOffset now)
    {
        var root = Json.Parse(json);
        var items = ObjectArray(root, "data") ?? ObjectArray(root, "keys")
            ?? throw new UsageException(UsageFault.Decode, detail: "keys payload is not a list");
        var keys = new List<OpenRouterKeyUsage>();
        foreach (var item in items)
            if (Json.Str(item, "hash") is { } hash && Json.Str(item, "label") is not null)
                keys.Add(ParseKey(item, hash, now));
        return (keys.ToSeq(), items.Count);
    }

    public static OpenRouterKeyUsage DecodeKey(ReadOnlySpan<byte> json, string id, DateTimeOffset now)
    {
        var item = Json.Obj(Json.Parse(json), "data")
            ?? throw new UsageException(UsageFault.Decode, detail: "key payload is not an object");
        return ParseKey(item, id, now);
    }

    public static OpenRouterBalance DecodeCredits(ReadOnlySpan<byte> json)
    {
        var item = Json.Obj(Json.Parse(json), "data");
        if (Json.Num(item, "total_credits") is not { } total || Json.Num(item, "total_usage") is not { } used)
            throw new UsageException(UsageFault.Decode, detail: "credits payload is not recognised");
        return new OpenRouterBalance(total, used);
    }

    public static OpenRouterKeyActivity DecodeActivity(ReadOnlySpan<byte> json, DateTimeOffset now)
    {
        var items = ObjectArray(Json.Parse(json), "data")
            ?? throw new UsageException(UsageFault.Decode, detail: "activity payload is not a list");
        var byDay = new Dictionary<DateTimeOffset, (double Usd, int Requests)>();
        var byModel = new Dictionary<string, OpenRouterModelUse>(StringComparer.Ordinal);
        foreach (var item in items)
        {
            if (Json.Str(item, "date") is not { } date ||
                !DateTimeOffset.TryParseExact(date.AsSpan(0, Math.Min(date.Length, 10)).Trim(), "yyyy-M-d",
                    CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var day))
                continue;

            var usd = (Json.Num(item, "usage") ?? 0) + (Json.Num(item, "byok_usage_inference") ?? 0);
            var requests = (int)(Json.Num(item, "requests") ?? 0);
            var previous = byDay.GetValueOrDefault(day);
            byDay[day] = (previous.Usd + usd, previous.Requests + requests);
            var model = Json.Str(item, "model") ?? "unknown";
            var old = byModel.GetValueOrDefault(model);
            byModel[model] = new OpenRouterModelUse(model, (old?.Usd ?? 0) + usd, (old?.Requests ?? 0) + requests,
                (old?.PromptTokens ?? 0) + (long)(Json.Num(item, "prompt_tokens") ?? 0),
                (old?.CompletionTokens ?? 0) + (long)(Json.Num(item, "completion_tokens") ?? 0),
                (old?.ReasoningTokens ?? 0) + (long)(Json.Num(item, "reasoning_tokens") ?? 0));
        }

        var today = UtcDayStart(now);
        var days = new List<OpenRouterDaySpend>(30);
        for (var back = 30; back > 0; back--)
        {
            var day = today.AddDays(-back);
            var (usd, requests) = byDay.GetValueOrDefault(day);
            days.Add(new OpenRouterDaySpend(day, usd, requests));
        }
        var models = byModel.Values.OrderByDescending(model => model.Usd).ThenBy(model => model.Model, StringComparer.Ordinal);
        return new OpenRouterKeyActivity(days.ToSeq(), models.ToSeq(), now);
    }

    private static OpenRouterKeyUsage ParseKey(JsonNode? item, string id, DateTimeOffset now)
    {
        var b = Json.Obj(item, "effective_budget");
        var budget = Json.Num(b, "limit_usd") is { } limit && Json.Num(b, "spend_usd") is { } spend &&
            Json.Num(b, "remaining_usd") is { } remaining
            ? new OpenRouterBudget(Json.Str(b, "scope") ?? "", limit, spend, remaining,
                Json.Str(b, "reset_interval"), AnthropicSpend.ParseDate(Json.Str(b, "resets_at")))
            : null;
        var expires = AnthropicSpend.ParseDate(Json.Str(item, "expires_at"));
        return new OpenRouterKeyUsage
        {
            Id = id,
            Name = Json.Str(item, "name"),
            Label = Json.Str(item, "label") ?? "",
            ExpiresAt = expires > now ? expires : null,
            Limit = Json.Num(item, "limit"),
            LimitRemaining = Json.Num(item, "limit_remaining"),
            LimitReset = Json.Str(item, "limit_reset"),
            Usage = Json.Num(item, "usage") ?? 0,
            UsageDaily = Json.Num(item, "usage_daily") ?? 0,
            UsageWeekly = Json.Num(item, "usage_weekly") ?? 0,
            UsageMonthly = Json.Num(item, "usage_monthly") ?? 0,
            Budget = budget
        };
    }

    // A Swift dictionary-array cast succeeds only if every item is an object.
    internal static JsonArray? ObjectArray(JsonNode? root, string key) =>
        Json.Arr(root, key) is { } items && items.All(item => item is JsonObject) ? items : null;
}

public sealed record OpenRouterBudget(string Scope, double LimitUsd, double SpendUsd, double RemainingUsd, string? ResetInterval, DateTimeOffset? ResetsAt);

public sealed record OpenRouterKeyUsage
{
    public required string Id { get; init; }
    public string? Name { get; init; }
    public string Label { get; init; } = "";
    public DateTimeOffset? ExpiresAt { get; init; }
    public double? Limit { get; init; }
    public double? LimitRemaining { get; init; }
    public string? LimitReset { get; init; }
    public double Usage { get; init; }
    public double UsageDaily { get; init; }
    public double UsageWeekly { get; init; }
    public double UsageMonthly { get; init; }
    public OpenRouterBudget? Budget { get; init; }
    public string? Error { get; init; }
    public double? CapTotal => Limit ?? Budget?.LimitUsd;
    public double? CapRemaining => LimitRemaining ?? Budget?.RemainingUsd;
    public int? CapPercent => CapTotal is > 0 and { } total && CapRemaining is { } remaining
        ? Math.Clamp(Json.Rounded((total - remaining) / total * 100), 0, 100) : null;
    public Severity CapSeverity => CapPercent is { } p ? UsageSnapshot.Graded(p) : Severity.Normal;
    public DateTimeOffset? CapResetsAt(DateTimeOffset now) => Budget?.ResetsAt ?? OpenRouter.NextUtcReset(LimitReset, now);
    /// <summary>null for the rolling windows.</summary>
    public double? Spend(SpendWindow w) => w switch
    {
        SpendWindow.UtcDay => UsageDaily,
        SpendWindow.UtcWeek => UsageWeekly,
        SpendWindow.UtcMonth => UsageMonthly,
        _ => null
    };
}

public sealed record OpenRouterBalance(double TotalCredits, double TotalUsage) { public double Usd => TotalCredits - TotalUsage; }

public sealed record OpenRouterSnapshot(Seq<OpenRouterKeyUsage> Keys, OpenRouterBalance? Balance, string? ManagementError, DateTimeOffset FetchedAt)
{
    public double TodayTotal => Keys.Where(k => k.Error is null).Sum(k => k.UsageDaily);
}

public abstract record OpenRouterState
{
    public sealed record Idle : OpenRouterState;
    public sealed record Ok(OpenRouterSnapshot Snapshot) : OpenRouterState;
    public sealed record Stale(OpenRouterSnapshot Snapshot, string Error) : OpenRouterState;
    public sealed record Failed(string Message) : OpenRouterState;
    private OpenRouterState() { }
    /// <summary>The last good numbers, whatever their age.</summary>
    public OpenRouterSnapshot? Numbers => this switch { Ok o => o.Snapshot, Stale s => s.Snapshot, _ => null };
}

public enum KeySource { Managed, Pasted }

public sealed record OpenRouterKeyConfig
{
    public required string Id { get; init; }
    public required KeySource Source { get; init; }
    public string? Nickname { get; init; }
    public Placement Placement { get; init; } = Placement.More;
    public string? LastName { get; init; }
    public string? LastLabel { get; init; }
    public bool Counted { get; init; } = true;
    public string DisplayName => Nickname ?? LastName ?? LastLabel ?? "OpenRouter key";
    public JsonObject Write()
    {
        var result = new JsonObject
        {
            ["id"] = Id,
            ["source"] = Source == KeySource.Managed ? "managed" : "pasted",
            ["placement"] = Placement.Stored(),
            ["counted"] = Counted
        };
        if (Nickname is not null) result["nickname"] = Nickname;
        if (LastName is not null) result["lastName"] = LastName;
        if (LastLabel is not null) result["lastLabel"] = LastLabel;
        return result;
    }

    /// <summary>null when Swift's decoder would throw.</summary>
    public static OpenRouterKeyConfig? Read(JsonNode? n)
    {
        var source = Json.Str(n, "source");
        if (Json.Str(n, "id") is not { } id || source is not ("managed" or "pasted")) return null;
        var placementNode = Json.At(n, "placement");
        var nicknameNode = Json.At(n, "nickname");
        var nameNode = Json.At(n, "lastName");
        var labelNode = Json.At(n, "lastLabel");
        var placement = placementNode is null ? Placement.More : Placements.Parse(Json.Str(placementNode));
        var nickname = Json.Str(nicknameNode);
        var name = Json.Str(nameNode);
        var label = Json.Str(labelNode);
        if (placement is null || (nicknameNode is not null && nickname is null) ||
            (nameNode is not null && name is null) || (labelNode is not null && label is null)) return null;

        return new OpenRouterKeyConfig
        {
            Id = id,
            Source = source == "managed" ? KeySource.Managed : KeySource.Pasted,
            Nickname = nickname,
            Placement = placement.Value,
            LastName = name,
            LastLabel = label,
            Counted = Json.At(n, "counted") is not JsonValue v || !v.TryGetValue<bool>(out var counted) || counted
        };
    }
}

/// <summary>`Day` is UTC midnight.</summary>
public sealed record OpenRouterDaySpend(DateTimeOffset Day, double Usd, int Requests);
public sealed record OpenRouterModelUse(string Model, double Usd, int Requests, long PromptTokens, long CompletionTokens, long ReasoningTokens);

public sealed record OpenRouterKeyActivity(Seq<OpenRouterDaySpend> Days, Seq<OpenRouterModelUse> Models, DateTimeOffset FetchedAt)
{
    public int Requests => Days.Sum(d => d.Requests);
    public double Usd => Days.Sum(d => d.Usd);
    public long PromptTokens => Models.Sum(m => m.PromptTokens);
    public long CompletionTokens => Models.Sum(m => m.CompletionTokens);
    public long ReasoningTokens => Models.Sum(m => m.ReasoningTokens);
}

public abstract record OpenRouterActivityState
{
    public sealed record Loading : OpenRouterActivityState;
    public sealed record Ok(OpenRouterKeyActivity Activity) : OpenRouterActivityState;
    public sealed record Failed(string Message) : OpenRouterActivityState;
    private OpenRouterActivityState() { }
}
