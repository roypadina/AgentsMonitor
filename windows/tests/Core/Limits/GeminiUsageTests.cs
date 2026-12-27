using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace AgentsMonitor.Tests;

public sealed class GeminiUsageTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1798300000);
    private const string Groups = """
    "groups":[{"name":"Gemini Models","buckets":[{"id":"g5","name":"5-hour limit","window":"5h","remaining_fraction":0.75,"reset_time":"2026-12-26T18:00:00Z"},{"id":"gw","name":"Weekly limit","window":"weekly","remaining_fraction":0.4,"reset_time":"2026-12-30T08:00:00.000Z"}]},{"name":"Claude and GPT models","buckets":[{"name":"5-hour limit","window":"18000s","remaining_fraction":1,"reset_time":"2026-12-26T18:00:00Z"},{"name":"Weekly limit","window":"604800s","remaining_fraction":0.1}]}]
    """;
    private static UsageSnapshot Decode(string json) => Gemini.Decode(Encoding.UTF8.GetBytes(json), Now);
    private static UsageSnapshot One(string bucket, string group = "Gemini Models") => Decode("{\"groups\":[{\"name\":\"" + group + "\",\"buckets\":[" + bucket + "]}]}");

    [Fact] public void TwoGroupsEachWithItsOwnWindows()
    {
        var s = Decode("{" + Groups + "}");
        Assert.Equal(new[] { "Session", "Week", "Session · Claude and GPT", "Week · Claude and GPT" }, s.Limits.Select(x => x.Label));
        Assert.Equal(new[] { 25, 60, 0, 90 }, s.Limits.Select(x => x.Percent));
        Assert.Equal(new[] { 18000d, 604800d, 18000d, 604800d }, s.Limits.Select(x => x.WindowLength.TotalSeconds));
        Assert.Equal(DateTimeOffset.Parse("2026-12-30T08:00:00Z"), s.Limits[1].ResetsAt);
        Assert.Null(s.Limits[3].ResetsAt);
        Assert.Equal(60, s.BlockingPercent);
        Assert.Empty(s.Notes);
        var restored = UsageSample.From(Guid.NewGuid(), s, Now).ToSnapshot();
        Assert.True(s.Limits.Select(l => l.Id).ToHashSet().SetEquals(restored.Limits.Select(l => l.Id)));
    }
    [Fact] public void AnyWrapper()
    {
        foreach (var json in new[] { "{\"usage\":{" + Groups + "}}", "[{\"type\":\"result\",\"data\":{\"quota\":{" + Groups + "}}}]", JsonSerializer.Serialize(new { response = "{" + Groups + "}" }) }) Assert.Equal(4, Decode(json).Limits.Count);
    }
    [Fact] public void OnlyNothingLeftIsFull()
    {
        Assert.Equal(new[] { 100 }, One("""{"window":"5h","remaining_fraction":0}""").Limits.Select(x => x.Percent));
        Assert.Equal(new[] { 99 }, One("""{"window":"5h","remaining_fraction":0.001}""").Limits.Select(x => x.Percent));
    }
    [Fact] public void UnknownValuesAreNeverNumbers()
    {
        foreach (var bad in new[] { "", ",\"remaining_fraction\":null", ",\"remaining_fraction\":true", ",\"remaining_fraction\":\"0.5\"", ",\"remaining_fraction\":63", ",\"remaining_fraction\":-1" })
        {
            var s = One("{\"window\":\"5h\",\"remaining_fraction\":0.5},{\"window\":\"weekly\"" + bad + "}");
            Assert.Equal(new[] { "Session" }, s.Limits.Select(x => x.Label));
            Assert.Equal(new[] { "Week: Google sends no number for it now." }, s.Notes);
            Assert.Throws<UsageException>(() => One("{\"window\":\"weekly\"" + bad + "}"));
        }
    }
    [Fact] public void AmountWithoutAShareIsALineNotAPercent()
    {
        var s = One("""{"window":"weekly","remaining_amount":"12"}""", "Claude and GPT models");
        Assert.Empty(s.Limits);
        Assert.Equal(new[] { "Week · Claude and GPT: 12 left. Google sends no percent for it." }, s.Notes);
        Assert.Throws<UsageException>(() => One("""{"window":"weekly","remaining_amount":"plenty"}"""));
    }
    [Fact] public void ChangedShapes()
    {
        foreach (var json in new[] { "", "{}", "[]", "null", "7", "not json", "{\"groups\":[]}", "{\"groups\":{\"a\":1}}", "{\"groups\":[{\"name\":\"Gemini\"}]}", "{\"groups\":[{\"name\":\"Gemini\",\"buckets\":[{\"window\":\"5h\",\"disabled\":true,\"remaining_fraction\":0.5}]}]}", "{\"groups\":[{\"buckets\":[1,2]}]}" }) Assert.Throws<UsageException>(() => Decode(json));
        Assert.Equal(new[] { 50 }, One("""{"window":"5h","remainingFraction":0.5,"resetTime":"2026-12-26T18:00:00Z"}""").Limits.Select(x => x.Percent));
        Assert.Equal(new[] { "Sprint Limit" }, One("""{"window":"FORTNIGHT","name":"Sprint limit","remaining_fraction":0.5}""").Limits.Select(x => x.Label));
        Assert.Null(One("""{"window":"5h","remaining_fraction":0.5,"reset_time":"2026-12-01T00:00:00Z"}""").Limits[0].ResetsAt);
        Assert.Equal(new[] { 80 }, One("""{"window":"5h","remaining_fraction":0.5},{"window":"5h","remaining_fraction":0.2}""").Limits.Select(x => x.Percent));
    }

    [Fact(Skip = "The stand-in executable is a POSIX script.", SkipWhen = nameof(GeminiToolFixture.IsWindows), SkipType = typeof(GeminiToolFixture))]
    public async Task GoodRunGetsOnlyTheUsageCommandAndNoUpdate()
    {
        using var tool = new GeminiToolFixture();
        var result = await tool.Run("""
            [ "$*" = "usage --json" ] && [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ] && [ -z "$(/bin/ls)" ] && [ -z "$(/bin/cat)" ] || exit 9
            """ + "\n" + GeminiToolFixture.Good);
        var snapshot = result.Snapshot;
        Assert.NotNull(snapshot);
        Assert.Equal([50], snapshot.Limits.Select(l => l.Percent));
    }

    [Fact(Skip = "The stand-in executable is a POSIX script.", SkipWhen = nameof(GeminiToolFixture.IsWindows), SkipType = typeof(GeminiToolFixture))]
    public async Task EveryFailureHasItsReason()
    {
        using var tool = new GeminiToolFixture();
        Assert.Equal(GeminiFault.ToolMissing, (await tool.Missing()).Fault);
        (string Script, GeminiFault Expected)[] cases = [
            ("echo 'Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.' >&2; exit 1", GeminiFault.SignedOut),
            ("echo 'authentication required' >&2; exit 1", GeminiFault.SignedOut),
            ("exit 2", GeminiFault.ApiKeyLogin),
            ("echo boom >&2; exit 1", GeminiFault.Failed),
            ("kill -9 $$", GeminiFault.Failed),
            ("""echo '{"new":"shape"}'""", GeminiFault.Unreadable),
            ("true", GeminiFault.Unreadable),
        ];
        foreach (var (script, expected) in cases)
            Assert.Equal(expected, (await tool.Run(script)).Fault);
    }

    [Fact(Skip = "The stand-in executable is a POSIX script.", SkipWhen = nameof(GeminiToolFixture.IsWindows), SkipType = typeof(GeminiToolFixture))]
    public async Task ASlowOrEndlessToolIsStopped()
    {
        using var tool = new GeminiToolFixture();
        var start = Stopwatch.StartNew();
        var slow = await tool.TimeOut("""
            trap '' TERM
            : > "$USERPROFILE/ready"
            while :; do /bin/sleep 0.1; done
            """);
        var child = await tool.Run("/bin/sleep 8 & exit 1");
        var endless = await tool.Run("/usr/bin/yes");
        Assert.Multiple(
            () => Assert.Equal(GeminiFault.TimedOut, slow.Fault),
            () => Assert.Equal(GeminiFault.Failed, child.Fault),
            () => Assert.Equal(GeminiFault.Unreadable, endless.Fault),
            () => Assert.True(start.Elapsed < TimeSpan.FromSeconds(6), $"Finished after {start.Elapsed.TotalSeconds:F2} seconds."));
    }

    [Fact(Skip = "The symlink fixture requires permission to create symbolic links.", SkipWhen = nameof(GeminiToolFixture.IsWindows), SkipType = typeof(GeminiToolFixture))]
    public void ToolPathSkipsAnAppsOwnCopy()
    {
        using var tool = new GeminiToolFixture();
        var home = tool.Home();
        var bundled = GeminiToolFixture.Tool(home, "Gemini.app", "Contents", "Helpers", "agy.exe");
        File.WriteAllText(bundled, "");
        var linkedCandidate = GeminiToolFixture.Tool(home, "AppData", "Local", "Microsoft", "WinGet", "Links", "agy.exe");
        File.CreateSymbolicLink(linkedCandidate, bundled);
        Assert.Null(GeminiRunner.ToolPath(home));

        var standalone = GeminiToolFixture.Tool(home, ".local", "bin", "agy.exe");
        File.WriteAllText(standalone, "standalone");
        var resolved = Assert.IsType<string>(GeminiRunner.ToolPath(home));
        Assert.EndsWith(Path.Combine(".local", "bin", "agy.exe"), resolved, StringComparison.Ordinal);
        Assert.Equal("standalone", File.ReadAllText(resolved));
    }

    [Fact]
    public async Task AsksAtACalmPaceAndOnceAtATime()
    {
        var clock = new TestClock(Now);
        var good = new UsageSnapshot([], null, Now);
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var calls = 0;
        var client = new GeminiRunner(clock, async () =>
        {
            if (Interlocked.Increment(ref calls) != 1)
            {
                // Swift passes a future time to the cache check and records completion on the real clock.
                clock.Advance(Now - clock.GetUtcNow());
                return good;
            }
            started.SetResult();
            await release.Task;
            return GeminiFault.SignedOut;
        });
        var stop = TestContext.Current.CancellationToken;
        var first = client.Usage(false, stop);
        await started.Task.WaitAsync(TimeSpan.FromSeconds(10), stop);
        var second = client.Usage(false, stop);
        release.SetResult();
        await Task.WhenAll(first, second);
        Assert.Equal(1, Volatile.Read(ref calls));

        await client.Usage(false, stop);
        Assert.Equal(1, Volatile.Read(ref calls));
        clock.Advance(TimeSpan.FromSeconds(130));
        await client.Usage(false, stop);
        Assert.Equal(2, Volatile.Read(ref calls));
        clock.Advance(TimeSpan.FromSeconds(500));
        await client.Usage(false, stop);
        Assert.Equal(2, Volatile.Read(ref calls));
        clock.Advance(TimeSpan.FromSeconds(200));
        await client.Usage(false, stop);
        Assert.Equal(3, Volatile.Read(ref calls));
        await client.Usage(true, stop);
        Assert.Equal(4, Volatile.Read(ref calls));
    }

    [Fact]
    public void StatesAndMessages()
    {
        Assert.Equal(new AccountState.NotLoggedIn(), AppStore.GeminiState(GeminiFault.SignedOut));
        GeminiFault[] errors = [GeminiFault.ToolMissing, GeminiFault.ApiKeyLogin, GeminiFault.TimedOut, GeminiFault.Unreadable, GeminiFault.Failed];
        foreach (var error in errors)
        {
            var message = Gemini.Message(error);
            Assert.Equal(new AccountState.Failed(message), AppStore.GeminiState(error));
            Assert.StartsWith("Not available: ", message, StringComparison.Ordinal);
        }
    }

    [Fact]
    public Task NeverFoundByItselfAndCountsInTheMenuBar() => OneThread.Run(async () =>
    {
        await using var test = new LimitStore(Now);
        var account = test.Profiles.GeminiAccount();
        Directory.CreateDirectory(account.LocalPath!);
        Assert.DoesNotContain(await test.Profiles.DiscoverAccounts(), a => a.Provider == Provider.Gemini);
        var store = test.Store;
        await store.SetAccounts([account], []);
        var settings = store.Settings;
        store.Settings = settings with { Look = settings.Look with { NumberSource = LimitSource.Session } };

        async Task Run(UsageSnapshot snapshot)
        {
            test.GeminiReply = () => Task.FromResult<GeminiResult>(snapshot);
            await store.Refresh(force: true);
            await LimitStore.Until(() => store.States[account.Id] is AccountState.Ok ok && ok.Snapshot == snapshot);
        }
        await Run(One("""{"window":"weekly","remaining_fraction":0.4}"""));
        Assert.Equal(60, test.Tray().Number);
        await Run(One("""{"window":"weekly","remaining_fraction":0.3}""", group: "Claude and GPT models"));
        Assert.Equal(70, test.Tray().Number);
    });

    [Fact]
    public Task ASlowToolNeverHoldsThePoll() => OneThread.Run(async () =>
    {
        await using var test = new LimitStore(Now);
        var account = test.Profiles.GeminiAccount();
        var store = test.Store;
        await store.SetAccounts([account], []);
        var slow = new TaskCompletionSource<GeminiResult>(TaskCreationOptions.RunContinuationsAsynchronously);
        test.GeminiReply = () => slow.Task;
        var start = Stopwatch.StartNew();
        await store.Refresh(force: true).WaitAsync(TimeSpan.FromSeconds(10), TestContext.Current.CancellationToken);
        Assert.True(start.Elapsed < TimeSpan.FromSeconds(1), "The poll is over while the tool still runs.");
        Assert.IsType<AccountState.Idle>(store.States[account.Id]);
        slow.SetResult(GeminiFault.TimedOut);
        await LimitStore.Until(() => store.States[account.Id] is not AccountState.Idle);
        Assert.Equal(new AccountState.Failed(Gemini.Message(GeminiFault.TimedOut)), store.States[account.Id]);
    });

    [Fact]
    public void AlertsFollowTheUsersThresholds()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var clock = new TestClock(Now);
        var account = new ClaudeProfiles(home, new LoginFiles(home, clock), clock).GeminiAccount();
        var engine = new AlertEngine { Thresholds = new AlertThresholds(85, 95) };
        var alerts = engine.Evaluate(account, new AccountState.Ok(Decode("{" + Groups + "}")), Now);
        Assert.Equal(["Gemini — Week · Claude and GPT"], alerts.Select(a => a.Title));
        Assert.Empty(engine.Evaluate(account, new AccountState.NotLoggedIn(), Now));
    }
}
