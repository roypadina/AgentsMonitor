using System.Text.Json.Nodes;
using static AgentsMonitor.Tests.Vectors.Dumps;

namespace AgentsMonitor.Tests.Vectors;

/// <summary>Inputs shared by the totals, menu bar and spend-rule vectors.</summary>
internal static class Inputs
{
    public static OpenRouterKeyUsage Key(JsonNode? k) => new()
    {
        Id = Json.Str(k, "id")!, Name = Json.Str(k, "name"), Label = Json.Str(k, "label") ?? "",
        Usage = Json.Num(k, "usage") ?? 0, UsageDaily = Json.Num(k, "usageDaily") ?? 0, UsageWeekly = Json.Num(k, "usageWeekly") ?? 0,
        UsageMonthly = Json.Num(k, "usageMonthly") ?? 0, Limit = Json.Num(k, "limit"), LimitRemaining = Json.Num(k, "limitRemaining"),
        LimitReset = Json.Str(k, "limitReset"), Error = Json.Str(k, "error"),
        // Swift encodes a budget as it stands: dates since 2001.
        Budget = Json.Obj(k, "budget") is { } b ? new(Json.Str(b, "scope")!, Json.Num(b, "limitUSD")!.Value, Json.Num(b, "spendUSD")!.Value,
            Json.Num(b, "remainingUSD")!.Value, Json.Str(b, "resetInterval"), Json.SwiftDate(Json.At(b, "resetsAt"))) : null,
    };

    public static OpenRouterBalance? Balance(JsonNode? b) => b is null ? null : new(Json.Num(b, "totalCredits")!.Value, Json.Num(b, "totalUsage")!.Value);
    public static List<OpenRouterKeyConfig> Configs(JsonNode? list) => Json.Arr(list)!.Select(x => OpenRouterKeyConfig.Read(x)!).ToList();
    public static List<SpendRule> Rules(JsonNode? list) => Json.Arr(list)!.Select(x => SpendRule.Read(x)!).ToList();
    public static List<Account> Accounts(JsonNode? list) => Json.Arr(list)!.Select(x => Account.Read(x)!).ToList();
}

public class TotalsVectorTests
{
    private static AnthropicKeySpend Anthropic(JsonNode? k) => new(Json.Str(k, "id")!, Json.Str(k, "name")!, null, Json.Num(k, "actualUSD")!.Value,
        Json.Num(k, "estimatedUSD")!.Value, Json.Bool(k, "active")!.Value, Json.Arr(k, "daily")!.Select(d => Day(d)).ToSeq(), []);

    private static AnthropicDaySpend Day(JsonNode? d) => new(Json.FromEpoch(Json.Num(d, "day")!.Value), Json.Num(d, "actualUSD")!.Value, Json.Num(d, "estimatedUSD")!.Value);
    private static JsonObject Day(AnthropicDaySpend d) => O(("day", d.Day), ("actualUSD", d.ActualUsd), ("estimatedUSD", d.EstimatedUsd), ("totalUSD", d.TotalUsd));

    private static Dictionary<string, KeyPrefs> Prefs(JsonNode? n) => Json.Obj(n)!.ToDictionary(p => p.Key, p => KeyPrefs.Read(p.Value)!);

    private static JsonObject Line(KeyLine l) => O(("ref", l.Ref.ToString()), ("name", l.Name), ("placement", l.Placement.Stored()), ("counted", l.Counted),
        ("today", l.Today), ("week", l.Week), ("month", l.Month), ("stale", l.Stale), ("isRead", l.IsRead));

    private static JsonObject Total(SpendTotal t) => O(("today", t.Today), ("week", t.Week), ("month", t.Month), ("keys", t.Keys), ("unread", t.Unread),
        ("loading", t.Loading), ("missing", t.Missing), ("off", t.Off), ("hidden", t.Hidden), ("stale", t.Stale), ("isPartial", t.IsPartial), ("isWaiting", t.IsWaiting));

    private static JsonObject Source(ProviderData d) => d switch
    {
        ProviderData.Off => O(("kind", "off")),
        ProviderData.NotLoaded => O(("kind", "notLoaded")),
        _ => O(("kind", "ok"), ("stale", d == ProviderData.OkStale)),
    };

