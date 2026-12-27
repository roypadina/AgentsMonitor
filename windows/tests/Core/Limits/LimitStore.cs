namespace AgentsMonitor.Tests;

internal sealed class LimitStore : IAsyncDisposable, IUsageServices, ICredentials
{
    private readonly TestDirs dirs = new();
    public AppHome Home { get; }
    public TestClock Clock { get; }
    public MemorySecrets Secrets { get; } = new();
    public LoginFiles LoginFiles { get; }
    public ClaudeProfiles Profiles { get; }
    public CredentialStore Credentials { get; }
    public AppStore Store { get; }
    public Func<Task<GeminiResult>> GeminiReply { get; set; } = () => throw new InvalidOperationException();
    public Func<Credential, CancellationToken, Task<UsageSnapshot>> OpenAIReply { get; set; } = (_, _) => throw new InvalidOperationException();
    public UsageSnapshot? ClaudeReply { get; set; }

    public LimitStore(DateTimeOffset now, bool readLogins = false)
    {
        Home = dirs.Home();
        Clock = new TestClock(now);
        LoginFiles = new LoginFiles(Home, Clock);
        Profiles = new ClaudeProfiles(Home, LoginFiles, Clock);
        Credentials = new CredentialStore(Profiles, Secrets, Endpoints.Real, Clock);
        Store = new AppStore(Home, this, readLogins ? Credentials : this, Secrets, Clock, () => [], _ => null) { Loaded = true };  // Swift's tests start from an empty store too
    }

    public Account Local(Provider provider, string name = "qa") =>
        new() { Provider = provider, Name = name, Kind = new AccountKind.Local(Path.Combine(Home.UserHome, name)) };

    public TrayModel Tray() => TrayModel.MenuBarModel(Store.TrayAccounts, Store.States, Store.Settings, Clock.GetUtcNow());

    public static async Task Until(Func<bool> ready)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(TestContext.Current.CancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(10));
        while (!ready()) await Task.Delay(20, timeout.Token);
    }

    public async ValueTask DisposeAsync()
    {
        try { await Store.Stop(); }
        finally { dirs.Dispose(); }
    }

    Task<Credential> ICredentials.For(Account account, bool after401, CancellationToken stop) =>
        Task.FromResult(new Credential("qa-fake-access"));
    Task<UsageSnapshot> IUsageServices.Claude(Credential credential, string? sharedFolder, CancellationToken stop) =>
        Task.FromResult(ClaudeReply ?? throw new InvalidOperationException());
    Task<UsageSnapshot> IUsageServices.OpenAI(Credential credential, CancellationToken stop) => OpenAIReply(credential, stop);
    Task<GeminiResult> IUsageServices.Gemini(bool fresh, CancellationToken stop) => GeminiReply().WaitAsync(stop);
    Task<Seq<OpenRouterKeyUsage>> IUsageServices.OpenRouterKeys(string managementKey, CancellationToken stop) => throw new InvalidOperationException();
    Task<OpenRouterBalance> IUsageServices.OpenRouterCredits(string managementKey, CancellationToken stop) => throw new InvalidOperationException();
    Task<OpenRouterKeyUsage> IUsageServices.OpenRouterKey(string apiKey, string id, CancellationToken stop) => throw new InvalidOperationException();
    Task<OpenRouterKeyActivity> IUsageServices.OpenRouterActivity(string managementKey, string keyHash, CancellationToken stop) => throw new InvalidOperationException();
    Task<AnthropicSpendSnapshot> IUsageServices.AnthropicSpend(string adminKey, CancellationToken stop) => throw new InvalidOperationException();
}
