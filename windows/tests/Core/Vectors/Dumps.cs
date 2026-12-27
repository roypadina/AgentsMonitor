using System.Collections;
using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests.Vectors;

/// <summary>The C# twin of the Swift generators' `vectorSnapshot`, `vectorState`, `vectorAlert` and the like.</summary>
internal static class Dumps
{
    /// <summary>An object without its null fields, as the generators build them.</summary>
    public static JsonObject O(params (string Key, object? Value)[] fields)
    {
        var o = new JsonObject();
        foreach (var (k, v) in fields)
            if (v is not null) o[k] = V(v);
        return o;
    }

    public static JsonNode? V(object? v) => v switch
    {
        null => null,
        JsonNode n => n.Parent is null ? n : n.DeepClone(),
        string s => JsonValue.Create(s),
        bool b => JsonValue.Create(b),
        int i => JsonValue.Create(i),
        long l => JsonValue.Create(l),
        double d => JsonValue.Create(d),
        DateTimeOffset t => JsonValue.Create(Json.Epoch(t)),
        IEnumerable list => new JsonArray([.. list.Cast<object?>().Select(V)]),
        _ => throw new ArgumentException(v.GetType().Name),
    };

    public static JsonArray A<T>(IEnumerable<T> items, Func<T, object?> f) => new([.. items.Select(i => V(f(i)))]);

    public static string Low<T>(T value) where T : struct, Enum => value.ToString().ToLowerInvariant();

    public static Severity SeverityOf(string s) => Enum.Parse<Severity>(s, true);

    public static JsonObject Limit(LimitInfo l) => O(("kind", l.Kind), ("group", l.Group), ("percent", l.Percent), ("severity", Low(l.Severity)),
        ("resetsAt", l.ResetsAt), ("model", l.Model), ("isActive", l.IsActive), ("label", l.Label), ("windowLength", l.WindowLength.TotalSeconds),
        ("shortTag", l.ShortTag), ("id", l.Id));

    public static JsonObject Spend(SpendInfo s) => O(("usedMinor", s.UsedMinor), ("limitMinor", s.LimitMinor), ("exponent", s.Exponent),
        ("currency", s.Currency), ("percent", s.Percent), ("severity", Low(s.Severity)), ("enabled", s.Enabled), ("disabledReason", s.DisabledReason),
        ("usedFormatted", s.UsedFormatted), ("limitFormatted", s.LimitFormatted), ("statusLabel", s.StatusLabel), ("usedCompact", s.UsedCompact));

    public static JsonObject Snapshot(UsageSnapshot s) => O(("limits", A(s.Limits, Limit)), ("spend", s.Spend is { } p ? Spend(p) : null),
        ("worstPercent", s.WorstPercent), ("worstSeverity", Low(s.WorstSeverity)), ("blockingPercent", s.BlockingPercent),
        ("compact", A(s.CompactLimits, l => l.Id)),
        ("resets", A(s.Resets, r => O(("id", r.Id), ("label", r.Label), ("left", r.Left), ("expiresAt", r.ExpiresAt), ("usableNow", r.UsableNow)))),
        ("plan", s.Plan), ("creditsLeft", s.CreditsLeft), ("roomOutsideLimits", s.RoomOutsideLimits), ("notes", A(s.Notes, n => n)));

    public static LimitInfo ReadLimit(JsonNode n) => new(Json.Str(n, "kind")!, Json.Int(n, "percent")!.Value,
        SeverityOf(Json.Str(n, "severity") ?? "normal"), Json.Num(n, "resetsAt") is { } at ? Json.FromEpoch(at) : null,
        Json.Str(n, "model"), Json.Bool(n, "isActive") ?? true, Json.Str(n, "group"),
        Json.Num(n, "windowLength") is { } w ? TimeSpan.FromSeconds(w) : null);

