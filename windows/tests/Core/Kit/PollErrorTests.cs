using System.Net.Sockets;
using System.Text;

namespace AgentsMonitor.Tests;

public sealed class PollErrorTests
{
    private static readonly DateTimeOffset At = KitTestData.At;
    private static readonly DateTimeOffset Soon = At.AddSeconds(60);
    private static readonly UsageSample Sample = UsageSample.From(Guid.NewGuid(), new UsageSnapshot([
        new LimitInfo("weekly_scoped", 40, model: "Fable", group: "weekly"),
        new LimitInfo("weekly_all", 82, Severity.Warning, group: "weekly"),
        new LimitInfo("session", 12, group: "session"),
    ], null, At), At);

    private static async Task<UsageException> TransportError(Exception error)
    {
        using var http = new Http(new ClientHandler(_ => throw error));
        using var request = new HttpRequestMessage(HttpMethod.Get, "https://example.invalid");

        return await Assert.ThrowsAsync<UsageException>(() => http.Send(request, TestContext.Current.CancellationToken));
    }

    [Fact]
    public async Task TestUsageErrorsReadAsPlainWords()
    {
        Assert.Equal("Can't reach Anthropic: timed out", (await TransportError(new TimeoutException())).Words("Anthropic"));
        Assert.Equal("Can't reach OpenAI: no internet connection",
            (await TransportError(new SocketException((int)SocketError.NetworkUnreachable))).Words("OpenAI"));
        Assert.Equal("Anthropic rejected the login", new UsageException(UsageFault.Unauthorized).Words("Anthropic"));
        Assert.Equal("Anthropic is limiting usage checks", new UsageException(UsageFault.RateLimited).Words("Anthropic"));
        Assert.Equal("OpenAI's servers are having problems", new UsageException(UsageFault.Http, 503).Words("OpenAI"));
        Assert.Equal("OpenAI didn't accept the usage check", new UsageException(UsageFault.Http, 404).Words("OpenAI"));
        Assert.Equal("Anthropic sent usage data this version can't read",
            new UsageException(UsageFault.Decode, detail: "keyNotFound(...)").Words("Anthropic"));
        Assert.Equal("Anthropic", Provider.Claude.Company());
        Assert.Equal("OpenAI", Provider.Codex.Company());
    }

    [Fact]
    public Task TestFailedPollKeepsSnapshotWithTheMessageAsIs() => OneThread.Run(() =>
    {
        using var dirs = new TestDirs();
        var store = KitStore.Create(dirs.Home(), new TestClock(At));
        var snapshot = new UsageSnapshot([], null, At);
        const string message = "Can't reach Anthropic: timed out";

        Assert.Equal(new AccountState.Stale(snapshot, message), store.PreservingSnapshot(new AccountState.Failed(message), snapshot));
        return Task.CompletedTask;
    });

    [Fact]
    public void TestHistorySampleBecomesRowsInDisplayOrder()
    {
        var snapshot = AppStore.LastKnownSnapshot(Sample, Soon);
        Assert.NotNull(snapshot);
        Assert.Equal(new[] { "Session", "Week", "Week · Fable" }, snapshot.Limits.Select(limit => limit.Label));
        Assert.Equal(new[] { 12, 82, 40 }, snapshot.Limits.Select(limit => limit.Percent));
        Assert.Equal(Severity.Warning, snapshot.Limits[1].Severity);
        Assert.Equal(Sample.Date, snapshot.FetchedAt);
        Assert.Null(AppStore.LastKnownSnapshot(null, Soon));
    }

    [Fact]
    public void TestSeedDropsWindowsThatResetSince()
    {
        var seeded = AppStore.LastKnownSnapshot(Sample, Sample.Date.AddHours(6));
        Assert.NotNull(seeded);
        Assert.Equal(new[] { "Week", "Week · Fable" }, seeded.Limits.Select(limit => limit.Label));
        Assert.Null(AppStore.LastKnownSnapshot(Sample, Sample.Date.AddDays(8)));

        const string body = """
            {"five_hour":{"utilization":90,"resets_at":"2027-01-15T10:00:00Z"},"seven_day":{"utilization":40,"resets_at":"2027-01-20T10:00:00Z"}}
            """;
        var fetched = new DateTimeOffset(2027, 1, 15, 8, 0, 0, TimeSpan.Zero);
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var now = fetched.AddHours(3);
        var cache = new FolderUsageCache(home, new TestClock(now));
        var folder = Path.Combine(home.UserHome, ".claude");
        SharedUsageCache.Write(new SharedUsageCache.Entry(Json.Epoch(fetched), body, 0), SharedUsageCache.File(folder, home));

        var fromCache = AppStore.LastKnownSnapshot(null, now, cache.Last(folder, null));
        Assert.NotNull(fromCache);
        Assert.Equal(new[] { "Week" }, fromCache.Limits.Select(limit => limit.Label));
    }

    [Fact]
    public void TestSampleResetTimesDropAWeekThatResetSince()
    {
        var week = new LimitInfo("weekly_all", 90, Severity.Warning, At.AddHours(1));
        var session = new LimitInfo("session", 10, resetsAt: At.AddHours(4));
        var sample = UsageSample.From(Guid.NewGuid(), new UsageSnapshot([week, session], null, At), At);
        var stored = UsageSample.Read(Json.Parse(Json.Bytes(sample.Write())));
        Assert.NotNull(stored);

        var seeded = AppStore.LastKnownSnapshot(stored, At.AddHours(2));
        Assert.NotNull(seeded);
        Assert.Equal(new[] { "Session" }, seeded.Limits.Select(limit => limit.Label));
        Assert.Equal(session.ResetsAt, seeded.Limits.FirstOrDefault()?.ResetsAt);

        string old = $$$"""{"t":1800000000,"id":"{{{Json.Id(Guid.NewGuid())}}}","p":{"Week":90}}""";
        var oldSample = UsageSample.Read(Json.Parse(old));
        Assert.NotNull(oldSample);
        Assert.Null(oldSample.Resets);
    }

