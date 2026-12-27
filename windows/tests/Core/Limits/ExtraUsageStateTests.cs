namespace AgentsMonitor.Tests;

public sealed class ExtraUsageStateTests
{
    private static readonly DateTimeOffset FetchedAt = DateTimeOffset.Parse("2026-08-10T13:58:00Z");

    [Fact]
    public void OutOfCreditsKeepsTheReason()
    {
        var spend = UsageSnapshot.DecodeClaude(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "fixtures", "usage_extra_out_of_credits.json")), FetchedAt).Spend;
        Assert.NotNull(spend);
        Assert.False(spend.Enabled);
        Assert.False(spend.IsAlertable);
        Assert.Equal("out_of_credits", spend.DisabledReason);
        Assert.Equal("Off · out of credits", spend.StatusLabel);
    }

    [Fact]
    public void Labels()
    {
        static SpendInfo Spend(bool enabled, string? reason) => new(1234, null, 2, "USD", 0, Severity.Normal, enabled, reason);
        Assert.Equal("$12.34", Spend(true, null).StatusLabel);
        Assert.Equal("$12.34", Spend(true, "out_of_credits").StatusLabel);
        Assert.Null(Spend(true, "out_of_credits").DisabledReason);
        Assert.Equal("Off", Spend(false, null).StatusLabel);
        Assert.Equal("Off", Spend(false, "some_new_reason").StatusLabel);
    }

    [Fact]
    public void OlderFixtureWithoutReasonStillDecodes()
    {
        var spend = UsageSnapshot.DecodeClaude(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "fixtures", "usage_with_spend.json")), FetchedAt).Spend;
        Assert.NotNull(spend);
        Assert.Null(spend.DisabledReason);
    }
}

public sealed class NextPollDelayTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1000000);
    [Fact] public void NoResetUsesTheInterval()
    {
        Assert.Equal(600, AppStore.NextPollDelay(600, [], Now));
        Assert.Equal(600, AppStore.NextPollDelay(600, [Now.AddSeconds(-60)], Now));
    }
    [Fact] public void ResetBeforeTheNextPollPullsItIn() => Assert.Equal(315, AppStore.NextPollDelay(600, [Now.AddSeconds(300), Now.AddSeconds(9000)], Now));
    [Fact] public void NeverSoonerThanTheSharedCacheFloor() => Assert.Equal(185, AppStore.NextPollDelay(600, [Now.AddSeconds(80)], Now));
    [Fact] public void ResetAfterTheNextPollChangesNothing()
    {
        Assert.Equal(600, AppStore.NextPollDelay(600, [Now.AddSeconds(3600)], Now));
        Assert.Equal(120, AppStore.NextPollDelay(120, [Now.AddSeconds(80)], Now));
    }
}