    [Fact]
    public void EveryCase() => VectorFile.Run("totals", c =>
    {
        if (c.Operation == "fromPins")
        {
            var o = new JsonObject();
            foreach (var (k, v) in SpendTotals.FromPins(c.S("pins"))) o[k] = v.Write();
            return o;
        }
        if (c.Operation == "countedDaily")
            return A(SpendTotals.CountedDaily(Json.Arr(c.In, "keys")!.Select(Anthropic).ToList(), Prefs(Json.At(c.In, "prefs"))), Day);

        var configs = Inputs.Configs(Json.At(c.In, "routerConfigs"));
        OpenRouterSnapshot Router() => new(Json.Arr(c.In, "routerKeys")!.Select(Inputs.Key).ToSeq(), null, null, c.Now);
        OpenRouterState state = c.S("routerState") switch
        {
            "ok" => new OpenRouterState.Ok(Router()),
            "stale" => new OpenRouterState.Stale(Router(), "Offline"),
            "idle" => new OpenRouterState.Idle(),
            "failed" => new OpenRouterState.Failed("Offline"),
            var s => throw new ArgumentException(s),
        };
        AnthropicSpendSnapshot An() => new(Json.Arr(c.In, "anthropicKeys")!.Select(Anthropic).ToSeq(), c.Now, null, c.Now, []);
        AnthropicSpendState an = c.S("anthropicState") switch
        {
            "ok" => new AnthropicSpendState.Ok(An()),
            "failed" => new AnthropicSpendState.Failed("Offline", Json.Arr(c.In, "anthropicKeys") is null ? null : An()),
            "off" => new AnthropicSpendState.Off(),
            "loading" => new AnthropicSpendState.Loading(),
            var s => throw new ArgumentException(s),
        };
        var group = SpendGroup.Read(Json.At(c.In, "group"))!;
        var lines = SpendTotals.Lines(configs, state, an, Prefs(Json.At(c.In, "prefs")));
        var sources = SpendTotals.Sources(state, c.B("configured"), an);
        var breakdown = SpendTotals.Breakdown(group, lines);
        return O(("lines", A(lines, Line)),
            ("sources", O(("openRouter", Source(sources.OpenRouter)), ("anthropic", Source(sources.Anthropic)))),
            ("main", Total(SpendTotals.Main(lines, sources))), ("group", Total(SpendTotals.Group(group, lines, sources))),
            ("breakdown", O(("rows", A(breakdown.Rows, Line)), ("hiddenCount", breakdown.HiddenCount), ("hiddenMonth", breakdown.HiddenMonth))),
            ("visibility", A(new[] { true, false }, collapsed =>
            {
                var v = SpendTotals.Visible(lines, collapsed);
                return O(("collapsed", collapsed), ("shown", A(v.Shown, l => l.Ref.ToString())), ("more", v.More), ("hidden", v.Hidden));
            })));
    });
}

public class MenubarVectorTests
{
    private static Dictionary<Guid, AccountState> States(VectorCase c)
    {
        var ages = Json.Obj(c.In, "fetchedAgeSeconds") is { } a && c.Operation == "menuBarModel" ? a : null;
        return Json.Obj(c.In, "states")!.ToDictionary(p => Guid.Parse(p.Key),
            p => ReadState(p.Value!, c.Now, ages is not null && Json.Num(ages, p.Key) is { } age ? c.Now.AddSeconds(-age) : null));
    }

    [Fact]
    public void EveryCase() => VectorFile.Run("menubar", c => c.Operation == "menuBarModel" ? Model(c) : Router(c));

    private static JsonNode Model(VectorCase c)
    {
        var settings = new Settings { Look = Look.Read(Json.At(c.In, "look"))!, MenuBarShowSpend = c.B("menuBarShowSpend") };
        var m = TrayModel.MenuBarModel(Inputs.Accounts(Json.At(c.In, "accounts")), States(c), settings, c.Now);
        return O(("marks", A(m.Marks, x => O(("id", Json.Id(x.Id)), ("name", x.Name), ("provider", x.Provider.Stored()), ("percent", x.Percent),
                ("severity", Low(x.Severity)), ("followed", x.Followed)))),
            ("number", m.Number), ("numberAccount", m.NumberAccount), ("extras", A(m.Extras, x => x)), ("text", m.Text));
    }

    private static JsonNode Router(VectorCase c)
    {
        WindowsWords.MapSentences(c.Out);
        var now = c.Now;
        var configs = Inputs.Configs(Json.At(c.In, "configs"));
        var rules = Inputs.Rules(Json.At(c.In, "rules"));
        var keys = Json.Arr(c.In, "keys")!.Select(Inputs.Key).ToSeq();
        var balanceShown = c.B("showBalance");
        var snapshot = new OpenRouterSnapshot(keys, Inputs.Balance(Json.At(c.In, "balance")), Json.Str(c.In, "managementError"),
            c.NOrNull("fetchedAgeSeconds") is { } age ? now.AddSeconds(-age) : now);
        OpenRouterState state = c.S("state") switch
        {
            "ok" => new OpenRouterState.Ok(snapshot),
            "stale" => new OpenRouterState.Stale(snapshot, "Offline"),
            "failed" => new OpenRouterState.Failed("Can't read — details"),
            _ => new OpenRouterState.Idle(),
        };
        var samples = Json.Obj(c.In, "sampleAges") is { } ages
            ? ages.ToDictionary(p => p.Key, p => Json.Arr(p.Value)!.Select(a => new OpenRouterSample(Json.Epoch(now) - Json.Num(a)!.Value, p.Key, c.N("sampleUsage"))).ToList())
            : [];
        // The store's `rollingSpent`; the store is package 2a, so it is spelled out here.
        double? Spent(string id, SpendWindow w)
        {
            if (keys.FirstOrDefault(k => k.Id == id) is not { } usage) return null;
            if (!w.IsRolling()) return usage.Spend(w);
            return OpenRouterHistory.Spent(samples.GetValueOrDefault(id) ?? [], w.Start(now), usage.Usage, w.MaxSampleGap())?.Usd;
        }
        var percent = new JsonObject();
        // Before the first answer the store holds no keys, so no key has a percent.
        if (state.Numbers is not null)
            foreach (var config in configs)
                if (TrayModel.OpenRouterPercent(keys.FirstOrDefault(k => k.Id == config.Id), rules, Spent) is { } p) percent[config.Id] = p;
        var accounts = Inputs.Accounts(Json.At(c.In, "accounts"));
        var settings = new OpenRouterSettings { BalancePlacement = balanceShown ? Placement.MenuBar : Placement.More };
        var texts = TrayModel.OpenRouterMenuBarTexts(state, configs, accounts.Any(a => a.Placement.ShowsInMenuBar()), settings, now, rules, Spent);
        var tags = new JsonObject();
        foreach (var (k, v) in TrayModel.OpenRouterTags(configs)) tags[k] = v;
        var model = TrayModel.MenuBarModel(accounts, States(c), new Settings { OpenRouter = settings }, now, texts);
        return O(("percent", percent), ("tags", tags), ("summary", TrayModel.OpenRouterSummary(state, configs.Count, balanceShown)),
            ("texts", A(texts, x => x)), ("menuBarText", model.Text));
    }
}

