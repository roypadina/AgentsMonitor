using System.Text;
using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

/// <summary>What the store does when files are locked or damaged, saves fail, handlers throw or the clock jumps.</summary>
public sealed partial class StoreSmokeTests
{
    private static Account Own(string name = "Work") => new() { Name = name, Kind = new AccountKind.Remote() };

    private static AppStore Store(AppHome home, Requests request, TestClock clock, params Account[] accounts) =>
        new(home, request, request, new MemorySecrets(), clock, () => accounts.ToSeq(), _ => null);

    /// <summary>A file nobody else can open or replace until this is disposed.</summary>
    private sealed class Locked : IDisposable
    {
        private readonly string path;
        private readonly FileStream? held;
        public Locked(string path)
        {
            this.path = path;
            if (OperatingSystem.IsWindows()) held = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.None);
            else
            {
                File.SetUnixFileMode(path, 0);
                File.SetUnixFileMode(Path.GetDirectoryName(path)!, UnixFileMode.UserRead | UnixFileMode.UserExecute);
            }
        }
        public void Dispose()
        {
            held?.Dispose();
            if (OperatingSystem.IsWindows()) return;
            File.SetUnixFileMode(Path.GetDirectoryName(path)!, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
            File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite);
        }
    }

    private static string Saved(AppHome home) => File.ReadAllText(home.File("state.json"));

    private static async Task Write(AppHome home, params Account[] accounts)
    {
        var request = new Requests();
        var store = Store(home, request, new TestClock(Now), accounts);
        await store.Start();
        await store.Stop();
        Assert.Contains(Json.Id(accounts[0].Id), Saved(home));
    }

    [Fact]
    public Task ALockedStateFileIsWaitedForAndNeverWrittenOver() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var account = Own();
        await Write(home, account);

        var clock = new TestClock(Now);
        var request = new Requests();
        var store = Store(home, request, clock);
        var faults = new List<Exception>();
        store.OnFault = faults.Add;
        Task start;
        using (new Locked(home.File("state.json")))
        {
            start = store.Start();
            await Until(() => faults.Count > 0);
            await store.Save();
            await store.Refresh(force: true);
            Assert.False(start.IsCompleted);
            Assert.Null(store.LastRefresh);
        }
        Assert.Contains(Json.Id(account.Id), Saved(home));
        while (!start.IsCompleted) { clock.Advance(TimeSpan.FromSeconds(5)); await Task.Delay(5); }
        Assert.Equal(account.Id, Assert.Single(store.Accounts).Id);
        await store.Stop();
    });

    [Theory]
    [InlineData("state.json")]
    [InlineData("alerts.json")]
    [InlineData("history.jsonl")]
    [InlineData("openrouter-history.jsonl")]
    public Task DamagedFilesDoNotStopTheStart(string name) => OneThread.Run(async () =>
    {
        foreach (var bad in new[] { [.. "{\"a"u8, 0xFF, .. "\":1,\"b\":2}\n"u8], "{\"a\":1,\"a\":2}\n"u8.ToArray(), "{\"a\":"u8.ToArray(), [0, 0, 0, 0] })
        {
            using var dirs = new TestDirs();
            var home = dirs.Home();
            Directory.CreateDirectory(home.Data);
            File.WriteAllBytes(home.File(name), bad);
            var request = new Requests();
            var store = Store(home, request, new TestClock(Now), Own());
            await store.Start().WaitAsync(TestTimeout);
            (await request.NextClaude()).Reply.SetResult(Snapshot(Now));
            await Until(() => !store.IsRefreshing);
            Assert.IsType<AccountState.Ok>(store.States.Values.Single());
            await store.Stop();
            if (name == "state.json") Assert.Equal(bad, File.ReadAllBytes(home.File("state.json.unreadable")));
        }
    });

    [Fact]
    public void ASecondUnreadableStateKeepsTheFirstCopy()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        Directory.CreateDirectory(home.Data);
        byte[] first = [.. "{1"u8], second = [.. "{2"u8];
        foreach (var bytes in new[] { first, first, second })
        {
            File.WriteAllBytes(home.File("state.json"), bytes);
            new StateFile(home).Load();
        }
        Assert.Equal(first, File.ReadAllBytes(home.File("state.json.unreadable")));
        Assert.Equal(second, File.ReadAllBytes(home.File("state.json.unreadable-2")));
        Assert.Equal(2, Directory.GetFiles(home.Data, "*.unreadable*").Length);
    }

    [Fact]
    public Task AFailedSaveIsMadeUpForLater() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var account = Own();
        var clock = new TestClock(Now);
        var request = new Requests();
        var store = Store(home, request, clock, account);
        await store.Start();
        (await request.NextClaude()).Reply.SetResult(Snapshot(Now));
        await Until(() => !store.IsRefreshing);
        using (new Locked(home.File("state.json")))
            await Assert.ThrowsAnyAsync<Exception>(() => store.RenameAccount(account.Id, "Renamed"));
        await store.Stop();
        Assert.Contains("Renamed", Saved(home));
    });

    [Fact]
    public Task PollingSurvivesHandlersAndServicesThatThrow() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var clock = new TestClock(Now);
        var request = new Requests();
        Account a = Own("A"), b = Own("B");
        var store = Store(dirs.Home(), request, clock, a, b);
        var faults = new List<Exception>();
        store.OnFault = faults.Add;
        store.OnAlerts = (_, _) => throw new InvalidOperationException("handler");
        await store.Start();
        var full = new UsageSnapshot([new LimitInfo("session", 99)], null, Now);
        (await request.NextClaude()).Reply.SetResult(full);
        (await request.NextClaude()).Reply.SetResult(full);
        await Until(() => !store.IsRefreshing);
        Assert.Equal(2, faults.Count);
        Assert.All(store.States.Values, s => Assert.IsType<AccountState.Ok>(s));
        for (var i = 0; !request.HasClaudeCall; i++) { clock.Advance(TimeSpan.FromSeconds(30)); await Task.Delay(5); Assert.True(i < 200); }
        await store.Stop();
    });

    [Fact]
    public Task AnInfiniteThresholdDoesNotBlockSaving() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var store = Store(home, new Requests(), new TestClock(Now), Own());
        await store.Start();
        store.SpendRules = [new SpendRule { Threshold = double.PositiveInfinity }, new SpendRule { Threshold = 7 }];
        await store.Save();
        Assert.Equal(7, Assert.Single(store.SpendRules).Threshold);
        await store.Stop();
    });

    [Fact]
    public Task AKeyTwiceInTheFileIsReadOnce() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        await Write(home, Own());
        var root = Json.Obj(Json.Parse(File.ReadAllBytes(home.File("state.json"))))!;
        var key = new OpenRouterKeyConfig { Id = "k", Source = KeySource.Managed, LastName = "n" };
        root["AgentsMonitor.openRouterKeys"] = new JsonArray(key.Write(), key.Write());
        File.WriteAllBytes(home.File("state.json"), Json.Bytes(root));
        var store = Store(home, new Requests(), new TestClock(Now));
        await store.Start();
        Assert.Single(store.OpenRouterKeys);
        await store.Stop();
    });

    [Fact]
    public Task ANewSignInIsAskedWithoutTheTwentySecondWait() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var request = new Requests();
        var account = Own();
        var store = Store(dirs.Home(), request, new TestClock(Now), account);
        await store.Start();
        store.StopPolling();
        (await request.NextClaude()).Reply.SetResult(Snapshot(Now));
        await Until(() => !store.IsRefreshing);
        await store.Refresh();
        Assert.False(request.HasClaudeCall);
        await store.SetAccounts([account], [account.Id]);
        _ = store.Refresh();
        (await request.NextClaude()).Reply.SetResult(Snapshot(Now));
        await Until(() => store.States[account.Id] is AccountState.Ok);
        await store.Stop();
    });

    [Fact]
    public Task AnnouncedAlertsAreOnTheDiskBeforeTheSlowServicesAnswer() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var request = new Requests();
        var store = Store(home, request, new TestClock(Now), Own());
        var announced = 0;
        store.OnAlerts = (alerts, _) => announced += alerts.Count;
        await store.Start();
        (await request.NextClaude()).Reply.SetResult(new([new LimitInfo("session", 99)], null, Now));
        await Until(() => announced == 1);
        await Until(() => File.Exists(home.File("alerts.json")) && File.ReadAllText(home.File("alerts.json")).Contains("session"));
        await store.Stop();
    });

    [Fact]
    public Task AClockSetBackDoesNotStopTheRefresh() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var clock = new TestClock(Now);
        var request = new Requests();
        var store = Store(dirs.Home(), request, clock, Own());
        await store.Start();
        store.StopPolling();
        (await request.NextClaude()).Reply.SetResult(Snapshot(Now));
        await Until(() => !store.IsRefreshing);
        clock.Set(Now.AddHours(-3));
        _ = store.Refresh();
        (await request.NextClaude()).Reply.SetResult(Snapshot(Now.AddHours(-3)));
        await store.Stop();
    });
}