    public static SpendInfo ReadSpend(JsonNode n) => new((long)Json.Num(n, "usedMinor")!.Value, (long?)Json.Num(n, "limitMinor"),
        Json.Int(n, "exponent")!.Value, Json.Str(n, "currency")!, Json.Int(n, "percent")!.Value, SeverityOf(Json.Str(n, "severity")!),
        Json.Bool(n, "enabled")!.Value, Json.Str(n, "disabledReason"));

    public static UsageSnapshot ReadSnapshot(JsonNode n, DateTimeOffset fetchedAt) =>
        new(Json.Arr(n, "limits")!.Select(l => ReadLimit(l!)), Json.Obj(n, "spend") is { } s ? ReadSpend(s) : null, fetchedAt)
        {
            Plan = Json.Str(n, "plan"),
            CreditsLeft = Json.Str(n, "creditsLeft"),
            RoomOutsideLimits = Json.Bool(n, "roomOutsideLimits"),
        };

    public static AccountState ReadState(JsonNode n, DateTimeOffset now, DateTimeOffset? fetchedAt = null)
    {
        UsageSnapshot Numbers() => ReadSnapshot(Json.At(n, "snapshot")!, fetchedAt ?? now);
        return Json.Str(n, "kind") switch
        {
            "idle" => new AccountState.Idle(),
            "notLoggedIn" => new AccountState.NotLoggedIn(),
            "keychainDenied" => new AccountState.Denied(),
            "needsReauth" => new AccountState.NeedsReauth(),
            "needsCredentialsRepaste" => new AccountState.NeedsSignIn(),
            "rateLimited" => new AccountState.RateLimited(Json.FromEpoch(Json.Num(n, "until") ?? Json.Epoch(now))),
            "failed" => new AccountState.Failed(Json.Str(n, "error")!),
            "ok" => new AccountState.Ok(Numbers()),
            "stale" => new AccountState.Stale(Numbers(), Json.Str(n, "error")!),
            var k => throw new ArgumentException("state " + k),
        };
    }

    public static JsonObject State(AccountState state, string? untilText = null) => state switch
    {
        AccountState.Idle => O(("kind", "idle")),
        AccountState.NotLoggedIn => O(("kind", "notLoggedIn")),
        AccountState.Denied => O(("kind", "keychainDenied")),
        AccountState.NeedsReauth => O(("kind", "needsReauth")),
        AccountState.NeedsSignIn => O(("kind", "needsCredentialsRepaste")),
        AccountState.RateLimited r => O(("kind", "rateLimited"), ("until", untilText is null ? r.Until : null)),
        AccountState.Failed f => O(("kind", "failed"), ("error", f.Message)),
        AccountState.Ok o => O(("kind", "ok"), ("snapshot", Snapshot(o.Snapshot))),
        AccountState.Stale s => O(("kind", "stale"), ("snapshot", Snapshot(s.Snapshot)), ("error",
            untilText is not null && s.Error.StartsWith("Usage API throttled — retrying ", StringComparison.Ordinal)
                ? "Usage API throttled — retrying " + untilText : s.Error)),
        _ => throw new ArgumentException(state.ToString()),
    };

    public static JsonObject DumpAlert(Alert a) => O(("key", a.Key), ("title", a.Title), ("body", a.Body), ("level", (int)a.Level),
        ("gauge", a.Gauge is { } g ? O(("percent", g.Percent), ("threshold", g.Threshold), ("resetsAt", g.ResetsAt), ("value", g.Value),
            ("limit", g.Limit), ("note", g.Note)) : null));

    public static JsonObject Memory(AlertEngine engine)
    {
        var o = new JsonObject();
        foreach (var (k, m) in engine.Memory)
            o[k] = O(("level", (int)m.Level), ("window", m.Window), ("usedMinor", m.UsedMinor), ("lastIncreaseAt", m.LastIncreaseAt));
        return o;
    }

    /// <summary>The generators' `error` field: the case's name, or "http:503".</summary>
    public static JsonNode? Capture(string name, Func<JsonNode?> run)
    {
        try { return run(); }
        catch (UsageException e) { return O(("error", e.Fault == UsageFault.Http ? $"http:{e.Status}" : name)); }
    }
}