public class AlertsVectorTests
{
    [Fact]
    public void EveryCase() => VectorFile.Run("alerts", c =>
    {
        WindowsWords.MapSentences(c.Out);
        var engine = new AlertEngine();
        var output = Json.Arr(c.In, "steps")!.Select(step =>
        {
            var t = Json.At(step, "thresholds");
            engine.Thresholds = new(Json.Int(t, "warning")!.Value, Json.Int(t, "critical")!.Value);
            engine.ExtraUsageAlerts = Json.Bool(step, "extraUsageAlerts")!.Value;
            var now = Json.FromEpoch(Json.Num(step, "now")!.Value);
            return A(engine.Evaluate(Account.Read(Json.At(step, "account"))!, ReadState(Json.At(step, "state")!, now), now), DumpAlert);
        }).ToList();
        return O(("steps", new JsonArray([.. output])), ("memory", Memory(engine)));
    });
}

public class SpendRulesVectorTests
{
    private static string Stored(SpendWindow w) => w switch
    { SpendWindow.LastHour => "lastHour", SpendWindow.Last24h => "last24h", SpendWindow.UtcDay => "utcDay", SpendWindow.UtcWeek => "utcWeek", _ => "utcMonth" };

    private static Func<string, string> Names(VectorCase c) => id => Json.Str(Json.At(c.In, "names"), id) ?? id;

    [Fact]
    public void EveryCase() => VectorFile.Run("spend-rules", c =>
    {
        switch (c.Operation)
        {
            case "openRouterSpent":
                var samples = Json.Arr(c.In, "samples")!.Select(s => OpenRouterSample.Read(s)!).ToList();
                var spent = OpenRouterHistory.Spent(samples, c.Date("since"), c.N("nowUsage"), c.NOrNull("maxGap") is { } gap ? TimeSpan.FromSeconds(gap) : TimeSpan.MaxValue);
                return O(("usd", spent?.Usd), ("partial", spent?.Partial));
            case "window":
                var w = Enum.GetValues<SpendWindow>().Single(x => Stored(x) == c.S("window"));
                // Swift's `length` (seconds of a window) has no user in the app and is not ported.
                c.Out.AsObject().Remove("length");
                return O(("start", w.Start(c.Now)), ("label", w.Label()), ("phrase", w.Phrase()), ("isRolling", w.IsRolling()),
                    ("maxSampleGap", w.IsRolling() ? w.MaxSampleGap().TotalSeconds : null));
            case "summary":
                return V(SpendRule.Read(Json.At(c.In, "rule"))!.Summary(Names(c)));
            case "evaluate":
                var engine = new AlertEngine();
                var rules = Inputs.Rules(Json.At(c.In, "rules"));
                var output = Json.Arr(c.In, "steps")!.Select(step =>
                {
                    var now = Json.FromEpoch(Json.Num(step, "now")!.Value);
                    var balance = Json.Num(step, "balanceUSD") is { } b ? new OpenRouterBalance(b, 0) : null;
                    var snapshot = new OpenRouterSnapshot(Json.Arr(step, "keys")!.Select(Inputs.Key).ToSeq(), balance, null, now);
                    var rolling = Json.At(step, "rolling");
                    return A(engine.EvaluateSpendRules(rules, snapshot, Names(c), (id, window) => Json.Num(Json.At(rolling, id), Stored(window)), now), DumpAlert);
                }).ToList();
                return O(("steps", new JsonArray([.. output])), ("memory", Memory(engine)));
            default: throw new ArgumentException(c.Operation);
        }
    });
}
