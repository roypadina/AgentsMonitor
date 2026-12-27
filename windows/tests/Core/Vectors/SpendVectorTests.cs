using System.Text.Json.Nodes;
using static AgentsMonitor.Tests.Vectors.Dumps;

namespace AgentsMonitor.Tests.Vectors;

public class OpenRouterVectorTests
{
    internal static JsonObject Key(OpenRouterKeyUsage k, DateTimeOffset now) => O(("id", k.Id), ("name", k.Name), ("label", k.Label),
        ("expiresAt", k.ExpiresAt), ("limit", k.Limit), ("limitRemaining", k.LimitRemaining), ("limitReset", k.LimitReset), ("usage", k.Usage),
        ("usageDaily", k.UsageDaily), ("usageWeekly", k.UsageWeekly), ("usageMonthly", k.UsageMonthly),
        ("budget", k.Budget is { } b ? O(("scope", b.Scope), ("limitUSD", b.LimitUsd), ("spendUSD", b.SpendUsd), ("remainingUSD", b.RemainingUsd),
            ("resetInterval", b.ResetInterval), ("resetsAt", b.ResetsAt)) : null),
        ("capTotal", k.CapTotal), ("capRemaining", k.CapRemaining), ("capPercent", k.CapPercent), ("capSeverity", Low(k.CapSeverity)),
        ("capResetsAt", k.CapResetsAt(now)));

    [Fact]
    public void EveryCase() => VectorFile.Run("openrouter", c => c.Operation switch
    {
        "format" => O(("usd", OpenRouter.FormatUsd(c.N("usd"))), ("compact", OpenRouter.FormatUsdCompact(c.N("usd")))),
        "window" => O(("start", OpenRouter.UtcWindowStart(Json.Str(c.In, "interval"), c.Now)),
            ("reset", OpenRouter.NextUtcReset(Json.Str(c.In, "interval"), c.Now))),
        "keyList" => Capture(c.Name, () => A(OpenRouter.DecodeKeyPage(c.Utf8("json"), c.Now).Keys, k => Key(k, c.Now))),
        "key" => Capture(c.Name, () => Key(OpenRouter.DecodeKey(c.Utf8("json"), c.S("id"), c.Now), c.Now)),
        "credits" => Capture(c.Name, () =>
        {
            var b = OpenRouter.DecodeCredits(c.Utf8("json"));
            return O(("totalCredits", b.TotalCredits), ("totalUsage", b.TotalUsage), ("usd", b.Usd));
        }),
        "activity" => Capture(c.Name, () =>
        {
            var a = OpenRouter.DecodeActivity(c.Utf8("json"), c.Now);
            return O(("days", A(a.Days, d => O(("day", d.Day), ("usd", d.Usd), ("requests", d.Requests)))),
                ("models", A(a.Models, m => O(("model", m.Model), ("usd", m.Usd), ("requests", m.Requests), ("promptTokens", m.PromptTokens),
                    ("completionTokens", m.CompletionTokens), ("reasoningTokens", m.ReasoningTokens)))),
                ("usd", a.Usd), ("requests", a.Requests), ("promptTokens", a.PromptTokens), ("completionTokens", a.CompletionTokens),
                ("reasoningTokens", a.ReasoningTokens));
        }),
        _ => throw new ArgumentException(c.Operation),
    });
}

public class AnthropicVectorTests
{
    private static JsonObject Day(AnthropicDaySpend d) => O(("day", d.Day), ("actualUSD", d.ActualUsd), ("estimatedUSD", d.EstimatedUsd), ("totalUSD", d.TotalUsd));
    private static AnthropicDaySpend ReadDay(JsonNode? d) => new(Json.FromEpoch(Json.Num(d, "day")!.Value), Json.Num(d, "actualUSD")!.Value, Json.Num(d, "estimatedUSD")!.Value);

    private static JsonObject Tokens(AnthropicPricing.Tokens t) =>
        O(("input", t.Input), ("output", t.Output), ("cacheRead", t.CacheRead), ("cacheWrite5m", t.CacheWrite5m), ("cacheWrite1h", t.CacheWrite1h));

    private static AnthropicModelUse ReadModel(JsonNode? m) => new(Json.Str(m, "model")!, Json.Num(m, "usd")!.Value, Json.Num(m, "inputTokens")!.Value,
        Json.Num(m, "outputTokens")!.Value, Json.Num(m, "cacheReadTokens")!.Value, Json.Num(m, "cacheWriteTokens")!.Value);

    private static Dictionary<DateTimeOffset, double> ByDay(JsonNode? list) =>
        Json.Arr(list)!.ToDictionary(r => Json.FromEpoch(Json.Num(r, "day")!.Value), r => Json.Num(r, "usd")!.Value);

    /// <summary>Swift's key is optional; rows without one are dropped by the merge, and the C# dictionaries cannot hold them.</summary>
    private static Dictionary<string, double> Amounts(JsonNode? list) =>
        Json.Arr(list)!.Where(r => Json.Str(r, "id") is not null).ToDictionary(r => Json.Str(r, "id")!, r => Json.Num(r, "usd")!.Value);

    private static readonly SpendWindow[] Windows = Enum.GetValues<SpendWindow>();
    private static string Stored(SpendWindow w) => w switch
    { SpendWindow.LastHour => "lastHour", SpendWindow.Last24h => "last24h", SpendWindow.UtcDay => "utcDay", SpendWindow.UtcWeek => "utcWeek", _ => "utcMonth" };

