namespace AgentsMonitor.Tests;

public sealed class RetryAfterTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 20, 12, 0, 0, TimeSpan.Zero);
    private static CancellationToken Stop => TestContext.Current.CancellationToken;

    [Fact]
    public async Task AnAbsurdRetryAfterParksOneDay()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var folder = Path.Combine(home.UserHome, "work");
        var clock = new TestClock(Now);
        using var services = Services(home, clock, new ClientHandler(_ => Parked("300000000000")));

        var fault = await Assert.ThrowsAsync<UsageException>(() => services.Claude(new("fixture-value"), folder, Stop));
        Assert.Equal(UsageFault.RateLimited, fault.Fault);
        Assert.Equal(Json.Epoch(Now.AddDays(1)), SharedUsageCache.Read(SharedUsageCache.File(folder, home))?.ThrottledUntil);
    }

    [Fact]
    public async Task NoRequestUntilRetryAfterHasPassed()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var folder = Path.Combine(home.UserHome, "work");
        var clock = new TestClock(Now);
        var handler = new ClientHandler(i => i == 0 ? Parked("600") : ClientHandler.Reply(200, "{}"));
        using var services = Services(home, clock, handler);
        Task<UsageSnapshot> Ask() => services.Claude(new("fixture-value"), folder, Stop);

        await Assert.ThrowsAsync<UsageException>(Ask);
        clock.Advance(TimeSpan.FromSeconds(599));
        Assert.Equal(UsageFault.RateLimited, (await Assert.ThrowsAsync<UsageException>(Ask)).Fault);
        Assert.Single(handler.Requests);
        clock.Advance(TimeSpan.FromSeconds(2));
        await Ask();
        Assert.Equal(2, handler.Requests.Length);
    }

    [Theory]
    [InlineData(3600, true)]
    [InlineData(86400, true)]
    [InlineData(86401, false)]
    [InlineData(864000, false)]
    public void AParkFurtherAheadThanADayIsIgnored(int ahead, bool parks)
    {
        var entry = new SharedUsageCache.Entry(ThrottledUntil: Json.Epoch(Now) + ahead);
        SharedUsageCache.Decision expected = parks ? new SharedUsageCache.Decision.Throttled() : new SharedUsageCache.Decision.Fetch();

        Assert.Equal(expected, SharedUsageCache.Decide(entry, Now));
    }

    private static UsageServices Services(AppHome home, TimeProvider clock, HttpMessageHandler handler) =>
        new(home, Endpoints.Test(home, new("http://127.0.0.1:9090/")), new FolderUsageCache(home, clock), clock, handler);

    private static HttpResponseMessage Parked(string seconds)
    {
        var response = ClientHandler.Reply(429);
        response.Headers.TryAddWithoutValidation("Retry-After", seconds);
        return response;
    }
}
