using System.Globalization;
using System.Text.Json.Nodes;
using AgentsMonitor;

namespace AgentsMonitor.Tests;

public class SpendRuleTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-11-03T10:00:00Z", CultureInfo.InvariantCulture);
    private const string ProdId = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90";

    private static OpenRouterSnapshot Snapshot(double? balance = 42.17)
    {
        var (keys, _) = OpenRouter.DecodeKeyPage(OpenRouterDecodingTests.Fixture("openrouter_keys"), Now);
        return new(keys, balance is { } usd ? new OpenRouterBalance(usd + 10, 10) : null, null, Now);
    }

    private static Seq<Alert> Evaluate(AlertEngine engine, IReadOnlyList<SpendRule> rules, OpenRouterSnapshot snapshot,
        DateTimeOffset? at = null, double spent = 0) =>
        engine.EvaluateSpendRules(rules, snapshot, id => id.StartsWith('a') ? "prod-agent" : id, (_, _) => spent, at ?? Now);

    [Fact]
    public void TestAllKeysDailyFiresOncePerWindow()
    {
        var engine = new AlertEngine();
        var rule = new SpendRule { Kind = SpendRuleKind.Spend, Scope = new SpendScope.AllKeys(), Window = SpendWindow.UtcDay, Threshold = 3 };
        var snapshot = Snapshot();
        var alert = Assert.Single(Evaluate(engine, [rule], snapshot));
        Assert.Equal("OpenRouter — all keys", alert.Title);
        Assert.Equal("$3.60 spent today (UTC) · over $3.00", alert.Body);
        Assert.Equal(OpenRouter.AlertAccountId, alert.AccountId);
        Assert.StartsWith("or|", alert.Key, StringComparison.Ordinal);
        Assert.Empty(Evaluate(engine, [rule], snapshot));
        Assert.Single(Evaluate(engine, [rule], snapshot, at: Now.AddDays(1)));
    }

    [Fact]
    public void TestEachKey()
    {
        var engine = new AlertEngine();
        var alerts = Evaluate(engine,
            [new SpendRule { Kind = SpendRuleKind.Spend, Scope = new SpendScope.EachKey(), Window = SpendWindow.UtcDay, Threshold = 3 }],
            Snapshot());
        Assert.Equal(new[] { "OpenRouter — prod-agent" }, alerts.Select(alert => alert.Title));
    }

    [Fact]
    public void TestRollingRearms()
    {
        var engine = new AlertEngine();
        var rule = new SpendRule { Kind = SpendRuleKind.Spend, Scope = new SpendScope.Key(ProdId), Window = SpendWindow.LastHour, Threshold = 1 };
        var snapshot = Snapshot();
        Assert.Single(Evaluate(engine, [rule], snapshot, spent: 1.5));
        Assert.Empty(Evaluate(engine, [rule], snapshot, spent: 0.5));
        Assert.Equal(AlertLevel.None, engine.Memory.GetValueOrDefault($"or|{Json.Id(rule.Id)}|{ProdId}")?.Level);
        Assert.Single(Evaluate(engine, [rule], snapshot, spent: 1.5));
    }

    [Fact]
    public void TestCapRemaining()
    {
        var engine = new AlertEngine();
        var percent = new SpendRule { Kind = SpendRuleKind.CapRemaining, Scope = new SpendScope.EachKey(), Unit = SpendUnit.Percent, Threshold = 50 };
        var alert = Assert.Single(Evaluate(engine, [percent], Snapshot()));
        Assert.Equal("40% left · below 50%", alert.Body);
        Assert.Equal("OpenRouter — prod-agent cap", alert.Title);

        var other = new AlertEngine();
        var usd = new SpendRule { Kind = SpendRuleKind.CapRemaining, Scope = new SpendScope.Key(ProdId), Unit = SpendUnit.Usd, Threshold = 10 };
        Assert.Equal("$8.00 of $20.00 left · below $10.00", Evaluate(other, [usd], Snapshot()).FirstOrDefault()?.Body);
    }

    [Fact]
    public void TestBalance()
    {
        var engine = new AlertEngine();
        var rule = new SpendRule { Kind = SpendRuleKind.Balance, Threshold = 50 };
        Assert.Equal("$42.17 left · below $50.00", Evaluate(engine, [rule], Snapshot(42.17)).FirstOrDefault()?.Body);
        Assert.Empty(Evaluate(engine, [rule], Snapshot(60)));
        Assert.Single(Evaluate(engine, [rule], Snapshot(42)));
        Assert.Empty(Evaluate(engine, [rule], Snapshot(null)));
    }

    [Fact]
    public void TestDisabledAndLevel()
    {
        var engine = new AlertEngine();
        var rule = new SpendRule
        {
            Kind = SpendRuleKind.Spend, Scope = new SpendScope.AllKeys(), Window = SpendWindow.UtcDay,
            Threshold = 3, Level = AlertLevel.Critical, Enabled = false
        };
        Assert.Empty(Evaluate(engine, [rule], Snapshot()));
        Assert.Empty(engine.Memory);
        rule = rule with { Enabled = true };
        Assert.Equal(AlertLevel.Critical, Evaluate(engine, [rule], Snapshot()).FirstOrDefault()?.Level);
    }

    [Fact]
    public void TestMemoryPersists()
    {
        var engine = new AlertEngine();
        var rule = new SpendRule { Kind = SpendRuleKind.Spend, Scope = new SpendScope.AllKeys(), Window = SpendWindow.UtcDay, Threshold = 3 };
        Assert.Single(Evaluate(engine, [rule], Snapshot()));
        var data = engine.WriteMemory().ToJsonString();
        Assert.Contains("or|", data, StringComparison.Ordinal);
        var fresh = new AlertEngine();
        fresh.RestoreMemory(JsonNode.Parse(data));
        Assert.Empty(Evaluate(fresh, [rule], Snapshot()));
    }

    [Fact]
    public void TestSummaries()
    {
        static string Name(string _) => "prod-agent";
        Assert.Equal("All keys · over $20.00 this week (UTC)", new SpendRule { Kind = SpendRuleKind.Spend, Scope = new SpendScope.AllKeys(), Window = SpendWindow.UtcWeek, Threshold = 20 }.Summary(Name));
        Assert.Equal("Each key · over $5.00 in the last hour", new SpendRule { Kind = SpendRuleKind.Spend, Scope = new SpendScope.EachKey(), Window = SpendWindow.LastHour, Threshold = 5 }.Summary(Name));
        Assert.Equal("prod-agent · cap below 10% left", new SpendRule { Kind = SpendRuleKind.CapRemaining, Scope = new SpendScope.Key("x"), Unit = SpendUnit.Percent, Threshold = 10 }.Summary(Name));
        Assert.Equal("Balance below $10.00", new SpendRule { Kind = SpendRuleKind.Balance, Threshold = 10 }.Summary(Name));
    }

    [Fact]
    public void TestRuleLenientDecodeAndRoundTrip()
    {
        var decoded = SpendRule.Read(JsonNode.Parse("{}"));
        Assert.NotNull(decoded); Assert.Equal(SpendRuleKind.Spend, decoded.Kind);
        var rule = new SpendRule { Kind = SpendRuleKind.Spend, Scope = new SpendScope.Key("abc"), Window = SpendWindow.UtcMonth, Threshold = 7 };
        Assert.Equal(rule, SpendRule.Read(rule.Write()));
        Assert.Equal("openrouter-spend", Ntfy.Flow("or|x|all"));
    }
}
