namespace AgentsMonitor.Tests;

public sealed class AlertEngineTests
{
    private static readonly DateTimeOffset T = DateTimeOffset.FromUnixTimeSeconds(1_000_000);
    private static Account Account() => new() { Name = "Work", Kind = new AccountKind.Remote() };
    private static AccountState Snapshot(int percent, Severity severity, DateTimeOffset? reset) =>
        new AccountState.Ok(new UsageSnapshot([new LimitInfo("session", percent, severity, reset, group: "session")], null, T));
    private static AccountState Spend(long used, long? limit = 80_000) =>
        new AccountState.Ok(new UsageSnapshot([], new SpendInfo(used, limit, 2, "USD", limit is null ? 0 : (int)Math.Min(100, used * 100 / Math.Max(limit.Value, 1)), Severity.Normal, true), T));
    private static Alert[] Bursts(Seq<Alert> alerts) => alerts.Where(a => a.Key == "spendBurst").ToArray();

    [Fact]
    public void TestLimitTransitionSequence()
    {
        var e = new AlertEngine(); var a = Account(); var b = DateTimeOffset.FromUnixTimeSeconds(2_000_000);
        Assert.Empty(e.Evaluate(a, Snapshot(10, Severity.Normal, T), T));
        Assert.Single(e.Evaluate(a, Snapshot(85, Severity.Normal, T), T));
        Assert.Empty(e.Evaluate(a, Snapshot(85, Severity.Normal, T), T));
        Assert.Single(e.Evaluate(a, Snapshot(97, Severity.Normal, T), T));
        Assert.Empty(e.Evaluate(a, Snapshot(10, Severity.Normal, T), T));
        Assert.Single(e.Evaluate(a, Snapshot(85, Severity.Normal, T), T));
        Assert.Single(e.Evaluate(a, Snapshot(85, Severity.Normal, b), T));
    }

    [Fact]
    public void TestCodexAlertsFollowUserThresholdsOnly()
    {
        var e = new AlertEngine { Thresholds = new AlertThresholds(90, 98) }; var a = Account() with { Provider = Provider.Codex };
        Assert.Empty(e.Evaluate(a, Snapshot(80, Severity.Warning, T), T));
        Assert.Single(e.Evaluate(a, Snapshot(91, Severity.Warning, T), T));
        var claude = new AlertEngine { Thresholds = new AlertThresholds(90, 98) };
        Assert.Single(claude.Evaluate(Account(), Snapshot(80, Severity.Warning, T), T));
    }

    [Fact]
    public async Task TestUsageSessionHasNoCache()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var clock = new TestClock(T);
        var handler = new ClientHandler(index =>
        {
            string body = index == 0
                ? """{"five_hour":{"utilization":10,"resets_at":null}}"""
                : """{"five_hour":{"utilization":85,"resets_at":null}}""";
            var response = ClientHandler.Reply(200, body);
            response.Headers.CacheControl = new() { MaxAge = TimeSpan.FromHours(1) };
            return response;
        });
        using var http = new Http(handler);
        var endpoints = Endpoints.Test(home, new Uri("http://127.0.0.1:9090/"));
        var client = new UsageClient(http, endpoints, new FolderUsageCache(home, clock), clock);
        var stop = TestContext.Current.CancellationToken;
        var first = await client.Fetch(new Credential("first"), sharedFolder: null, stop);
        var second = await client.Fetch(new Credential("second"), sharedFolder: null, stop);

