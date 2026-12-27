using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>Stored as "or", "an".</summary>
public enum KeyProvider { OpenRouter, Anthropic }

/// <summary>One key of either provider. Text form "or:…" or "an:…"; the id may hold ":" itself.</summary>
public readonly record struct KeyRef(KeyProvider Provider, string Id)
{
    public override string ToString() => (Provider == KeyProvider.OpenRouter ? "or:" : "an:") + Id;

    public static KeyRef? Parse(string? s)
    {
        if (s is null) return null;
        var colon = s.IndexOf(':');
        if (colon < 0 || colon == s.Length - 1) return null;
        return s[..colon] switch
        {
            "or" => new KeyRef(KeyProvider.OpenRouter, s[(colon + 1)..]),
            "an" => new KeyRef(KeyProvider.Anthropic, s[(colon + 1)..]),
            _ => null
        };
    }
}

/// <summary>Anthropic per-key settings; only non-default entries are stored. MenuBar is kept as Popover.</summary>
public sealed record KeyPrefs
{
    private readonly Placement placement = Placement.More;
    public Placement Placement { get => placement; init => placement = value == Placement.MenuBar ? Placement.Popover : value; }
    public bool Counted { get; init; } = true;
    public JsonObject Write() => new() { ["placement"] = Placement.Stored(), ["counted"] = Counted };

    public static KeyPrefs? Read(JsonNode? n)
    {
        if (n is not JsonObject) return null;
        return new KeyPrefs
        {
            Placement = Json.Str(n, "placement") is { } raw ? Placements.Parse(raw) ?? Placement.More : Placement.More,
            Counted = Json.At(n, "counted") is not JsonValue v || !v.TryGetValue<bool>(out var counted) || counted
        };
    }
}

public sealed record SpendGroup
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public required string Name { get; init; }
    public Seq<KeyRef> Members { get; init; } = [];
    public bool ShowsWhenCollapsed { get; init; } = true;
    public JsonObject Write()
    {
        var members = new JsonArray();
        foreach (var member in Members) members.Add(member.ToString());
        return new JsonObject
        {
            ["id"] = Json.Id(Id),
            ["name"] = Name,
            ["members"] = members,
            ["showsWhenCollapsed"] = ShowsWhenCollapsed
        };
    }

    public static SpendGroup? Read(JsonNode? n)
    {
        if (n is not JsonObject) return null;
        var members = Json.Arr(n, "members");
        var raw = members?.Select(Json.Str).ToArray();
        return new SpendGroup
        {
            Id = Json.Id(Json.At(n, "id")) ?? Guid.NewGuid(),
            Name = Json.Str(n, "name") ?? "Total",
            Members = raw is not null && raw.All(s => s is not null)
                ? raw.Select(KeyRef.Parse).OfType<KeyRef>().ToSeq() : [],
            ShowsWhenCollapsed = Json.At(n, "showsWhenCollapsed") is not JsonValue v ||
                !v.TryGetValue<bool>(out var shows) || shows
        };
    }
}

/// <summary>Stored as "last30Days", "calendar".</summary>
public enum AnthropicPeriod { Last30Days, Calendar }

public sealed record KeyLine(KeyRef Ref, string Name, Placement Placement, bool Counted, double? Today, double? Week, double? Month, bool Stale = false)
{
    public bool IsRead => Today is not null && Week is not null && Month is not null;
}

/// <summary>What a provider can give right now.</summary>
public enum ProviderData { Off, NotLoaded, Ok, OkStale }

public sealed record SpendSources(ProviderData OpenRouter, ProviderData Anthropic)
{
    public ProviderData this[KeyProvider p] => p == KeyProvider.OpenRouter ? OpenRouter : Anthropic;
}

public sealed record SpendTotal
{
    public double Today { get; init; }
    public double Week { get; init; }
    public double Month { get; init; }
    public int Keys { get; init; }
    public int Unread { get; init; }
    public int Loading { get; init; }
    public int Missing { get; init; }
    public int Off { get; init; }
    public int Hidden { get; init; }
    public bool Stale { get; init; }
    public bool IsPartial => Unread > 0 || Stale;
    public bool IsWaiting => Keys == 0 && Unread > 0 && Unread == Loading;
}

/// <summary>`SpendTotals`, `KeyVisibility` and `KeyPrefsMigration` of `KeyTotals.swift`. The store half is `AppStore`'s.</summary>
public static class SpendTotals
{
    public static Seq<KeyLine> Lines(IReadOnlyList<OpenRouterKeyConfig> openRouter, OpenRouterState state,
        AnthropicSpendState anthropic, IReadOnlyDictionary<string, KeyPrefs> prefs)
    {
        var lines = new List<KeyLine>();
        if (state.Numbers is { } orSnapshot)
        {
            var usages = new Dictionary<string, OpenRouterKeyUsage>(StringComparer.Ordinal);
            foreach (var key in orSnapshot.Keys) usages.TryAdd(key.Id, key);
            foreach (var config in openRouter)
            {
                var usage = usages.GetValueOrDefault(config.Id);
                if (usage?.Error is not null) usage = null;
                lines.Add(new KeyLine(new KeyRef(KeyProvider.OpenRouter, config.Id), config.DisplayName,
                    config.Placement, config.Counted, usage?.UsageDaily, usage?.UsageWeekly, usage?.UsageMonthly,
                    state is OpenRouterState.Stale));
            }
        }

        var anSnapshot = anthropic switch
        {
            AnthropicSpendState.Ok ok => ok.Snapshot,
            AnthropicSpendState.Failed failed => failed.Last,
            _ => null
        };
        if (anSnapshot is not null)
        {
            var now = anSnapshot.FetchedAt;
            foreach (var key in anSnapshot.Keys)
            {
                var pref = prefs.GetValueOrDefault(key.Id) ?? new KeyPrefs();
                lines.Add(new KeyLine(new KeyRef(KeyProvider.Anthropic, key.Id), key.Name, pref.Placement, pref.Counted,
                    key.Spend(SpendWindow.UtcDay, now), key.Spend(SpendWindow.UtcWeek, now),
                    key.Spend(SpendWindow.UtcMonth, now), anthropic is AnthropicSpendState.Failed));
            }
        }
        return lines.ToSeq();
    }

