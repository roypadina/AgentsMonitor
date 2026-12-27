#if DEBUG
using System.Collections.Immutable;
using System.IO;
using System.Text.Json.Nodes;

namespace AgentsMonitor.App;

/// <summary>A made-up state of the app: its store and shell, and what is open in the panel. Dispose it after the picture.</summary>
internal sealed record Scene(AppStore Store, Shell Shell, PanelState State) : IDisposable
{
    public void Dispose() => Shell.Backend.Dispose();
}

/// <summary>For tests and pictures: the scenes of `vectors/scenes.json` (format: `scenes.md` beside it), which the Mac's pictures are drawn from too.</summary>
internal static class Scenes
{
    /// <summary>The time in every scene. It stands still.</summary>
    public static readonly DateTimeOffset Now = new(2026, 12, 27, 21, 44, 0, TimeSpan.Zero);

    private static readonly Lazy<JsonNode> File = new(() => Json.Parse(System.IO.File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "vectors", "scenes.json")))
        ?? throw new InvalidDataException("vectors/scenes.json is not JSON."));

    /// <summary>Call it on a window's thread. Nothing is polled, read from the disk or sent; null is a new app without accounts.</summary>
    public static Scene Load(string? name = null)
    {
        var d = name is null ? [] : Resolve(name);
        var home = AppHome.Test(Path.Combine(Path.GetTempPath(), "agents-monitor-scene"));
        var clock = new StillClock();
        // Port 9 of this computer: a request a screen makes by itself fails at once.
        var backend = new Backend(home, Endpoints.Test(home, new("http://127.0.0.1:9/")), new NoSecrets(), new Questions(), clock, new(home));
        Fill(backend.Store, d);
        return new(backend.Store, new Shell(backend, new Log(home)), Opened(Json.Obj(d, "ui")));
    }

    /// <summary>One of the made-up alerts: "warning", "critical", "money", "plain", "openai".</summary>
    public static Alert Alert(string name)
    {
        var a = Json.Obj(Json.Obj(File.Value, "alerts"), name) ?? throw new ArgumentException($"No alert {name}.");
        var gauge = Json.Obj(a, "gauge");
        return new(Guid.NewGuid(), Text(a, "accountName"), Text(a, "key"), Text(a, "title"), Text(a, "body"),
            Text(a, "level") == "critical" ? AlertLevel.Critical : AlertLevel.Warning,
            gauge is null ? null : new(Json.Int(gauge, "percent")!.Value, Json.Int(gauge, "threshold"), At(gauge, "resetsIn"), Json.Str(gauge, "value"), Json.Str(gauge, "limit"), Json.Str(gauge, "note")));
    }

    /// <summary>A scene over its `base`: a field replaces the base's, but states, history, ui and settings merge key by key.</summary>
    private static JsonObject Resolve(string name)
    {
        var own = Json.Obj(Json.Obj(File.Value, "scenes"), name)?.DeepClone().AsObject() ?? throw new ArgumentException($"No scene {name}.");
        if (Json.Str(own, "base") is not { } below) return own;
        own.Remove("base");
        var all = Resolve(below);
        foreach (var (key, value) in own)
        {
            if (key is "states" or "history" or "ui" or "settings" && value is JsonObject add && all[key] is JsonObject old)
                foreach (var (k, v) in add) old[k] = v?.DeepClone();
            else all[key] = value?.DeepClone();
        }
        return all;
    }

    private static void Fill(AppStore store, JsonObject d)
    {
        // The store's own setters are private: only it changes these in the app.
        void Set(string property, object? value) => typeof(AppStore).GetProperty(property)!.SetValue(store, value);

        store.Settings = d["settings"] is { } settings ? Read(settings, Settings.Read) : new();
        var accounts = List(d, "accounts", Account.Read);
        var states = accounts.ToImmutableDictionary(a => a.Id, a => Json.Obj(Json.Obj(d, "states"), Json.Id(a.Id)) is { } s ? State(s) : new AccountState.Idle());
        Set(nameof(AppStore.Accounts), accounts);
        Set(nameof(AppStore.States), states);
        Set(nameof(AppStore.AccountEmails), accounts.Select(a => (a.Id, Email: Json.Str(Json.Obj(d, "emails"), Json.Id(a.Id)))).Where(e => e.Email is not null)
            .ToImmutableDictionary(e => e.Id, e => e.Email!));
        Set(nameof(AppStore.History), accounts.Select(a => (a.Id, Recipe: Json.Obj(Json.Obj(d, "history"), Json.Id(a.Id)), states[a.Id].Numbers))
            .Where(h => h.Recipe is not null && h.Numbers is not null).ToImmutableDictionary(h => h.Id, h => Samples(h.Id, h.Numbers!, h.Recipe!)));

        var router = Json.Obj(d, "openRouter");
        Set(nameof(AppStore.OpenRouterKeys), List(router, "keys", OpenRouterKeyConfig.Read));
        Set(nameof(AppStore.OpenRouterState), Json.Obj(router, "state") is { } state ? Router(state) : new OpenRouterState.Idle());
        Set(nameof(AppStore.OpenRouterActivity), (Json.Obj(router, "activity") ?? []).ToImmutableDictionary(p => p.Key, p => Activity(p.Value!)));
        Set(nameof(AppStore.AnthropicSpend), Json.Obj(d, "anthropic") is { } spend ? Anthropic(spend) : new AnthropicSpendState.Off());
        Set(nameof(AppStore.AnthropicKeyPrefs), (Json.Obj(d, "anthropicKeyPrefs") ?? []).ToImmutableDictionary(p => p.Key, p => Read(p.Value, KeyPrefs.Read)));
        store.AnthropicPeriod = Json.Str(d, "anthropicPeriod") == "calendar" ? AnthropicPeriod.Calendar : AnthropicPeriod.Last30Days;
        store.SpendRules = List(d, "spendRules", SpendRule.Read);
        Set(nameof(AppStore.SpendGroups), List(d, "spendGroups", SpendGroup.Read));
        Set(nameof(AppStore.LastRefresh), At(d, "lastRefreshIn"));
        Set(nameof(AppStore.IsRefreshing), Json.Bool(d, "refreshing") == true);
    }

    private static PanelState Opened(JsonObject? ui)
    {
        ImmutableHashSet<string> Texts(string key) => [.. (Json.Arr(ui, key) ?? []).Select(Json.Str).OfType<string>()];
        PanelSection? Open(string key, PanelSection section) => Json.Bool(Json.Obj(ui, "collapsed"), key) == false ? section : null;
        return new()
        {
            Expanded = [.. Texts("expanded").Select(Guid.Parse)],
            OpenKeys = Texts("openKeys"),
            OpenSections = [.. new[] { Open("totals", PanelSection.Totals), Open("openRouter", PanelSection.OpenRouter), Open("anthropic", PanelSection.Anthropic) }.OfType<PanelSection>()],
            Span = Json.Str(ui, "span") is { } span ? Enum.Parse<GraphSpan>(span) : GraphSpan.Day,
        };
    }

    // Accounts

    private static AccountState State(JsonObject d) => Text(d, "state") switch
    {
        "idle" => new AccountState.Idle(),
        "ok" => new AccountState.Ok(Snapshot(d["snapshot"]!)),
        "stale" => new AccountState.Stale(Snapshot(d["snapshot"]!), Text(d, "error")),
        "notLoggedIn" => new AccountState.NotLoggedIn(),
        "denied" => new AccountState.Denied(),
        "needsReauth" => new AccountState.NeedsReauth(),
        "needsSignIn" => new AccountState.NeedsSignIn(),
        "rateLimited" => new AccountState.RateLimited(At(d, "untilIn")!.Value),
        "failed" => new AccountState.Failed(Text(d, "message")),
        var other => throw new InvalidDataException($"Unknown state {other}."),
    };

    private static UsageSnapshot Snapshot(JsonNode d)
    {
        var limits = Json.Arr(d, "limits")!.Select(l => new LimitInfo(Text(l, "kind"), Json.Int(l, "percent")!.Value, Severe(l), At(l, "resetsIn"), Json.Str(l, "model"),
            window: Json.Num(l, "windowLength") is { } window ? TimeSpan.FromSeconds(window) : null));
        var spend = Json.Obj(d, "spend") is { } s
            ? new SpendInfo((long)Number(s, "usedMinor"), (long?)Json.Num(s, "limitMinor"), Json.Int(s, "exponent")!.Value, Text(s, "currency"), Json.Int(s, "percent")!.Value, Severe(s), Json.Bool(s, "enabled") == true)
            : null;
        return new(limits, spend, At(d, "fetchedIn") ?? Now)
        {
            Resets = (Json.Arr(d, "resets") ?? []).Select(r => new LimitReset(Text(r, "id"), Text(r, "label"), Json.Int(r, "left")!.Value, At(r, "expiresIn"), Json.Bool(r, "usableNow") == true)).ToSeq(),
            Plan = Json.Str(d, "plan"), CreditsLeft = Json.Str(d, "creditsLeft"),
            Notes = (Json.Arr(d, "notes") ?? []).Select(n => Json.Str(n)!).ToSeq(),
        };
    }

    private static Severity Severe(JsonNode? n) => Json.Str(n, "severity") is { } s ? Names.Parse<Severity>(s)!.Value : Severity.Normal;

    private static Seq<UsageSample> Samples(Guid id, UsageSnapshot s, JsonObject recipe)
    {
        var days = Json.Int(recipe, "days")!.Value;
        var step = Number(recipe, "stepSeconds");
        int[] weights = [2, 1, 5, 3, 1, 4, 2];
        long Weight(int from) => Enumerable.Range(from, days - from).Sum(k => (long)weights[k % 7]);
        return Enumerable.Range(0, (int)(days * 86400 / step) + 1).Reverse().Select(i =>
        {
            var age = i * step;
            var limits = s.Limits.Select(l =>
            {
                var percent = l.Percent;
                if (l.ResetsAt is { } reset && l.WindowLength > TimeSpan.Zero)
                {
                    double window = l.WindowLength.TotalSeconds, elapsed = window - (reset - Now).TotalSeconds, x = (elapsed - age) % window;
                    percent = (int)(l.Percent * Math.Min((x < 0 ? x + window : x) / Math.Max(elapsed, 1), 1));
                }
                return new LimitInfo(l.Kind, percent, model: l.Model, window: l.WindowLength);
            });
            var spend = s.Spend is { } p
                ? new SpendInfo(p.UsedMinor * Weight(Math.Min((int)(age / 86400), days)) / Weight(0), p.LimitMinor, p.Exponent, p.Currency, 0, Severity.Normal, true)
                : null;
            var at = Now.AddSeconds(-age);
            return UsageSample.From(id, new(limits, spend, at), at);
        }).ToSeq();
    }

    // Keys

    private static OpenRouterState Router(JsonObject d)
    {
        var snapshot = new OpenRouterSnapshot((Json.Arr(d, "keys") ?? []).Select(k => new OpenRouterKeyUsage
        {
            Id = Text(k, "id"), Name = Json.Str(k, "name"), Label = Text(k, "label"), ExpiresAt = At(k, "expiresIn"), Limit = Json.Num(k, "limit"), LimitRemaining = Json.Num(k, "limitRemaining"),
            LimitReset = Json.Str(k, "limitReset"), Usage = Json.Num(k, "usage") ?? 0, UsageDaily = Json.Num(k, "usageDaily") ?? 0, UsageWeekly = Json.Num(k, "usageWeekly") ?? 0,
            UsageMonthly = Json.Num(k, "usageMonthly") ?? 0, Error = Json.Str(k, "error"),
        }).ToSeq(), Json.Obj(d, "balance") is { } b ? new(Number(b, "totalCredits"), Number(b, "totalUsage")) : null, Json.Str(d, "managementError"), At(d, "fetchedIn") ?? Now);
        return Text(d, "state") switch
        {
            "idle" => new OpenRouterState.Idle(),
            "ok" => new OpenRouterState.Ok(snapshot),
            "stale" => new OpenRouterState.Stale(snapshot, Text(d, "error")),
            "failed" => new OpenRouterState.Failed(Text(d, "message")),
            var other => throw new InvalidDataException($"Unknown OpenRouter state {other}."),
        };
    }

    private static OpenRouterActivityState Activity(JsonNode d)
    {
        var usd = Json.Arr(d, "usdByDay")!;
        return new OpenRouterActivityState.Ok(new(
            usd.Select((u, i) => new OpenRouterDaySpend(Day(i - usd.Count), Json.Num(u)!.Value, Json.Int(Json.Arr(d, "requestsByDay")![i])!.Value)).ToSeq(),
            Json.Arr(d, "models")!.Select(m => new OpenRouterModelUse(Text(m, "model"), Number(m, "usd"), Json.Int(m, "requests")!.Value,
                (long)Number(m, "promptTokens"), (long)Number(m, "completionTokens"), (long)Number(m, "reasoningTokens"))).ToSeq(), Now));
    }

    private static AnthropicSpendState Anthropic(JsonObject d)
    {
        var keys = (Json.Arr(d, "keys") ?? []).Select(k =>
        {
            var actual = Json.Arr(k, "actualByDay") ?? [];
            return new AnthropicKeySpend(Text(k, "id"), Text(k, "name"), Json.Str(k, "hint"), Number(k, "actualUSD"), Number(k, "estimatedUSD"), Json.Bool(k, "active") == true,
                actual.Select((a, i) => new AnthropicDaySpend(Day(i - actual.Count + 1), Json.Num(a)!.Value, Json.Num(Json.Arr(k, "estimatedByDay")![i])!.Value)).ToSeq(),
                (Json.Arr(k, "models") ?? []).Select(m => new AnthropicModelUse(Text(m, "model"), Number(m, "usd"), Number(m, "inputTokens"), Number(m, "outputTokens"),
                    Number(m, "cacheReadTokens"), Number(m, "cacheWriteTokens"))).ToSeq());
        }).ToSeq();
        var daily = keys.SelectMany(k => k.Daily).GroupBy(day => day.Day).OrderBy(g => g.Key)
            .Select(g => new AnthropicDaySpend(g.Key, g.Sum(day => day.ActualUsd), g.Sum(day => day.EstimatedUsd))).ToSeq();
        var snapshot = new AnthropicSpendSnapshot(keys, At(d, "costThroughIn") ?? Now.AddDays(-1), At(d, "usageThroughIn"), Now, daily);
        return Text(d, "state") switch
        {
            "off" => new AnthropicSpendState.Off(),
            "loading" => new AnthropicSpendState.Loading(),
            "ok" => new AnthropicSpendState.Ok(snapshot),
            "failed" => new AnthropicSpendState.Failed(Text(d, "message"), keys.Count == 0 ? null : snapshot),
            var other => throw new InvalidDataException($"Unknown Anthropic state {other}."),
        };
    }

    // Reading. The file is ours, so what does not fit is a mistake in it and throws.

    private static DateTimeOffset Day(int fromToday) => new DateTimeOffset(Now.UtcDateTime.Date, TimeSpan.Zero).AddDays(fromToday);
    private static DateTimeOffset? At(JsonNode? n, string key) => Json.Num(n, key) is { } seconds ? Now.AddSeconds(seconds) : null;
    private static double Number(JsonNode? n, string key) => Json.Num(n, key) ?? throw new InvalidDataException($"scenes.json: no number {key}.");
    private static string Text(JsonNode? n, string key) => Json.Str(n, key) ?? throw new InvalidDataException($"scenes.json: no text {key}.");
    private static T Read<T>(JsonNode? n, Func<JsonNode?, T?> read) where T : class => read(n) ?? throw new InvalidDataException($"scenes.json: not a {typeof(T).Name}.");
    private static Seq<T> List<T>(JsonNode? n, string key, Func<JsonNode?, T?> read) where T : class => (Json.Arr(n, key) ?? []).Select(i => Read(i, read)).ToSeq();

    private sealed class StillClock : TimeProvider
    {
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private sealed class NoSecrets : ISecretStore
    {
        public byte[] Read(string name) => throw new CredentialException(CredentialFault.NotFound);
        public void Write(string name, ReadOnlySpan<byte> secret) => throw new CredentialException(CredentialFault.BadPayload);
        public bool Delete(string name) => true;
    }
}
#endif