        Assert.Equal(new[] { endpoints.ClaudeUsage, endpoints.ClaudeUsage }, handler.Requests.Select(request => request.Address));
        Assert.Equal(10, first.Limits[0].Percent);
        Assert.Equal(85, second.Limits[0].Percent);
    }

    [Fact]
    public void TestWindowJitterDoesNotReAlert()
    {
        var e = new AlertEngine(); var a = Account();
        Assert.Single(e.Evaluate(a, Snapshot(85, Severity.Warning, T), T));
        foreach (double jitter in new[] { 0.4, -0.9, 1.1, -1.8, 60.0 })
            Assert.Empty(e.Evaluate(a, Snapshot(85, Severity.Warning, T.AddSeconds(jitter)), T));
        for (int i = 0; i < 200; i++) e.Evaluate(a, Snapshot(85, Severity.Warning, T.AddSeconds(60)), T);
        Assert.Empty(e.Evaluate(a, Snapshot(85, Severity.Warning, T.AddSeconds(60)), T));
        var rolled = T.AddDays(7);
        Assert.Single(e.Evaluate(a, Snapshot(85, Severity.Warning, rolled), T));
        Assert.Empty(e.Evaluate(a, Snapshot(85, Severity.Warning, rolled.AddSeconds(0.5)), T));
    }

    [Fact]
    public void TestMemoryPersistsAcrossRelaunch()
    {
        var e = new AlertEngine(); var a = Account();
        Assert.Single(e.Evaluate(a, Snapshot(97, Severity.Critical, T), T));
        var reborn = new AlertEngine(); reborn.RestoreMemory(e.WriteMemory());
        Assert.Empty(reborn.Evaluate(a, Snapshot(97, Severity.Critical, T.AddSeconds(1)), T));
        Assert.Single(new AlertEngine().Evaluate(a, Snapshot(97, Severity.Critical, T), T));
    }

    [Fact]
    public void TestAuthStatesNeverAlert()
    {
        var e = new AlertEngine(); var a = Account();
        for (int i = 0; i < 5; i++)
        {
            Assert.Empty(e.Evaluate(a, new AccountState.NeedsReauth(), T));
            Assert.Empty(e.Evaluate(a, new AccountState.NeedsSignIn(), T));
        }
    }

    [Fact]
    public void TestExtraUsageBurstFiresOnceThenReArmsWhenSpendingPauses()
    {
        var e = new AlertEngine(); var a = Account();
        Assert.Empty(Bursts(e.Evaluate(a, Spend(5000), T)));
        var fired = Assert.Single(Bursts(e.Evaluate(a, Spend(5250), T.AddSeconds(180))));
        Assert.Contains("$2.50", fired.Body); Assert.Contains("$52.50", fired.Body);
        Assert.Equal(new AlertGauge(6, null, null, "$52.50", "$800.00", "$2.50 just used"), fired.Gauge);
        Assert.Empty(Bursts(e.Evaluate(a, Spend(6000), T.AddSeconds(360))));
        Assert.Empty(Bursts(e.Evaluate(a, Spend(9000), T.AddSeconds(900))));
        Assert.Empty(Bursts(e.Evaluate(a, Spend(9000), T.AddSeconds(3000))));
        Assert.Single(Bursts(e.Evaluate(a, Spend(9100), T.AddSeconds(900).Add(AlertEngine.SpendBurstIdle).AddSeconds(1))));
    }

    [Fact]
    public void aNewBurstAlertsAfterTheClockWasSetBack()
    {
        var e = new AlertEngine();
        var a = Account();
        e.Evaluate(a, Spend(5000), T.AddHours(8));
        Assert.Single(Bursts(e.Evaluate(a, Spend(5250), T.AddHours(8).AddMinutes(3))));
        Assert.Single(Bursts(e.Evaluate(a, Spend(5300), T.AddMinutes(10))));
    }

    [Fact]
    public void TestExtraUsageBurstIgnoresMonthlyResetAndRespectsToggle()
    {
        var e = new AlertEngine(); var a = Account(); var t = T.AddSeconds(1_000_000);
        e.Evaluate(a, Spend(70000), t);
        Assert.Empty(Bursts(e.Evaluate(a, Spend(0), t.AddSeconds(60))));
        var fired = Assert.Single(Bursts(e.Evaluate(a, Spend(100), t.AddSeconds(120))));
        Assert.Contains("$1.00", fired.Body);
        var off = new AlertEngine { ExtraUsageAlerts = false };
        off.Evaluate(a, Spend(100), t);
        Assert.Empty(Bursts(off.Evaluate(a, Spend(5000), t.AddSeconds(60))));
    }

    [Fact]
    public void TestApiCriticalOverridesLowPercentThreshold()
    {
        var alert = Assert.Single(new AlertEngine().Evaluate(Account(), Snapshot(10, Severity.Critical, T), T));
        Assert.Equal(AlertLevel.Critical, alert.Level);
        Assert.Equal(10, alert.Gauge?.Percent); Assert.Equal(95, alert.Gauge?.Threshold);
    }

    [Fact]
    public void TestSpendWithNilLimitNeverAlerts() => Assert.Empty(new AlertEngine().Evaluate(Account(), Spend(100, null), T));
}
