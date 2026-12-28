using System.Collections.Immutable;
using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

/// <summary>Faults of saved state, clock changes and locked files found in two reviews of the Windows app.</summary>
public sealed partial class StoreSmokeTests
{
    private static UsageSnapshot At(int percent, DateTimeOffset at, DateTimeOffset? reset = null) =>
        new([new LimitInfo("session", percent, resetsAt: reset)], null, at);

    /// <summary>One poll of the store's only account.</summary>
    private static async Task Answer(AppStore store, Requests request, UsageSnapshot snapshot)
    {
        if (!request.HasClaudeCall) _ = store.Refresh(force: true);
        (await request.NextClaude()).Reply.SetResult(snapshot);
        await Until(() => !store.IsRefreshing);
    }

    [Fact]
    public Task ALockedStateFileStillDeletesTheSecretsOfWhatIsRemoved() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var account = Own();
        var pasted = Guid.NewGuid();
        await Write(home, account);
        var root = Json.Obj(Json.Parse(File.ReadAllBytes(home.File("state.json"))))!;
        root["AgentsMonitor.openRouterKeys"] = new JsonArray(new OpenRouterKeyConfig { Id = OpenRouter.PastedId(pasted), Source = KeySource.Pasted }.Write());
        File.WriteAllBytes(home.File("state.json"), Json.Bytes(root));