    [Fact]
    public void EveryCase() => VectorFile.Run("anthropic", c => c.Operation switch
    {
        "cost" => Capture(c.Name, () =>
        {
            var p = AnthropicSpend.DecodeCost(c.Utf8("json"));
            return O(("rows", A(p.Rows, r => O(("id", r.Id), ("usd", r.Usd), ("start", r.Start)))), ("hasMore", p.HasMore), ("nextPage", p.NextPage), ("refreshedAt", p.RefreshedAt));
        }),
        "usage" => Capture(c.Name, () =>
        {
            var p = AnthropicSpend.DecodeUsage(c.Utf8("json"));
            return O(("rows", A(p.Rows, r => O(("id", r.Id), ("usd", r.Usd), ("start", r.Start)))), ("hasMore", p.HasMore), ("nextPage", p.NextPage), ("through", p.Through));
        }),
        "modelUsage" => Capture(c.Name, () =>
        {
            var p = AnthropicSpend.DecodeModelUsage(c.Utf8("json"));
            return O(("rows", A(p.Rows, r => O(("id", r.Id), ("model", r.Model), ("tokens", Tokens(r.Tokens)), ("usd", r.Usd)))), ("hasMore", p.HasMore), ("nextPage", p.NextPage));
        }),
        "keys" => Capture(c.Name, () =>
        {
            var p = AnthropicSpend.DecodeKeys(c.Utf8("json"));
            return O(("keys", A(p.Keys, k => O(("id", k.Id), ("name", k.Name), ("hint", k.Hint), ("active", k.Active)))), ("hasMore", p.HasMore), ("lastId", p.LastId));
        }),
        "split" => V(AnthropicSpend.Split(c.NOrNull("refreshedAt") is { } r ? Json.FromEpoch(r) : null, c.Date("windowStart"), c.Now)),
        "dayStart" => O(("dayStart", AnthropicSpend.DayStart(c.Now)), ("iso", AnthropicSpend.Iso(AnthropicSpend.DayStart(c.Now)))),
        "parseDate" => O(("date", AnthropicSpend.ParseDate(c.S("text")))),
        "price" => V(Price(c)),
        "daily" => A(AnthropicSpend.Daily(ByDay(Json.At(c.In, "actual")), ByDay(Json.At(c.In, "estimated")), c.Date("windowStart"), c.Now), Day),
        "merge" => Merge(c),
        "spendInWindow" => O(("usd", new AnthropicKeySpend("work", "Work", null, 12, 25, true, Json.Arr(c.In, "daily")!.Select(ReadDay).ToSeq(), [])
            .Spend(Windows.Single(w => Stored(w) == c.S("window")), c.Now))),
        _ => throw new ArgumentException(c.Operation),
    });

    private static double Price(VectorCase c)
    {
        var t = Json.At(c.In, "tokens");
        return AnthropicPricing.Usd(new(Json.Num(t, "input")!.Value, Json.Num(t, "output")!.Value, Json.Num(t, "cacheRead")!.Value,
            Json.Num(t, "cacheWrite5m")!.Value, Json.Num(t, "cacheWrite1h")!.Value), c.S("model"), c.B("fast"));
    }

    private static JsonNode Merge(VectorCase c)
    {
        var names = Json.Obj(c.In, "names")!.ToDictionary(p => p.Key,
            p => (Name: Json.Str(p.Value, "name")!, Hint: Json.Str(p.Value, "hint"), Active: Json.Bool(p.Value, "active")!.Value));
        Dictionary<string, Dictionary<DateTimeOffset, double>>? PerKey(string name) =>
            Json.Obj(c.In, name) is { } o ? o.ToDictionary(p => p.Key, p => ByDay(p.Value)) : null;
        var models = Json.Obj(c.In, "models")!.ToDictionary(p => p.Key, p => Json.Arr(p.Value)!.Select(ReadModel).ToSeq());
        var snapshot = AnthropicSpend.Snapshot(Amounts(Json.At(c.In, "actual")), names, c.Date("costThrough"), c.Now, Amounts(Json.At(c.In, "estimated")),
            c.NOrNull("usageThrough") is { } u ? Json.FromEpoch(u) : null, Json.Arr(c.In, "daily")!.Select(ReadDay).ToSeq(),
            PerKey("keyActualByDay"), PerKey("keyEstimatedByDay"), c.Date("windowStart"), models);
        return O(("keys", A(snapshot.Keys, k => O(("id", k.Id), ("name", k.Name), ("hint", k.Hint), ("actualUSD", k.ActualUsd),
                ("estimatedUSD", k.EstimatedUsd), ("totalUSD", k.TotalUsd), ("active", k.Active), ("daily", A(k.Daily, Day)),
                ("models", A(k.Models, m => O(("model", m.Model), ("usd", m.Usd), ("inputTokens", m.InputTokens), ("outputTokens", m.OutputTokens),
                    ("cacheReadTokens", m.CacheReadTokens), ("cacheWriteTokens", m.CacheWriteTokens), ("totalTokens", m.TotalTokens)))),
                ("spend", O([.. Windows.Select(w => (Stored(w), (object?)k.Spend(w, c.Now)))]))))),
            ("costThrough", snapshot.CostThrough), ("usageThrough", snapshot.UsageThrough), ("daily", A(snapshot.Daily, Day)));
    }
}
