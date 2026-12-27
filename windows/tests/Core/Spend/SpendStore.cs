using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

internal sealed class SpendStore : IUsageServices, ICredentials
{
    internal static readonly DateTimeOffset Now = new(2026, 11, 3, 10, 0, 0, TimeSpan.Zero);
    internal static readonly TimeSpan Timeout = TimeSpan.FromSeconds(10);

    internal AppHome Home { get; }
    internal TestClock Clock { get; } = new(Now);
    internal MemorySecrets Secrets { get; } = new();
    internal AppStore Store { get; }
    internal IReadOnlyDictionary<string, UsageSnapshot> ClaudeUsage { get; set; } = new Dictionary<string, UsageSnapshot>();
    internal AnthropicSpendSnapshot? AnthropicSnapshot { get; set; }
    /// <summary>When set, the one OpenRouter request that answers.</summary>
    internal Func<OpenRouterKeyActivity>? Activity { get; set; }
    internal int OpenRouterRequests => Volatile.Read(ref openRouterRequests);
    private int openRouterRequests;

    internal SpendStore(AppHome home)
    {
        Home = home;
        Store = new AppStore(home, this, this, Secrets, Clock, () => [], _ => null) { Loaded = true };  // Swift's tests start from an empty store too
    }

    internal static Task Run(Func<SpendStore, Task> body) => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var fixture = new SpendStore(dirs.Home());
        try { await body(fixture); }
        finally { await fixture.Store.Stop(); }
    });

    internal async Task LoadKeys(params OpenRouterKeyConfig[] keys)
    {
        WriteState(new JsonObject
        {
            ["AgentsMonitor.openRouterKeys"] = new JsonArray(keys.Select(key => (JsonNode)key.Write()).ToArray())
        });
        await StartAndWaitForPoll();
    }

    internal async Task StartAndWaitForPoll()
    {
        await Store.Start();
        Store.StopPolling();
        using var timeout = new CancellationTokenSource(Timeout);
        while (Store.IsRefreshing) await Task.Delay(1, timeout.Token);
    }

    internal void WriteState(JsonObject root)
    {
        Directory.CreateDirectory(Home.Data);
        File.WriteAllBytes(Home.File("state.json"), Json.Bytes(root));
    }

    internal JsonObject ReadState() =>
        Json.Parse(File.ReadAllBytes(Home.File("state.json")))!.AsObject();

    public Task<Credential> For(Account account, bool after401, CancellationToken stop) =>
        Task.FromResult(new Credential(account.Name));

    public Task<UsageSnapshot> Claude(Credential credential, string? sharedFolder, CancellationToken stop) =>
        Task.FromResult(ClaudeUsage[credential.Token]);

    public Task<AnthropicSpendSnapshot> AnthropicSpend(string adminKey, CancellationToken stop) =>
        Task.FromResult(AnthropicSnapshot ?? throw new InvalidOperationException("Unexpected Anthropic API request."));

    public Task<UsageSnapshot> OpenAI(Credential credential, CancellationToken stop) => throw new InvalidOperationException();
    public Task<GeminiResult> Gemini(bool fresh, CancellationToken stop) => throw new InvalidOperationException();
    public Task<Seq<OpenRouterKeyUsage>> OpenRouterKeys(string managementKey, CancellationToken stop) => UnexpectedOpenRouter<Seq<OpenRouterKeyUsage>>();
    public Task<OpenRouterBalance> OpenRouterCredits(string managementKey, CancellationToken stop) => UnexpectedOpenRouter<OpenRouterBalance>();
    public Task<OpenRouterKeyUsage> OpenRouterKey(string apiKey, string id, CancellationToken stop) => UnexpectedOpenRouter<OpenRouterKeyUsage>();
    public Task<OpenRouterKeyActivity> OpenRouterActivity(string managementKey, string keyHash, CancellationToken stop) =>
        Activity is { } activity ? Task.FromResult(activity()) : UnexpectedOpenRouter<OpenRouterKeyActivity>();

    private Task<T> UnexpectedOpenRouter<T>()
    {
        Interlocked.Increment(ref openRouterRequests);
        throw new InvalidOperationException("Unexpected OpenRouter request.");
    }
}
