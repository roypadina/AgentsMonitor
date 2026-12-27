namespace AgentsMonitor.Tests;

internal sealed class KitStore(IReadOnlyDictionary<Guid, UsageSnapshot?> snapshots) : IUsageServices, ICredentials
{
    public static AppStore Create(AppHome home, TestClock clock, IReadOnlyDictionary<Guid, UsageSnapshot?>? snapshots = null)
    {
        var backend = new KitStore(snapshots ?? new Dictionary<Guid, UsageSnapshot?>());
        return new AppStore(home, backend, backend, new MemorySecrets(), clock, () => [], _ => null) { Loaded = true };  // Swift's tests start from an empty store too
    }

    public Task<Credential> For(Account account, bool after401, CancellationToken stop) =>
        snapshots[account.Id] is null
            ? Task.FromException<Credential>(new CredentialException(CredentialFault.NotFound))
            : Task.FromResult(new Credential("fixture-value", AccountId: Json.Id(account.Id)));

    public Task<UsageSnapshot> Claude(Credential credential, string? sharedFolder, CancellationToken stop) =>
        Task.FromResult(snapshots[Guid.Parse(credential.AccountId!)]!);

    public Task<UsageSnapshot> OpenAI(Credential credential, CancellationToken stop) =>
        Task.FromResult(snapshots[Guid.Parse(credential.AccountId!)]!);

    public Task<GeminiResult> Gemini(bool fresh, CancellationToken stop) => throw new InvalidOperationException();
    public Task<Seq<OpenRouterKeyUsage>> OpenRouterKeys(string managementKey, CancellationToken stop) => throw new InvalidOperationException();
    public Task<OpenRouterBalance> OpenRouterCredits(string managementKey, CancellationToken stop) => throw new InvalidOperationException();
    public Task<OpenRouterKeyUsage> OpenRouterKey(string apiKey, string id, CancellationToken stop) => throw new InvalidOperationException();
    public Task<OpenRouterKeyActivity> OpenRouterActivity(string managementKey, string keyHash, CancellationToken stop) => throw new InvalidOperationException();
    public Task<AnthropicSpendSnapshot> AnthropicSpend(string adminKey, CancellationToken stop) => throw new InvalidOperationException();
}
