namespace AgentsMonitor;

public interface IUsageCache
{
    Task<UsageSnapshot> Through(string folder, string? owner, Func<Task<UsageReply>> ask, CancellationToken stop);
}

public sealed record UsageReply(int Status, byte[] Body, TimeSpan? RetryAfter)
{
    public override string ToString() => $"HTTP {Status}";
}

internal sealed class UsageClient(Http http, Endpoints endpoints, IUsageCache cache, TimeProvider time)
{
    public const string UserAgent = "claude-cli/2.1.175 (external, cli)";

    public async Task<UsageSnapshot> Fetch(Credential credential, string? sharedFolder, CancellationToken stop)
    {
        if (sharedFolder is not null)
            return await cache.Through(sharedFolder, credential.Owner, () => Ask(credential.Token, stop), stop);

        var reply = await Ask(credential.Token, stop);
        return UsageSnapshot.DecodeClaude(Http.CheckedBody(reply, forbidden: false), time.GetUtcNow());
    }

    private async Task<UsageReply> Ask(string accessToken, CancellationToken stop)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, endpoints.ClaudeUsage);
        request.Headers.TryAddWithoutValidation("Authorization", $"Bearer {accessToken}");
        request.Headers.TryAddWithoutValidation("anthropic-beta", "oauth-2025-04-20");
        request.Content = new ByteArrayContent([]);
        request.Content.Headers.TryAddWithoutValidation("Content-Type", "application/json");
        request.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
        return await http.Send(request, stop);
    }
}
