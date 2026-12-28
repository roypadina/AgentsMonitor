using System.Text.Json.Nodes;
using C = AgentsMonitor.SharedUsageCache;

namespace AgentsMonitor.Tests;

public sealed class SharedUsageCacheTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1_000_000);

    [Fact]
    public void TestFileNameMatchesClaudeUsageScript()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();

        Assert.Equal(".claude-work2.usage.json", Path.GetFileName(C.File(Path.Combine(home.UserHome, ".claude-work2") + "/", home)));
        Assert.Equal(".claude.usage.json", Path.GetFileName(C.File(Path.Combine(home.UserHome, ".claude"), home)));
    }

    [Fact]
    public void TestFreshBodyIsReusedStaleBodyRefetched()
    {
        double t = Json.Epoch(Now);

        Assert.Equal(new C.Decision.Use("B"), C.Decide(new C.Entry(t - 60, "B", 0), Now));
        Assert.Equal(new C.Decision.Fetch(), C.Decide(new C.Entry(t - 200, "B", 0), Now));
        Assert.Equal(new C.Decision.Fetch(), C.Decide(null, Now));
    }

    [Fact]
    public void TestThrottleParksEveryReader()
    {
        double t = Json.Epoch(Now);

        Assert.Equal(new C.Decision.LastKnown(), C.Decide(new C.Entry(t - 5000, "B", t + 10), Now));
        Assert.Equal(new C.Decision.Throttled(), C.Decide(new C.Entry(null, null, t + 10), Now));
        Assert.Equal(new C.Decision.Fetch(), C.Decide(new C.Entry(null, null, t - 1), Now));
    }

    [Fact]
    public void TestRoundTripAndLock()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        string file = C.File(Path.Combine(dirs.New(), ".claude3"), home);
        var entry = new C.Entry(1, "{}", 2);
        C.Write(entry, file);
        Assert.Equal(entry, C.Read(file));

        var json = Assert.IsType<JsonObject>(Json.Parse(File.ReadAllBytes(file)));
        Assert.Equal(new[] { "body", "fetched_at", "throttled_until" }, json.Select(pair => pair.Key).Order(StringComparer.Ordinal));

        var clock = new TestClock(DateTimeOffset.UtcNow);
        Assert.True(C.TryLock(file, clock.GetUtcNow()));
        Assert.False(C.TryLock(file, clock.GetUtcNow()));
        clock.Advance(TimeSpan.FromSeconds(60));
        Assert.True(C.TryLock(file, clock.GetUtcNow()));
        C.Unlock(file);
        Assert.True(C.TryLock(file, clock.GetUtcNow()));
        C.Unlock(file);
    }
}
