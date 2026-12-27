using System.Text;

namespace AgentsMonitor.Tests;

public sealed class OpenAIUsageTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1798300000);
    private const string Week = "\"rate_limit\":{\"primary_window\":{\"used_percent\":37,\"limit_window_seconds\":604800,\"reset_at\":1798700000}}";
    private const string Both = "\"rate_limit\":{\"primary_window\":{\"used_percent\":10,\"limit_window_seconds\":18000,\"reset_at\":1798310000},\"secondary_window\":{\"used_percent\":37,\"limit_window_seconds\":604800,\"reset_at\":1798700000}}";
    private static UsageSnapshot Decode(string json) => OpenAI.Decode(Encoding.UTF8.GetBytes(json), Now);

    [Fact] public void FullAnswer()
    {
        var s = Decode("{" + Week + "," + """
        "additional_rate_limits":[{"limit_name":"Image Studio","metered_feature":"img","rate_limit":{"allowed":true,"limit_reached":false,"primary_window":{"used_percent":20,"limit_window_seconds":18000,"reset_at":1798310000},"secondary_window":{"used_percent":55,"limit_window_seconds":604800,"reset_at":1798700000}}},{"limit_name":"codex_other","metered_feature":"codex_other","rate_limit":{"primary_window":{"used_percent":5,"limit_window_seconds":2592000}}}],
        "plan_type":"pro","credits":{"has_credits":true,"unlimited":false,"overage_limit_reached":false,"balance":"1234.500"},"spend_control":{"reached":false,"individual_limit":{"unit":"credit","limit":"100","used":"40","remaining":"60","used_percent":40,"remaining_percent":60,"reset_at":1798700000}},"rate_limit_reset_credits":{"available_count":2,"applicable_available_count":0}}
        """);
        Assert.Equal(new[] { "Week", "Session · Image Studio", "Week · Image Studio", "Month · Codex Other", "Workspace Limit" }, s.Limits.Select(x => x.Label));
        Assert.Equal(new[] { 37, 20, 55, 5, 40 }, s.Limits.Select(x => x.Percent));
        Assert.Equal(new[] { "7d", "5h I", "I", "30d C", "WL" }, s.Limits.Select(x => x.ShortTag));
        Assert.Equal(37, s.BlockingPercent);
        Assert.Equal("pro", s.Plan);
        Assert.Equal("1234.5", s.CreditsLeft);
        Assert.Equal(new[] { "Workspace limit: 40 of 100 credits used." }, s.Notes);
        Assert.Equal(new[] { 2 }, s.Resets.Select(x => x.Left));
        Assert.Equal(new[] { false }, s.Resets.Select(x => x.UsableNow));
        Assert.Null(s.Spend);
    }
    [Fact]
    public void ExtraWindowsSurviveHistory()
    {
        var snapshot = Decode("{" + Both + "," + """
            "additional_rate_limits":[{"limit_name":"X","rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":18000},
            "secondary_window":{"used_percent":5,"limit_window_seconds":2592000}}}],"spend_control":{"individual_limit":{"used_percent":3}}}
            """);
        var restored = UsageSample.From(Guid.NewGuid(), snapshot, Now).ToSnapshot();
        Assert.True(snapshot.Limits.Select(l => l.Id).ToHashSet().SetEquals(restored.Limits.Select(l => l.Id)));
    }

    [Fact]
    public void MissingAndChangedFields()
    {
        string[] extras = [
            "",
            ""","additional_rate_limits":null,"credits":null,"spend_control":null,"rate_limit_reset_credits":null,"plan_type":null""",
            ""","additional_rate_limits":{"a":1},"credits":"many","spend_control":[1],"rate_limit_reset_credits":7,"plan_type":{"x":1}""",
            ""","additional_rate_limits":[1,{},{"limit_name":"No window"},{"limit_name":"Bad","rate_limit":{"primary_window":{"used_percent":"half"}}},{"rate_limit":{"primary_window":{"used_percent":9}}}]""",
            ""","credits":{"has_credits":false,"balance":"5"},"spend_control":{"individual_limit":{"unit":"credit","limit":"lots"}}""",
        ];
        foreach (var extra in extras)
        {
            var snapshot = Decode("{" + Both + extra + "}");
            Assert.Equal(["Session", "Week"], snapshot.Limits.Select(l => l.Label));
            Assert.Null(snapshot.CreditsLeft);
            Assert.Empty(snapshot.Notes);
            Assert.Empty(snapshot.Resets);
            Assert.Null(snapshot.Plan);
        }
    }

    [Fact] public void AbsurdPercentIsClampedNotACrash() => Assert.Equal(new[] { 100, 0 }, Decode("""{"rate_limit":{"primary_window":{"used_percent":1e300,"limit_window_seconds":18000},"secondary_window":{"used_percent":-5}}}""").Limits.Select(x => x.Percent));
    [Fact] public void CreditsInWords()
    {
        static string? Credits(string json) => Decode("{\"credits\":" + json + "}").CreditsLeft;
        Assert.Equal("Unlimited", Credits("""{"has_credits":true,"unlimited":true}"""));
        Assert.Equal("Available, amount not given", Credits("""{"has_credits":true,"balance":null}"""));
        Assert.Equal("Available, amount not given", Credits("""{"has_credits":true,"balance":"soon"}"""));
        Assert.Equal("9.99", Credits("""{"has_credits":true,"balance":9.99}"""));
        Assert.Equal("0 · limit reached", Credits("""{"has_credits":true,"balance":"0","overage_limit_reached":true}"""));
    }
    [Fact] public void WorkspaceLimitUnits()
    {
        static UsageSnapshot Cap(string json) => Decode("{\"spend_control\":" + json + "}");
        var usd = Cap("""{"individual_limit":{"unit":"usd","limit":"50","used":"12.345"}}""");
        Assert.Equal(new[] { 25 }, usd.Limits.Select(x => x.Percent));
        Assert.Equal(new[] { "Workspace limit: $12.35 of $50 used." }, usd.Notes);
        var unknown = Cap("""{"individual_limit":{"unit":"tokens","limit":"50","used":"5","remaining_percent":90}}""");
        Assert.Equal(new[] { 10 }, unknown.Limits.Select(x => x.Percent));
        Assert.Empty(unknown.Notes);
        Assert.Equal(new[] { "Your workspace's spending limit is reached." }, Cap("""{"reached":true,"individual_limit":null}""").Notes);
        Assert.Empty(Cap("""{"individual_limit":{"limit":"0","used":"0"}}""").Limits);
    }
    [Fact] public void CoverageByPlan()
    {
        static string Covers(string plan, string windows) => OpenAI.Coverage(Decode("{\"plan_type\":\"" + plan + "\"," + windows + "}"));
        foreach (var plan in new[] { "pro", "prolite", "promax", "self_serve_business_prolite" })
        {
            Assert.Equal("Chat, Codex, Skydive", Covers(plan, Week));
            Assert.Equal("Codex", Covers(plan, Both));
        }
        Assert.Equal("Chat, Codex", Covers("team", Both));
        foreach (var plan in new[] { "plus", "go", "free", "enterprise", "something_new" }) Assert.Equal("Codex", Covers(plan, Both));
        Assert.Equal("Codex", OpenAI.Coverage(Decode("{" + Week + "}")));
    }
    [Fact] public void SkydiveLineFollowsTheOfferDate()
    {
        foreach (var plan in new[] { "plus", "team" })
        {
            var s = Decode("{\"plan_type\":\"" + plan + "\"," + Both + "}");
            Assert.Contains("until Jan 2, 2027", OpenAI.Notes(s, Now)[1]);
            Assert.Equal("OpenAI sends no separate Skydive number for this plan.", OpenAI.Notes(s, DateTimeOffset.FromUnixTimeSeconds(1799000000))[1]);
        }
        Assert.Single(OpenAI.Notes(Decode("{\"plan_type\":\"pro\"," + Week + "}"), Now));
        Assert.Empty(OpenAI.Notes(Decode("{\"plan_type\":\"go\"," + Week + "}"), Now));
    }

    [Fact]
    public void AlertsCoverTheExtraWindowsByTheUsersThresholds()
    {
        using var dirs = new TestDirs();
        var snapshot = Decode("{" + Week + "," + """
            "additional_rate_limits":[{"limit_name":"X","rate_limit":{"secondary_window":{"used_percent":85,"limit_window_seconds":604800}}}],
            "spend_control":{"individual_limit":{"used_percent":97}}}
            """);
        var account = new Account { Name = "a", Kind = new AccountKind.Local(Path.Combine(dirs.Home().UserHome, ".codex")), Provider = Provider.Codex };
        var engine = new AlertEngine { Thresholds = new AlertThresholds(80, 95) };
        var alerts = engine.Evaluate(account, new AccountState.Ok(snapshot), Now);
        Assert.Equal(["a — Week · X", "a — Workspace Limit"], alerts.Select(a => a.Title));
        Assert.Equal([AlertLevel.Warning, AlertLevel.Critical], alerts.Select(a => a.Level));
    }
}
