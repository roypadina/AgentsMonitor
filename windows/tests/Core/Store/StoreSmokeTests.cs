using System.Collections.Concurrent;
using System.Text.Json.Nodes;
using System.Threading.Channels;

namespace AgentsMonitor.Tests;

public sealed partial class StoreSmokeTests
{
    private static readonly DateTimeOffset Now = new(2026, 1, 1, 0, 0, 0, TimeSpan.Zero);
    private static readonly TimeSpan TestTimeout = TimeSpan.FromSeconds(10);

    [Fact]
    public Task StartsPollsEarlyAndChecksOnceAfterTimeJumps() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var clock = new TestClock(Now);
        var request = new Requests();
        var work = new Account { Name = "Work", Kind = new AccountKind.Local(Path.Combine(home.UserHome, "work")) };
        int owner = Environment.CurrentManagedThreadId;
        int emailReads = 0;
        var store = new AppStore(home, request, request, new MemorySecrets(), clock, () => [work], _ =>
        {
            Assert.NotEqual(owner, Environment.CurrentManagedThreadId);
            Interlocked.Increment(ref emailReads);
            return "client@example.com";
        });
        store.Changed += () => Assert.Equal(owner, Environment.CurrentManagedThreadId);

        // The store may set its timer a moment after the made-up clock has moved: then the clock needs one more second.
        async Task<Requests.Call> Next()
        {
            for (var tries = 1; !request.HasClaudeCall; tries++)
            {
                await Task.Delay(5);
                if (tries % 40 == 0) clock.Advance(TimeSpan.FromSeconds(1));
            }
            return await request.NextClaude();
        }

        try
        {
            await store.Start();
            var first = await request.NextClaude();
            Assert.Equal(work.LocalPath, first.SharedFolder);
            first.Reply.SetResult(Snapshot(Now, reset: Now.AddSeconds(90)));
            await Until(() => store.LastRefresh == Now);
            Assert.IsType<AccountState.Ok>(store.States[work.Id]);
            Assert.Single(store.History[work.Id]);
            Assert.Equal("client@example.com", store.AccountEmails[work.Id]);

            clock.Advance(TimeSpan.FromSeconds(184));
            Assert.False(request.HasClaudeCall);
            clock.Advance(TimeSpan.FromSeconds(1));
            var early = await Next();
            early.Reply.SetResult(Snapshot(clock.GetUtcNow()));
            await Until(() => !store.IsRefreshing);
            Assert.Equal(2, store.History[work.Id].Count);

            var wake = Now.AddHours(4);
            clock.Advance(wake - clock.GetUtcNow());
            var afterWake = await Next();
            afterWake.Reply.SetResult(Snapshot(wake));
            await Until(() => store.LastRefresh >= wake);
            Assert.False(request.HasClaudeCall);
            Assert.Equal(3, Volatile.Read(ref emailReads));  // once at every poll
            await store.RefreshEmails();
            Assert.Equal(4, Volatile.Read(ref emailReads));
        }
        finally { await store.Stop(); }

