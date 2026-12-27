namespace AgentsMonitor;

public sealed class UsageServices : IUsageServices, IDisposable
{
    private readonly Http http, slow;
    private readonly UsageClient claude;
    private readonly CodexUsageClient codex;
    private readonly OpenRouterClient openRouter;
    private readonly AnthropicSpendClient anthropicSpend;
    private readonly GeminiRunner gemini;

    public UsageServices(AppHome home, Endpoints endpoints, IUsageCache cache, TimeProvider time, HttpMessageHandler? handler = null)
    {
        if (!home.MadeUp && endpoints != Endpoints.Real)
            throw new ArgumentException("Other servers are for tests on a made-up home only.", nameof(endpoints));

        http = new(handler);
        slow = new(handler, seconds: 15);  // Anthropic's reports take longer
        claude = new(http, endpoints, cache, time);
        codex = new(http, endpoints, time);
        openRouter = new(http, endpoints, time);
        anthropicSpend = new(slow, endpoints, time);
        gemini = new(home, time);
    }

    public Task<UsageSnapshot> Claude(Credential credential, string? sharedFolder, CancellationToken stop) =>
        claude.Fetch(credential, sharedFolder, stop);

    public Task<UsageSnapshot> OpenAI(Credential credential, CancellationToken stop) => codex.Fetch(credential, stop);

    public Task<GeminiResult> Gemini(bool fresh, CancellationToken stop) => gemini.Usage(fresh, stop);

    public Task<Seq<OpenRouterKeyUsage>> OpenRouterKeys(string managementKey, CancellationToken stop) =>
        openRouter.ListKeys(managementKey, stop);

    public Task<OpenRouterBalance> OpenRouterCredits(string managementKey, CancellationToken stop) =>
        openRouter.Credits(managementKey, stop);

    public Task<OpenRouterKeyUsage> OpenRouterKey(string apiKey, string id, CancellationToken stop) =>
        openRouter.Key(apiKey, id, stop);

    public Task<OpenRouterKeyActivity> OpenRouterActivity(string managementKey, string keyHash, CancellationToken stop) =>
        openRouter.Activity(managementKey, keyHash, stop);

    public Task<AnthropicSpendSnapshot> AnthropicSpend(string adminKey, CancellationToken stop) =>
        anthropicSpend.Fetch(adminKey, stop);

    public void Dispose()
    {
        http.Dispose();
        slow.Dispose();
    }
}
