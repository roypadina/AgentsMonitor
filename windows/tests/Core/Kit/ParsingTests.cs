namespace AgentsMonitor.Tests;

public sealed class ParsingTests
{
    internal static readonly DateTimeOffset FetchedAt = new(2026, 8, 1, 0, 0, 0, TimeSpan.Zero);

    [Fact]
    public void TestFixtureWithSpend()
    {
        var snapshot = UsageSnapshot.DecodeClaude(KitTestData.Fixture("usage_with_spend"), FetchedAt);

        Assert.Equal(3, snapshot.Limits.Count);
        Assert.Equal("session", snapshot.Limits[0].Kind);
        Assert.Equal(18, snapshot.Limits[0].Percent);
        Assert.Equal(Severity.Normal, snapshot.Limits[0].Severity);
        Assert.Equal("weekly_all", snapshot.Limits[1].Kind);
        Assert.Equal(81, snapshot.Limits[1].Percent);
        Assert.Equal(Severity.Warning, snapshot.Limits[1].Severity);
        Assert.Equal("weekly_scoped", snapshot.Limits[2].Kind);
        Assert.Equal(95, snapshot.Limits[2].Percent);
        Assert.Equal(Severity.Critical, snapshot.Limits[2].Severity);
        Assert.Equal("Fable", snapshot.Limits[2].Model);
        Assert.NotNull(snapshot.Limits[2].ResetsAt);

        Assert.Equal(95, snapshot.WorstPercent);
        Assert.Equal(Severity.Critical, snapshot.WorstSeverity);
        Assert.Equal("$728.60", snapshot.Spend?.UsedFormatted);
        Assert.Equal("$800.00", snapshot.Spend?.LimitFormatted);
    }

    [Fact]
    public void TestFixtureTeamNoSpend()
    {
        var snapshot = UsageSnapshot.DecodeClaude(KitTestData.Fixture("usage_team_no_spend"), FetchedAt);

        Assert.Equal(3, snapshot.Limits.Count);
        Assert.Equal(13, snapshot.WorstPercent);
        Assert.Null(snapshot.Spend?.LimitMinor);
        Assert.Equal(false, snapshot.Spend?.IsAlertable);
    }
}