        var persisted = Json.Obj(Json.Parse(File.ReadAllBytes(home.File("state.json"))));
        Assert.IsType<JsonArray>(Json.At(persisted, "AgentsMonitor.accounts"));
        Assert.IsType<JsonObject>(Json.At(persisted, "AgentsMonitor.settings"));
        Assert.IsType<JsonObject>(Json.At(persisted, "app"));
        Assert.IsType<JsonObject>(Json.Parse(File.ReadAllBytes(home.File("alerts.json"))));
    });

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public Task DropsAnAnswerAfterRemovalOrSignInAgain(bool signInAgain) => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var clock = new TestClock(Now);
        var request = new Requests();
        var account = new Account { Name = "Work", Kind = new AccountKind.Remote() };
        var store = new AppStore(dirs.Home(), request, request, new MemorySecrets(), clock, () => [account], _ => null);
        try
        {
            await store.Start();
            var old = await request.NextClaude();
            await store.SetAccounts(signInAgain ? [account] : [], signInAgain ? [account.Id] : []);
            old.Reply.SetResult(Snapshot(Now));
            if (signInAgain)
            {
                var next = await request.NextClaude();  // the new sign-in is asked at once
                Assert.Empty(store.History);
                Assert.IsType<AccountState.Idle>(store.States[account.Id]);
                next.Reply.SetResult(Snapshot(Now));
                await Until(() => !store.IsRefreshing);
                Assert.IsType<AccountState.Ok>(store.States[account.Id]);
                return;
            }
            await Until(() => !store.IsRefreshing);
            Assert.Empty(store.History);
            Assert.Empty(store.States);
        }
        finally { await store.Stop(); }
    });

    [Fact]
    public Task DropsGeminiAnswerFromAnEarlierSignIn() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var clock = new TestClock(Now);
        var request = new Requests();
        var account = new Account
        {
            Name = "Work", Kind = new AccountKind.Local(Path.Combine(home.UserHome, "google")), Provider = Provider.Gemini,
        };
        var store = new AppStore(home, request, request, new MemorySecrets(), clock, () => [account], _ => null);
        try
        {
            await store.Start();
            store.StopPolling();
            var old = await request.NextGemini();
            await Until(() => !store.IsRefreshing);
            await store.SetAccounts([account], [account.Id]);
            old.SetResult(GeminiFault.SignedOut);
            using var timeout = new CancellationTokenSource(TestTimeout);
            while (!request.HasGeminiCall)
            {
                await store.Refresh(force: true);
                await Task.Delay(1, timeout.Token);
            }
            Assert.IsType<AccountState.Idle>(store.States[account.Id]);
        }
        finally { await store.Stop(); }
    });

    [Fact]
    public Task AppliesEach429StepAndResetsAfterSuccess() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var clock = new TestClock(Now);
        var request = new Requests();
        var account = new Account { Name = "Work", Kind = new AccountKind.Remote() };
        var store = new AppStore(dirs.Home(), request, request, new MemorySecrets(), clock, () => [account], _ => null);
        try
        {
            await store.Start();
            store.StopPolling();
            var inFlight = await request.NextClaude();
            foreach (int minutes in new[] { 3, 6, 12, 15, 15 })
            {
                inFlight.Reply.SetException(new UsageException(UsageFault.RateLimited));
                await Until(() => !store.IsRefreshing);
                var limit = Assert.IsType<AccountState.RateLimited>(store.States[account.Id]);
                Assert.Equal(clock.GetUtcNow().AddMinutes(minutes), limit.Until);

                clock.Advance(TimeSpan.FromMinutes(minutes) - TimeSpan.FromSeconds(1));
                await store.Refresh(force: true);
                Assert.False(request.HasClaudeCall);
                clock.Advance(TimeSpan.FromSeconds(1));

                _ = store.Refresh(force: true);
                inFlight = await request.NextClaude();
            }

            inFlight.Reply.SetResult(Snapshot(clock.GetUtcNow()));
            await Until(() => !store.IsRefreshing);
            Assert.IsType<AccountState.Ok>(store.States[account.Id]);

            _ = store.Refresh(force: true);
            var throttled = await request.NextClaude();
            throttled.Reply.SetException(new UsageException(UsageFault.RateLimited));
            await Until(() => !store.IsRefreshing);
            Assert.IsType<AccountState.Stale>(store.States[account.Id]);
            clock.Advance(TimeSpan.FromMinutes(3));
            _ = store.Refresh(force: true);
            (await request.NextClaude()).Reply.SetResult(Snapshot(clock.GetUtcNow()));
            await Until(() => !store.IsRefreshing);
        }
        finally { await store.Stop(); }
    });

    [Fact]
    public Task StopWaitsForASecretAndItsStateSave() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var clock = new TestClock(Now);
        var request = new Requests();
        using var secret = new SlowWrite();
        var store = new AppStore(home, request, request, secret, clock, () => [], _ => null);
        await store.Start();
        try
        {
            await Until(() => !store.IsRefreshing);
            store.App = System.Text.Json.JsonSerializer.SerializeToElement(new { settingsTab = "API Keys" });
            var saving = store.ConnectAnthropicAdminKey("sk-ant-admin-" + Guid.NewGuid().ToString("N"));
            await secret.Started.Task.WaitAsync(TestTimeout);

            var stopping = store.Stop();
            Assert.False(stopping.IsCompleted);
            secret.Release.Set();

            await Task.WhenAll(saving, stopping).WaitAsync(TestTimeout);
            var state = Json.Parse(File.ReadAllBytes(home.File("state.json")));
            Assert.Equal("API Keys", Json.Str(Json.At(state, "app"), "settingsTab"));
            Assert.Contains(AnthropicSpend.AdminSecret, secret.Memory.Names);
        }
        finally
        {
            secret.Release.Set();
            await store.Stop();
        }
    });

    [Fact]
    public Task OnlyTheNewestWaitingStateIsWritten() => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        using var release = new ManualResetEventSlim();
        var writes = new List<int>();
        var queue = new StateFile(dirs.Home());
        var first = queue.Enqueue(() =>
        {
            if (!release.Wait(TestTimeout)) throw new TimeoutException();
            writes.Add(1);
        }, state: true);

        Task old = queue.Enqueue(() => writes.Add(2), state: true);
        Task alerts = queue.Enqueue(() => writes.Add(3));
        Task latest = queue.Enqueue(() => writes.Add(4), state: true);
        Assert.False(old.IsCompleted);
        release.Set();

        await Task.WhenAll(first, old, alerts, latest, queue.Drain).WaitAsync(TestTimeout);
        Assert.Equal(new[] { 1, 3, 4 }, writes);
    });

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public Task ProbeBypassesTheCacheAndOnlyRetriesAChangedCredential(bool rotated) => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var clock = new TestClock(Now);
        var request = new Requests(rotated);
        var account = new Account { Name = "Work", Kind = new AccountKind.Local(Path.Combine(home.UserHome, "work")) };
        var store = new AppStore(home, request, request, new MemorySecrets(), clock, () => [], _ => null);
        try
        {
            var probe = store.Probe(account);
            var first = await request.NextClaude();
            Assert.Null(first.SharedFolder);
            first.Reply.SetException(new UsageException(UsageFault.Unauthorized));

            using var timeout = new CancellationTokenSource(TestTimeout);
            while (!probe.IsCompleted && !request.HasClaudeCall)
            {
                clock.Advance(TimeSpan.FromSeconds(2));
                await Task.Delay(1, timeout.Token);
            }
            if (rotated)
            {
                var second = await request.NextClaude();
                Assert.Null(second.SharedFolder);
                second.Reply.SetException(new UsageException(UsageFault.Unauthorized));
            }
            Assert.IsType<AccountState.NeedsReauth>(await probe.WaitAsync(TestTimeout));
            Assert.Equal(new[] { false, true }, request.CredentialReads.ToArray());
            Assert.False(request.HasClaudeCall);
            Assert.Empty(store.States);
        }
        finally { await store.Stop(); }
    });

    [Fact]
    public void UnreadableStateIsBackedUpByteForByte()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        Directory.CreateDirectory(home.Data);
        var bytes = "{\"AgentsMonitor.accounts\":"u8.ToArray();
        File.WriteAllBytes(home.File("state.json"), bytes);
        Assert.Null(new StateFile(home).Load().Accounts);
        Assert.Equal(bytes, File.ReadAllBytes(home.File("state.json.unreadable")));
    }

    [Fact]
    public void BackoffCapsAndResets()
    {
        var ladder = new BackoffLadder();
        foreach (int minutes in new[] { 3, 6, 12, 15, 15 })
            Assert.Equal(TimeSpan.FromMinutes(minutes), ladder.Advance());
        ladder.Reset();
        Assert.Equal(TimeSpan.FromMinutes(3), ladder.Advance());
    }

    private static UsageSnapshot Snapshot(DateTimeOffset now, DateTimeOffset? reset = null) =>
        new([new LimitInfo("session", 30, resetsAt: reset)], null, now);

    private static async Task Until(Func<bool> condition)
    {
        using var timeout = new CancellationTokenSource(TestTimeout);
        while (!condition()) await Task.Delay(1, timeout.Token);
    }

    private sealed class Requests(bool rotated = false) : IUsageServices, ICredentials
    {
        public sealed record Call(string? SharedFolder, TaskCompletionSource<UsageSnapshot> Reply);
        private readonly Channel<Call> usage = Channel.CreateUnbounded<Call>();
        private readonly Channel<TaskCompletionSource<GeminiResult>> gemini = Channel.CreateUnbounded<TaskCompletionSource<GeminiResult>>();

        public bool HasClaudeCall => usage.Reader.TryPeek(out _);
        public bool HasGeminiCall => gemini.Reader.TryPeek(out _);
        public ConcurrentQueue<bool> CredentialReads { get; } = new();
        public Task<Call> NextClaude() => usage.Reader.ReadAsync().AsTask().WaitAsync(TestTimeout);
        public Task<TaskCompletionSource<GeminiResult>> NextGemini() => gemini.Reader.ReadAsync().AsTask().WaitAsync(TestTimeout);

        public Task<Credential> For(Account account, bool after401, CancellationToken stop)
        {
            Assert.Null(SynchronizationContext.Current);
            CredentialReads.Enqueue(after401);
            return Task.FromResult(new Credential(rotated && after401 ? "second" : "first"));
        }

        public Task<UsageSnapshot> Claude(Credential credential, string? sharedFolder, CancellationToken stop)
        {
            Assert.Null(SynchronizationContext.Current);
            var reply = new TaskCompletionSource<UsageSnapshot>(TaskCreationOptions.RunContinuationsAsynchronously);
            usage.Writer.TryWrite(new Call(sharedFolder, reply));
            return reply.Task.WaitAsync(stop);
        }

        public Task<GeminiResult> Gemini(bool fresh, CancellationToken stop)
        {
            Assert.Null(SynchronizationContext.Current);
            var reply = new TaskCompletionSource<GeminiResult>(TaskCreationOptions.RunContinuationsAsynchronously);
            gemini.Writer.TryWrite(reply);
            return reply.Task.WaitAsync(stop);
        }

        public Task<AnthropicSpendSnapshot> AnthropicSpend(string adminKey, CancellationToken stop) =>
            Task.FromResult(new AnthropicSpendSnapshot([], Now, null, Now, []));

        public Task<UsageSnapshot> OpenAI(Credential credential, CancellationToken stop) => throw new InvalidOperationException();
        public Task<Seq<OpenRouterKeyUsage>> OpenRouterKeys(string managementKey, CancellationToken stop) => throw new InvalidOperationException();
        public Task<OpenRouterBalance> OpenRouterCredits(string managementKey, CancellationToken stop) => throw new InvalidOperationException();
        public Task<OpenRouterKeyUsage> OpenRouterKey(string apiKey, string id, CancellationToken stop) => throw new InvalidOperationException();
        public Task<OpenRouterKeyActivity> OpenRouterActivity(string managementKey, string keyHash, CancellationToken stop) => throw new InvalidOperationException();
    }

    private sealed class SlowWrite : ISecretStore, IDisposable
    {
        public MemorySecrets Memory { get; } = new();
        public TaskCompletionSource Started { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public ManualResetEventSlim Release { get; } = new();

        public byte[] Read(string name) => Memory.Read(name);
        public bool Delete(string name) => Memory.Delete(name);

        public void Write(string name, ReadOnlySpan<byte> secret)
        {
            Assert.Null(SynchronizationContext.Current);
            Started.TrySetResult();
            if (!Release.Wait(TestTimeout)) throw new TimeoutException();
            Memory.Write(name, secret);
        }

        public void Dispose() => Release.Dispose();
    }
}