    [Fact]
    public void TestMenuBarIgnoresOldStaleNumbers()
    {
        var snapshot = new UsageSnapshot([], null, At);
        var stale = new AccountState.Stale(snapshot, "x");

        Assert.NotNull(TrayModel.MenuBarSnapshot(stale, snapshot.FetchedAt.AddSeconds(600)));
        Assert.Null(TrayModel.MenuBarSnapshot(stale, snapshot.FetchedAt.AddHours(2)));
        Assert.NotNull(TrayModel.MenuBarSnapshot(new AccountState.Ok(snapshot), snapshot.FetchedAt.AddDays(1)));
    }

    [Fact]
    public void TestUndecodableCacheFallsBackToHistory()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var cache = new FolderUsageCache(home, new TestClock(Soon));
        var folder = Path.Combine(home.UserHome, ".claude");
        SharedUsageCache.Write(new SharedUsageCache.Entry(Sample.T + 60, "not json", 0), SharedUsageCache.File(folder, home));

        var seeded = AppStore.LastKnownSnapshot(Sample, Soon, cache.Last(folder, null));
        Assert.NotNull(seeded);
        Assert.Equal(3, seeded.Limits.Count);
    }

    [Fact]
    public void TestCodexCodeReviewLabelRoundTrips()
    {
        var limit = new LimitInfo("code_review", 5);
        var back = UsageSample.From(Guid.NewGuid(), new UsageSnapshot([limit], null, At), At).ToSnapshot();

        Assert.Equal(new[] { "code_review" }, back.Limits.Select(row => row.Kind));
        Assert.Equal(new[] { limit.Label }, back.Limits.Select(row => row.Label));
    }

    [Fact]
    public async Task TestUnmappedTransportErrorReadsMidSentence()
    {
        var error = await TransportError(new Exception("The network did a thing."));

        // Swift shows the system's sentence. .NET puts parts of the answer into some of these, so here it is a general one.
        Assert.DoesNotContain("did a thing", error.Words("OpenAI"));
        Assert.Matches("^Can't reach OpenAI: [a-z].*[^.]$", error.Words("OpenAI"));
    }

    [Fact]
    public void TestNewerCacheBodyWinsOverHistory()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var cache = new FolderUsageCache(home, new TestClock(Soon));
        var folder = Path.Combine(home.UserHome, ".claude");
        var file = SharedUsageCache.File(folder, home);
        var body = Encoding.UTF8.GetString(KitTestData.Fixture("usage_with_spend"));

        SharedUsageCache.Write(new SharedUsageCache.Entry(Sample.T + 60, body, 0), file);
        var fromCache = AppStore.LastKnownSnapshot(Sample, Soon, cache.Last(folder, null));
        Assert.NotNull(fromCache);
        Assert.NotNull(fromCache.Spend);
        Assert.Equal(DateTimeOffset.FromUnixTimeSeconds((long)Sample.T + 60), fromCache.FetchedAt);

        SharedUsageCache.Write(new SharedUsageCache.Entry(Sample.T - 60, body, 0), file);
        var fromHistory = AppStore.LastKnownSnapshot(Sample, Soon, cache.Last(folder, null));
        Assert.NotNull(fromHistory);
        Assert.Null(fromHistory.Spend);

        SharedUsageCache.Write(new SharedUsageCache.Entry(ThrottledUntil: Sample.T), file);
        Assert.NotNull(AppStore.LastKnownSnapshot(Sample, Soon, cache.Last(folder, null)));
    }

    [Fact]
    public void TestStaleStateNeverAlerts()
    {
        using var dirs = new TestDirs();
        var engine = new AlertEngine();
        var account = KitTestData.Local(dirs.Home(), "Test");
        var snapshot = Sample.ToSnapshot();

        Assert.Empty(engine.Evaluate(account, new AccountState.Stale(snapshot, "x"), At));
        Assert.NotEmpty(engine.Evaluate(account, new AccountState.Ok(snapshot), At));
    }

    [Fact]
    public async Task TestClaudeEmailReadsOauthAccount()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var dir = home.UserHome;
        var clock = new TestClock(At);
        var profiles = new ClaudeProfiles(home, new LoginFiles(home, clock), clock);

        Assert.Null(await profiles.Email(dir, look: true, TestContext.Current.CancellationToken));
        KitTestData.WriteLoginFile(Path.Combine(dir, ".claude.json"), """{"oauthAccount":{"emailAddress":"a@example.com"}}""", clock);
        Assert.Equal("a@example.com", await profiles.Email(dir, look: true, TestContext.Current.CancellationToken));
    }

    [Fact]
    public async Task TestClaudeEmailFallsBackToHomeFileForDefaultDir()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var dir = Directory.CreateDirectory(Path.Combine(home.UserHome, ".claude")).FullName;
        var clock = new TestClock(At);
        var profiles = new ClaudeProfiles(home, new LoginFiles(home, clock), clock);

        KitTestData.WriteLoginFile(Path.Combine(home.UserHome, ".claude.json"), """{"oauthAccount":{"emailAddress":"c@example.com"}}""", clock);
        Assert.Equal("c@example.com", await profiles.Email(dir, stop: TestContext.Current.CancellationToken));
        Assert.Null(await profiles.Email(Path.Combine(home.UserHome, ".claude-x"), stop: TestContext.Current.CancellationToken));
    }
}