        var secrets = new MemorySecrets();
        string[] names = [CredentialStore.SecretName(account.Id), OpenRouter.ManagementSecret, AnthropicSpend.AdminSecret, OpenRouter.PastedSecret(pasted)];
        foreach (var name in names) secrets.Write(name, "made-up"u8);
        var clock = new TestClock(Now);
        var request = new Requests();
        var store = new AppStore(home, request, request, secrets, clock, () => [], _ => null);
        await store.Start();
        store.StopPolling();
        var files = new LoginFiles(home, TimeProvider.System);
        var profiles = new ClaudeProfiles(home, files, TimeProvider.System);
        var credentials = new CredentialStore(profiles, secrets, Endpoints.Test(home, new Uri("http://127.0.0.1:9/")), TimeProvider.System);
        var questions = new TestQuestions();
        var changes = new AccountChanges(home, files, profiles, credentials, store, questions, (_, _) => null);
        using (new Locked(home.File("state.json")))
        {
            await changes.Remove(account);
            await Assert.ThrowsAnyAsync<Exception>(store.DisconnectManagementKey);
            await Assert.ThrowsAnyAsync<Exception>(store.DisconnectAnthropicAdminKey);
            await Assert.ThrowsAnyAsync<Exception>(() => store.RemoveKey(OpenRouter.PastedId(pasted)));
            Assert.Empty(secrets.Names);
            Assert.Equal(AccountListRules.NotSaved, Assert.Single(questions.Told).Title);
        }
        await store.Stop();
        Assert.DoesNotContain(Json.Id(account.Id), Saved(home));
    });

    [Fact]
    public Task AClockThatRanAheadForOnePollDoesNotStopTheHistory() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var account = Own();
        var clock = new TestClock(Now.AddHours(8));
        var request = new Requests();
        var store = Store(dirs.Home(), request, clock, account);
        await store.Start();
        store.StopPolling();
        await Answer(store, request, At(10, clock.GetUtcNow()));
        for (var i = 0; i < 3; i++)
        {
            clock.Set(Now.AddMinutes(5 * i));
            await Answer(store, request, At(20, clock.GetUtcNow()));
        }
        Assert.Equal(new[] { 0, 300, 600 }.Select(s => Json.Epoch(Now) + s), store.History[account.Id].Select(s => s.T));
        await store.Stop();
    });

    [Fact]
    public Task SamplesFromTheFutureAreNotLoadedAtAStart() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var account = Own();
        var clock = new TestClock(Now.AddHours(8));
        var request = new Requests();
        var store = Store(home, request, clock, account);
        await store.Start();
        store.StopPolling();
        await Answer(store, request, At(10, clock.GetUtcNow()));
        await store.Stop();

        clock.Set(Now);
        request = new Requests();
        store = Store(home, request, clock);
        await store.Start();
        store.StopPolling();
        Assert.False(store.History.ContainsKey(account.Id));
        await Answer(store, request, At(20, Now));
        Assert.Equal(Json.Epoch(Now), Assert.Single(store.History[account.Id]).T);
        await store.Stop();
    });

    [Fact]
    public Task AClockThatRanAheadGivesNoFalseRollingSpendAlert() => SpendStore.Run(f =>
    {
        var store = f.Store;
        store.Settings = store.Settings with { OpenRouter = store.Settings.OpenRouter with { ManagementKeyConfigured = true } };
        store.SpendRules = [new SpendRule { Window = SpendWindow.LastHour, Threshold = 10 }];
        var said = new List<string>();
        store.OnAlerts = (alerts, _) => said.AddRange(alerts.Select(a => a.Body));
        void Poll(DateTimeOffset at, double usage) => store.ApplyOpenRouter(new([new OpenRouterKeyUsage { Id = "k", Usage = usage }], null, null,
            ImmutableDictionary<string, OpenRouterKeyUsage>.Empty, ImmutableDictionary<string, string>.Empty), at);
        Poll(SpendStore.Now.AddHours(8), 100);
        // $2 an hour for seven hours.
        for (var i = 0; i < 84; i++) Poll(SpendStore.Now.AddMinutes(5 * i), 100 + 2 * i / 12.0);
        Assert.Empty(said);
        return Task.CompletedTask;
    });

    [Fact]
    public Task KeyActivityFetchedWhileTheClockRanAheadIsFetchedAgain() => SpendStore.Run(async f =>
    {
        var store = f.Store;
        await f.LoadKeys(new OpenRouterKeyConfig { Id = "k", Source = KeySource.Managed });
        f.Secrets.Write(OpenRouter.ManagementSecret, "made-up"u8);
        store.Settings = store.Settings with { OpenRouter = store.Settings.OpenRouter with { ManagementKeyConfigured = true } };
        var fetched = 0;
        f.Activity = () => { fetched++; return new([], [], f.Clock.GetUtcNow()); };
        f.Clock.Set(SpendStore.Now.AddHours(8));
        await store.LoadOpenRouterActivity("k");
        await store.LoadOpenRouterActivity("k");
        Assert.Equal(1, fetched);
        f.Clock.Set(SpendStore.Now);
        await store.LoadOpenRouterActivity("k");
        Assert.Equal(2, fetched);
    });

    [Fact]
    public void OldNumbersFromTheFutureAreNotInTheTray()
    {
        var stale = new AccountState.Stale(At(100, Now.AddHours(8)), "timed out");
        Assert.Null(AppStore.TraySnapshot(stale, Now));
        Assert.NotNull(AppStore.TraySnapshot(stale, Now.AddHours(8.5)));
    }

    [Fact]
    public Task LockedAlertMemoryAtAStartIsWaitedForAndNoAlertRepeats() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var clock = new TestClock(Now);
        var request = new Requests();
        var fired = 0;
        var store = Store(home, request, clock, Own());
        store.OnAlerts = (alerts, _) => fired += alerts.Count;
        await store.Start();
        store.StopPolling();
        await Answer(store, request, At(97, Now, Now.AddHours(4)));
        await store.Stop();
        Assert.Equal(1, fired);

        request = new Requests();
        store = Store(home, request, clock);
        store.OnAlerts = (alerts, _) => fired += alerts.Count;
        var faults = 0;
        store.OnFault = _ => faults++;
        Task start;
        using (new Locked(home.File("alerts.json")))
        {
            start = store.Start();
            await Until(() => faults > 0 || start.IsCompleted);
            Assert.False(start.IsCompleted);
        }
        while (!start.IsCompleted) { clock.Advance(TimeSpan.FromSeconds(5)); await Task.Delay(5); }
        store.StopPolling();
        await Answer(store, request, At(97, Now, Now.AddHours(4)));
        Assert.Equal(1, fired);
        await store.Stop();
    });

    [Fact]
    public Task HistoryLockedForAMomentIsStillRead() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var account = Own();
        await Write(home, account);
        new UsageHistory(home.File("history.jsonl")).Append([UsageSample.From(account.Id, At(30, Now), Now)]);
        var store = Store(home, new Requests(), new TestClock(Now));
        using var locked = new Locked(home.File("history.jsonl"));
        // From a thread of its own: a timer comes late on a busy computer, and the read gives up after half a second.
        new Thread(() => { Thread.Sleep(120); locked.Dispose(); }) { IsBackground = true }.Start();
        await store.Start();
        Assert.Single(store.History[account.Id]);
        await store.Stop();
    });

    [Fact]
    public Task ABlockedStartIsSaidOnceAfterHalfAMinute() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var clock = new TestClock(Now);
        var request = new Requests();
        // The first start's discovery stands in for a locked file: it fails at once, without the retries of a read.
        var store = new AppStore(dirs.Home(), request, request, new MemorySecrets(), clock, () => throw new IOException("locked"), _ => null);
        var faults = 0;
        var said = new List<TimeSpan>();
        store.OnFault = _ => faults++;
        store.OnBlocked = () => said.Add(clock.GetUtcNow() - Now);
        var start = store.Start();
        for (var i = 1; i <= 12; i++)
        {
            await Until(() => faults == i);
            clock.Advance(TimeSpan.FromSeconds(5));
        }
        Assert.InRange(Assert.Single(said), TimeSpan.FromSeconds(25), TimeSpan.FromSeconds(35));
        await store.Stop();
        await start;
    });

    [Fact]
    public Task TheEmailOfAFolderIsReadAgainAtAPoll() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var request = new Requests();
        var account = new Account { Name = "Work", Kind = new AccountKind.Local(Path.Combine(home.UserHome, "work")) };
        var signedIn = "old@example.com";
        var store = new AppStore(home, request, request, new MemorySecrets(), new TestClock(Now), () => [account], _ => signedIn);
        await store.Start();
        store.StopPolling();
        await Answer(store, request, At(10, Now));
        await Until(() => store.AccountEmails.GetValueOrDefault(account.Id) == "old@example.com");
        signedIn = "new@example.com";
        await Answer(store, request, At(10, Now));
        await Until(() => store.AccountEmails.GetValueOrDefault(account.Id) == "new@example.com");
        await store.Stop();
    });

    [Fact]
    public Task AnotherPersonInAFolderNeverSeesTheOldNumbers() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var request = new Requests();
        var account = new Account { Name = "Work", Kind = new AccountKind.Local(Path.Combine(home.UserHome, "work")) };
        string? signedIn = "old@example.com";
        var store = new AppStore(home, request, request, new MemorySecrets(), new TestClock(Now), () => [account], _ => signedIn);
        await store.Start();
        store.StopPolling();
        await Answer(store, request, At(80, Now));
        await Until(() => store.AccountEmails.ContainsKey(account.Id));

        async Task<AccountState?> FailedCheck(string? email)
        {
            signedIn = email;
            _ = store.Refresh(force: true);
            var call = await request.NextClaude();
            await Until(() => store.AccountEmails.GetValueOrDefault(account.Id) == email);
            call.Reply.SetException(new UsageException(UsageFault.Http, 500));
            await Until(() => !store.IsRefreshing);
            return store.States.GetValueOrDefault(account.Id);
        }
        Assert.IsType<AccountState.Stale>(await FailedCheck(null));  // unreadable for a moment
        Assert.IsType<AccountState.Stale>(await FailedCheck("Old@example.com"));
        Assert.IsType<AccountState.Failed>(await FailedCheck("new@example.com"));
        await store.Stop();
    });

    [Fact]
    public Task AfterARestartTheGraphsLastPointIsNotAnotherPersons() => OneThread.Run(async () =>
    {
        foreach (var (email, mine) in new[] { ("b@example.com", false), ("A@example.com", true) })
        {
            using var dirs = new TestDirs();
            var home = dirs.Home();
            var folder = Path.Combine(home.UserHome, ".claude");
            var account = new Account { Name = "Work", Kind = new AccountKind.Local(folder) };
            await Write(home, account);
            new UsageHistory(home.File("history.jsonl")).Append([UsageSample.From(account.Id, At(80, Now.AddMinutes(-10), Now.AddHours(3)), Now.AddMinutes(-10))]);
            SharedUsageCache.Write(new(Json.Epoch(Now) - 900, "{\"limits\":[]}", 0, CredentialStore.OwnerOf("a@example.com")), SharedUsageCache.File(folder, home));
            var clock = new TestClock(Now);
            var cache = new FolderUsageCache(home, clock);
            var request = new Requests();
            var store = new AppStore(home, request, request, new MemorySecrets(), clock, () => [], _ => email, f => cache.Seed(f, email));
            await store.Start();
            store.StopPolling();
            if (!request.HasClaudeCall) _ = store.Refresh(force: true);
            (await request.NextClaude()).Reply.SetException(new UsageException(UsageFault.Http, 500));
            await Until(() => !store.IsRefreshing);
            Assert.Equal(mine, store.States[account.Id] is AccountState.Stale);
            await store.Stop();
        }
    });
}
