namespace AgentsMonitor.Tests;

public sealed class CodexParsingTests
{
    private static readonly DateTimeOffset FetchedAt = DateTimeOffset.FromUnixTimeSeconds(1_788_500_000);

    [Fact]
    public void TestTeamFixtureMapsOntoSessionAndWeekly()
    {
        var snapshot = OpenAI.Decode(KitTestData.Fixture("codex_usage_team"), FetchedAt);

        Assert.Equal(2, snapshot.Limits.Count);
        Assert.Equal("session", snapshot.Limits[0].Kind);
        Assert.Equal(40, snapshot.Limits[0].Percent);
        Assert.Equal("Session", snapshot.Limits[0].Label);
        Assert.Equal(TimeSpan.FromSeconds(18_000), snapshot.Limits[0].WindowLength);
        Assert.Equal(Severity.Normal, snapshot.Limits[0].Severity);
        Assert.Equal("weekly_all", snapshot.Limits[1].Kind);
        Assert.Equal(96, snapshot.Limits[1].Percent);
        Assert.Equal("Week", snapshot.Limits[1].Label);
        Assert.Equal(TimeSpan.FromSeconds(604_800), snapshot.Limits[1].WindowLength);
        Assert.Equal(Severity.Critical, snapshot.Limits[1].Severity);

        Assert.Equal(DateTimeOffset.FromUnixTimeSeconds(1_788_774_876), snapshot.Limits[1].ResetsAt);
        Assert.Null(snapshot.Spend);
        Assert.Equal(96, snapshot.WorstPercent);
        Assert.Equal(96, snapshot.BlockingPercent);
    }

    [Fact]
    public void TestCountdownUsedWhenNoAbsoluteReset()
    {
        var snapshot = OpenAI.Decode(
            """{"rate_limit":{"primary_window":{"used_percent":80,"limit_window_seconds":18000,"reset_after_seconds":600}}}"""u8,
            FetchedAt);

        var limit = Assert.Single(snapshot.Limits);
        Assert.Equal(Severity.Warning, limit.Severity);
        Assert.Equal(FetchedAt.AddSeconds(600), limit.ResetsAt);
    }

    [Fact]
    public void TestPastResetIsNulled()
    {
        var snapshot = OpenAI.Decode(
            """{"rate_limit":{"primary_window":{"used_percent":10,"limit_window_seconds":18000,"reset_at":1000}}}"""u8,
            FetchedAt);

        Assert.Null(snapshot.Limits[0].ResetsAt);
    }

    [Fact]
    public void TestEmptyPayloadYieldsNoLimits()
    {
        var snapshot = OpenAI.Decode("{}"u8, FetchedAt);

        Assert.Empty(snapshot.Limits);
        Assert.Equal(0, snapshot.WorstPercent);
    }

    [Fact]
    public void TestCodeReviewWindowDecodesWhenPresent()
    {
        var snapshot = OpenAI.Decode(
            """{"rate_limit":{},"code_review_rate_limit":{"used_percent":5,"limit_window_seconds":3600,"reset_at":1788774876}}"""u8,
            FetchedAt);

        Assert.Equal(new[] { "code_review" }, snapshot.Limits.Select(limit => limit.Kind));
        Assert.Equal(TimeSpan.FromSeconds(3600), snapshot.Limits[0].WindowLength);
        Assert.Null(snapshot.BlockingPercent);
    }

    [Fact]
    public void TestOldDefaultCardSizesMoveToTheNewLook()
    {
        var old = Look.Read(Json.Parse("""{"cardGap":8,"cardPadding":9,"cardRadius":8,"popoverWidth":340}"""));
        Assert.NotNull(old);
        Assert.Equal(new[] { 6, 11, 15, 420 }, new[] { old.CardGap, old.CardPadding, old.CardRadius, old.PopoverWidth });

        var chosen = Look.Read(Json.Parse("""{"cardGap":3,"cardPadding":9,"cardRadius":0}"""));
        Assert.NotNull(chosen);
        Assert.Equal(new[] { 3, 11, 0 }, new[] { chosen.CardGap, chosen.CardPadding, chosen.CardRadius });

        var again = old with { CardRadius = 8 };
        Assert.Equal(8, Look.Read(Json.Parse(Json.Bytes(again.Write())))?.CardRadius);
    }

    [Fact]
    public void TestWeeklyOnlyPlanIsAWeekNotASession()
    {
        var snapshot = OpenAI.Decode(
            """{"rate_limit":{"primary_window":{"used_percent":37,"limit_window_seconds":604800,"reset_at":1788774876},"secondary_window":null}}"""u8,
            FetchedAt);

        Assert.Equal(new[] { "weekly_all" }, snapshot.Limits.Select(limit => limit.Kind));
        Assert.Equal("Week", snapshot.Limits[0].Label);
        Assert.Equal("7d", snapshot.Limits[0].ShortTag);
        Assert.Equal(37, snapshot.BlockingPercent);
    }

    [Fact]
    public void TestMonthlyWindowBlocksAndSurvivesHistory()
    {
        var snapshot = OpenAI.Decode(
            """{"rate_limit":{"primary_window":{"used_percent":100,"limit_window_seconds":2592000,"reset_at":1788774876}}}"""u8,
            FetchedAt);

        Assert.Equal(new[] { "Month" }, snapshot.Limits.Select(limit => limit.Label));
        Assert.Equal(100, snapshot.BlockingPercent);
        Assert.Equal(new[] { "30d" }, snapshot.CompactLimits.Select(limit => limit.ShortTag));
        var back = UsageSample.From(Guid.NewGuid(), snapshot, FetchedAt).ToSnapshot();
        Assert.Equal(new[] { "monthly" }, back.Limits.Select(limit => limit.Kind));
    }

    [Fact]
    public void TestWindowWithoutLengthAndTwinWindows()
    {
        var bare = OpenAI.Decode(
            """{"rate_limit":{"primary_window":{"used_percent":1},"secondary_window":{"used_percent":2}}}"""u8, FetchedAt);
        Assert.Equal(new[] { "session", "weekly_all" }, bare.Limits.Select(limit => limit.Kind));

        var twins = OpenAI.Decode(
            """{"rate_limit":{"primary_window":{"used_percent":10,"limit_window_seconds":604800},"secondary_window":{"used_percent":60,"limit_window_seconds":604800}}}"""u8,
            FetchedAt);
        Assert.Equal(new[] { 60 }, twins.Limits.Select(limit => limit.Percent));
    }

    [Fact]
    public Task TestMenuBarSessionFallsBackToTheOnlyWindow() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var codex = KitTestData.Local(home, "x", Provider.Codex);
        var snapshot = new UsageSnapshot([new LimitInfo("weekly_all", 37)], null, FetchedAt);
        var clock = new TestClock(FetchedAt);
        var store = KitStore.Create(home, clock, new Dictionary<Guid, UsageSnapshot?> { [codex.Id] = snapshot });
        try
        {
            await store.SetAccounts([codex], []);
            store.Settings = store.Settings with { Look = new Look { NumberSource = LimitSource.Session, MarkSource = LimitSource.Session } };
            await store.Refresh();
            var tray = TrayModel.MenuBarModel(store.Accounts, store.States, store.Settings, clock.GetUtcNow());

            Assert.Equal(37, tray.Number);
            Assert.Equal(new[] { 37 }, tray.Marks.Select(mark => mark.Percent));
        }
        finally { await store.Stop(); }
    });

    [Fact]
    public void TestInvalidPayloadThrows() =>
        Assert.Throws<UsageException>(() => OpenAI.Decode("[]"u8, FetchedAt));
}
