using System.Text;

namespace AgentsMonitor.Tests;

public sealed class LimitResetTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1798300000);
    private static UsageSnapshot Decode(string json) => UsageSnapshot.DecodeClaude(Encoding.UTF8.GetBytes(json), Now);

    [Fact] public void RecordedReplyKeepsOnlyGrantsWithResetsLeft()
    {
        var snapshot = UsageSnapshot.DecodeClaude(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "fixtures", "usage_limit_resets.json")), Now);
        var reset = Assert.Single(snapshot.Resets);
        Assert.Equal("launch-2610-fable-6mo", reset.Id);
        Assert.Equal(1, reset.Left);
        Assert.True(reset.UsableNow);
        Assert.Equal(DateTimeOffset.Parse("2027-03-09T07:59:00Z"), reset.ExpiresAt);
        Assert.NotEmpty(snapshot.Limits);
    }
    [Fact] public void PausedGrantIsNotUsableAndSoonestExpiryComesFirst()
    {
        var resets = Decode("""{"cedar_ember":{"grants":[{"id":"late","resets_left":1,"usable_now":true,"ends_at":"2027-06-01T00:00:00+00:00"},{"id":"paused","resets_left":2,"usable_now":true,"paused":true,"ends_at":"2027-01-01T00:00:00+00:00"}]}}""").Resets;
        Assert.Equal(new[] { "paused", "late" }, resets.Select(x => x.Id));
        Assert.False(resets[0].UsableNow);
        Assert.Equal("Limit reset", resets[0].Label);
    }
    [Fact] public void MissingOrMalformedBlockIsEmptyNotAnError()
    {
        foreach (var block in new[] { "null", "{\"grants\":[{\"id\":3,\"resets_left\":\"x\"}]}", "\"weird\"" })
            Assert.Empty(Decode("{\"five_hour\":{\"utilization\":10,\"resets_at\":null},\"cedar_ember\":" + block + "}").Resets);
        Assert.Empty(Decode("""{"five_hour":{"utilization":10,"resets_at":null}}""").Resets);
    }
}