    public static SpendSources Sources(OpenRouterState openRouter, bool configured, AnthropicSpendState anthropic)
    {
        var orSource = !configured ? ProviderData.Off : openRouter switch
        {
            OpenRouterState.Ok => ProviderData.Ok,
            OpenRouterState.Stale => ProviderData.OkStale,
            _ => ProviderData.NotLoaded
        };
        var anSource = anthropic switch
        {
            AnthropicSpendState.Off => ProviderData.Off,
            AnthropicSpendState.Ok => ProviderData.Ok,
            AnthropicSpendState.Failed { Last: not null } => ProviderData.OkStale,
            _ => ProviderData.NotLoaded
        };
        return new SpendSources(orSource, anSource);
    }

    public static SpendTotal Main(IReadOnlyList<KeyLine> lines, SpendSources sources)
    {
        var total = new SpendTotal();
        foreach (var line in lines)
            if (line.Counted) total = Add(total, line);

        foreach (var provider in Enum.GetValues<KeyProvider>())
            if (sources[provider] == ProviderData.NotLoaded)
                total = total with { Unread = total.Unread + 1, Loading = total.Loading + 1 };
        return total;
    }

    public static SpendTotal Group(SpendGroup group, IReadOnlyList<KeyLine> lines, SpendSources sources)
    {
        var byRef = new Dictionary<KeyRef, KeyLine>();
        foreach (var line in lines) byRef.TryAdd(line.Ref, line);
        var total = new SpendTotal();
        foreach (var member in group.Members)
        {
            total = byRef.TryGetValue(member, out var line) ? Add(total, line) : sources[member.Provider] switch
            {
                ProviderData.Off => total with { Off = total.Off + 1 },
                ProviderData.NotLoaded => total with { Unread = total.Unread + 1, Loading = total.Loading + 1 },
                _ => total with { Missing = total.Missing + 1 }
            };
        }
        return total;
    }

    private static SpendTotal Add(SpendTotal total, KeyLine line)
    {
        if (line.Today is not { } today || line.Week is not { } week || line.Month is not { } month)
            return total with { Unread = total.Unread + 1 };
        return total with
        {
            Today = total.Today + today,
            Week = total.Week + week,
            Month = total.Month + month,
            Keys = total.Keys + 1,
            Hidden = total.Hidden + (line.Placement == Placement.Hidden ? 1 : 0),
            Stale = total.Stale || line.Stale
        };
    }

    public static (Seq<KeyLine> Rows, int HiddenCount, double HiddenMonth) Breakdown(SpendGroup group, IReadOnlyList<KeyLine> lines)
    {
        var members = group.Members.ToHashSet();
        var mine = lines.Where(line => members.Contains(line.Ref)).ToArray();
        var hidden = mine.Where(line => line.Placement == Placement.Hidden).ToArray();
        var rows = mine.Where(line => line.Placement != Placement.Hidden).OrderByDescending(line => line.Month ?? -1);
        return (rows.ToSeq(), hidden.Length, hidden.Sum(line => line.Month ?? 0));
    }

    public static Seq<AnthropicDaySpend> CountedDaily(IReadOnlyList<AnthropicKeySpend> keys, IReadOnlyDictionary<string, KeyPrefs> prefs)
    {
        var counted = keys.Where(key => prefs.GetValueOrDefault(key.Id)?.Counted ?? true).ToArray();
        if (counted.Any(key => key.Daily.Count == 0)) return [];
        var byDay = new Dictionary<DateTimeOffset, (double Actual, double Estimated)>();
        foreach (var day in counted.SelectMany(key => key.Daily))
        {
            var previous = byDay.GetValueOrDefault(day.Day);
            byDay[day.Day] = (previous.Actual + day.ActualUsd, previous.Estimated + day.EstimatedUsd);
        }
        return byDay.OrderBy(pair => pair.Key)
            .Select(pair => new AnthropicDaySpend(pair.Key, pair.Value.Actual, pair.Value.Estimated)).ToSeq();
    }

    /// <summary>`KeyVisibility.rows`.</summary>
    public static (Seq<KeyLine> Shown, int More, int Hidden) Visible(IReadOnlyList<KeyLine> lines, bool collapsed)
    {
        var visible = lines.Where(line => line.Placement.ShowsOnMore()).ToSeq();
        var shown = collapsed ? visible.Where(line => line.Placement.ShowsInPopover()).ToSeq() : visible;
        return (shown, visible.Count - shown.Count, lines.Count - visible.Count);
    }

    public static IReadOnlyDictionary<string, KeyPrefs> FromPins(string raw) =>
        raw.Split(' ', StringSplitOptions.RemoveEmptyEntries).Distinct(StringComparer.Ordinal)
            .ToDictionary(id => id, _ => new KeyPrefs { Placement = Placement.Popover }, StringComparer.Ordinal);
}
