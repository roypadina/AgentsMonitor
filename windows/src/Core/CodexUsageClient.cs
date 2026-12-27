namespace AgentsMonitor;

internal sealed class CodexUsageClient(Http http, Endpoints endpoints, TimeProvider time)
{
    public const string UserAgent = "codex_cli_rs/0.153.2";

    public async Task<UsageSnapshot> Fetch(Credential credential, CancellationToken stop)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, endpoints.CodexUsage);
        request.Headers.TryAddWithoutValidation("Authorization", $"Bearer {credential.Token}");
        request.Headers.TryAddWithoutValidation("Accept", "application/json");
        request.Headers.TryAddWithoutValidation("originator", "codex_cli_rs");
        request.Headers.TryAddWithoutValidation("User-Agent", UserAgent);
        if (credential.AccountId is { } accountId)
            request.Headers.TryAddWithoutValidation("chatgpt-account-id", accountId);

        var reply = await http.Send(request, stop);
        return OpenAI.Decode(Http.CheckedBody(reply, forbidden: false), time.GetUtcNow());
    }
}
