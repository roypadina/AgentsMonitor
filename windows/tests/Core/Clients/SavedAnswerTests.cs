namespace AgentsMonitor.Tests;

/// <summary>What the account shows from the answer saved in the cache. The same cases as `SavedAnswerTests` in Swift.</summary>
public sealed class SavedAnswerTests : IDisposable
{
    private static readonly DateTimeOffset Now = new(2026, 12, 20, 12, 0, 0, TimeSpan.Zero);
    private readonly TestDirs dirs = new();
    private readonly AppHome home;
    private readonly string folder;

    public SavedAnswerTests() => folder = Path.Combine((home = dirs.Home()).UserHome, ".claude");
    public void Dispose() => dirs.Dispose();

    [Fact]
    public async Task aSavedAnswerIsNotUsedOnceALimitStartedAgain()
    {
        var handler = new ClientHandler(_ => ClientHandler.Reply(200, Body(0, Now.AddHours(5))));
        Save(Body(96, Now.AddSeconds(-10)), age: 60);
        var asked = Assert.IsType<AccountState.Ok>(await State(handler));
        Assert.Equal(0, asked.Snapshot.Limits[0].Percent);
        Assert.Single(handler.Requests);

        // The server may lag: an answer read after the reset counts, whatever time it names.
        Save(Body(7, Now.AddSeconds(-90)), age: 60);
        var lagging = Assert.IsType<AccountState.Ok>(await State(handler));
        Assert.Equal(7, lagging.Snapshot.Limits[0].Percent);
        Assert.Single(handler.Requests);
    }

    [Fact]
    public async Task aSavedAnswerKeepsItsOwnTime()
    {
        Save(Body(20, Now.AddHours(1)), age: 100);
        var ok = Assert.IsType<AccountState.Ok>(await State(new ClientHandler(_ => ClientHandler.Reply(500))));
        Assert.Equal(Now.AddSeconds(-100), ok.Snapshot.FetchedAt);
    }

    [Fact]
    public async Task numbersShownDuringAWaitAreLastKnown()
    {
        var handler = new ClientHandler(_ => ClientHandler.Reply(200, "{}"));
        Save(Body(96, Now.AddSeconds(-10)), age: 7200, parkedFor: 600);
        var stale = Assert.IsType<AccountState.Stale>(await State(handler));
        Assert.Equal(["weekly_all"], stale.Snapshot.Limits.Select(l => l.Kind));  // the session has started again since
        Assert.Equal(Now.AddHours(-2), stale.Snapshot.FetchedAt);
        Assert.StartsWith("Usage API throttled — retrying ", stale.Error);
        Assert.Empty(handler.Requests);
    }

    private static string Body(int percent, DateTimeOffset reset) =>
        $$"""{"limits":[{"kind":"session","percent":{{percent}},"resets_at":"{{reset:yyyy-MM-ddTHH:mm:ssZ}}"},{"kind":"weekly_all","percent":40,"resets_at":"2099-01-01T00:00:00Z"}]}""";

    private void Save(string body, int age, int parkedFor = 0) => SharedUsageCache.Write(
        new(Json.Epoch(Now) - age, body, parkedFor == 0 ? 0 : Json.Epoch(Now) + parkedFor), SharedUsageCache.File(folder, home));

    /// <summary>The state the account gets, as the poll makes it.</summary>
    private async Task<AccountState> State(ClientHandler handler)
    {
        var clock = new TestClock(Now);
        using var services = new UsageServices(home, Endpoints.Test(home, new("http://127.0.0.1:9090/")), new FolderUsageCache(home, clock), clock, handler);
        try { return new AccountState.Ok(await services.Claude(new("fixture-value"), folder, TestContext.Current.CancellationToken)); }
        catch (Exception e) { return AppStore.StateForError(e, KitTestData.Local(home, "Work"), Now); }
    }
}
