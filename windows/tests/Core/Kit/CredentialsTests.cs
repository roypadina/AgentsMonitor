using System.Text;
using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

public sealed class CredentialsTests
{
    [Fact]
    public void TestExpiresAtAcceptsBothMillisecondsAndSeconds()
    {
        var clock = new TestClock(KitTestData.At);
        double seconds = Json.Epoch(clock.GetUtcNow()) + 3600;
        double milliseconds = seconds * 1000;

        Assert.Equal(seconds, CredentialStore.ExpiresAtSeconds(milliseconds), tolerance: 0.001);
        Assert.Equal(seconds, CredentialStore.ExpiresAtSeconds(seconds), tolerance: 0.001);
    }

    [Fact]
    public void TestMergeCredentialsPreservesUnknownKeysAndWritesMillisecondExpiry()
    {
        var original = """
            {"claudeAiOauth":{"accessToken":"old-access","refreshToken":"old-refresh","expiresAt":1000,
             "subscriptionType":"max","scopes":["user:inference"]}}
            """u8.ToArray();
        var refreshed = new CredentialStore.RefreshResponse("new-access", "new-refresh", 3600);
        var now = KitTestData.At.AddMilliseconds(123.5);

        var merged = CredentialStore.MergeCredentials(original, refreshed, now);
        Assert.NotNull(merged);
        Assert.DoesNotContain('\n', Encoding.UTF8.GetString(merged));

        var root = Assert.IsType<JsonObject>(Json.Parse(merged));
        var oauth = Assert.IsType<JsonObject>(root["claudeAiOauth"]);
        Assert.Equal("new-access", Json.Str(oauth, "accessToken"));
        Assert.Equal("new-refresh", Json.Str(oauth, "refreshToken"));
        Assert.Equal("max", Json.Str(oauth, "subscriptionType"));
        var scopes = Assert.IsType<JsonArray>(oauth["scopes"]);
        Assert.Equal(new[] { "user:inference" }, scopes.Select(Json.Str));

        long expectedExpiry = (long)(Json.Epoch(now) * 1000) + 3600 * 1000;
        Assert.Equal(expectedExpiry, oauth["expiresAt"]?.GetValue<long>());
    }

    [Fact]
    public Task TestThrottleKeepsLastSnapshot() => OneThread.Run(() =>
    {
        using var dirs = new TestDirs();
        var store = KitStore.Create(dirs.Home(), new TestClock(KitTestData.At));
        var snapshot = new UsageSnapshot([new LimitInfo("weekly_all", 3, group: "weekly")], null, KitTestData.At);
        var until = KitTestData.At;

        var throttled = Assert.IsType<AccountState.Stale>(
            store.PreservingSnapshot(new AccountState.RateLimited(until), snapshot));
        Assert.Equal(3, throttled.Snapshot.Limits.FirstOrDefault()?.Percent);
        Assert.Contains("throttled", throttled.Error);

        var failed = Assert.IsType<AccountState.Stale>(
            store.PreservingSnapshot(new AccountState.Failed("boom"), snapshot));
        Assert.Contains("boom", failed.Error);
        return Task.CompletedTask;
    });

    [Fact]
    public Task TestAuthStatesAreNotSoftenedToStale() => OneThread.Run(() =>
    {
        using var dirs = new TestDirs();
        var store = KitStore.Create(dirs.Home(), new TestClock(KitTestData.At));
        var snapshot = new UsageSnapshot([], null, KitTestData.At);

        Assert.Equal(new AccountState.NeedsReauth(), store.PreservingSnapshot(new AccountState.NeedsReauth(), snapshot));
        Assert.Equal(new AccountState.NotLoggedIn(), store.PreservingSnapshot(new AccountState.NotLoggedIn(), snapshot));

        var limited = new AccountState.RateLimited(DateTimeOffset.FromUnixTimeSeconds(1));
        Assert.Equal(limited, store.PreservingSnapshot(limited, null));
        return Task.CompletedTask;
    });

    [Fact]
    public void TestBackoffLadderWalksAndResetsOnSuccess()
    {
        var ladder = new BackoffLadder();

        Assert.Equal(TimeSpan.FromMinutes(3), ladder.Advance());
        Assert.Equal(TimeSpan.FromMinutes(6), ladder.Advance());
        Assert.Equal(TimeSpan.FromMinutes(12), ladder.Advance());
        Assert.Equal(TimeSpan.FromMinutes(15), ladder.Advance());
        Assert.Equal(TimeSpan.FromMinutes(15), ladder.Advance());

        ladder.Reset();
        Assert.Equal(TimeSpan.FromMinutes(3), ladder.Advance());
    }
}
