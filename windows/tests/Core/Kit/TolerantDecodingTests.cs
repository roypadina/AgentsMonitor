using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

public sealed class TolerantDecodingTests
{
    [Fact]
    public void TestFallbackWindowsWhenLimitsArrayRemoved()
    {
        var usage = Assert.IsType<JsonObject>(Json.Parse(KitTestData.Fixture("usage_with_spend")));
        usage.Remove("limits");
        var snapshot = UsageSnapshot.DecodeClaude(Json.Bytes(usage), ParsingTests.FetchedAt);

        Assert.NotEmpty(snapshot.Limits);
        Assert.Contains(snapshot.Limits, limit => limit.Kind == "five_hour");
    }

    [Fact]
    public void TestUtilizationClampsTo100()
    {
        var snapshot = UsageSnapshot.DecodeClaude(
            """{"five_hour":{"utilization":150,"resets_at":null}}"""u8, KitTestData.At);

        Assert.Equal(100, snapshot.Limits.FirstOrDefault()?.Percent);
    }

    [Fact]
    public void TestWindowWithPastResetsAtIsNulled()
    {
        var snapshot = UsageSnapshot.DecodeClaude(
            """{"five_hour":{"utilization":10,"resets_at":"2000-01-01T00:00:00.000000+00:00"}}"""u8, KitTestData.At);

        Assert.Null(snapshot.Limits.FirstOrDefault()?.ResetsAt);
    }
}
