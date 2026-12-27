using System.Globalization;

namespace AgentsMonitor;

internal sealed class OpenRouterClient(Http http, Endpoints endpoints, TimeProvider time)
{
    private const int PageSize = 100;
    private const int MaxPages = 10;

    public async Task<Seq<OpenRouterKeyUsage>> ListKeys(string managementKey, CancellationToken stop)
    {
        var all = new List<OpenRouterKeyUsage>();
        for (var page = 0; page < MaxPages; page++)
        {
            var data = await Get("keys", [("offset", (page * PageSize).ToString(CultureInfo.InvariantCulture))], managementKey, stop);
            var (keys, rawCount) = OpenRouter.DecodeKeyPage(data, time.GetUtcNow());
            all.AddRange(keys);
            if (rawCount < PageSize) break;
        }
        return all.ToSeq();
    }

    public async Task<OpenRouterBalance> Credits(string managementKey, CancellationToken stop) =>
        OpenRouter.DecodeCredits(await Get("credits", [], managementKey, stop));

    public async Task<OpenRouterKeyUsage> Key(string apiKey, string id, CancellationToken stop) =>
        OpenRouter.DecodeKey(await Get("key", [], apiKey, stop), id, time.GetUtcNow());

    public async Task<OpenRouterKeyActivity> Activity(string managementKey, string keyHash, CancellationToken stop)
    {
        var now = time.GetUtcNow();
        return OpenRouter.DecodeActivity(await Get("activity", [("api_key_hash", keyHash)], managementKey, stop), now);
    }

    private async Task<byte[]> Get(string path, (string Name, string Value)[] query, string key, CancellationToken stop)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, Http.Address(endpoints.OpenRouter, path, query));
        request.Headers.TryAddWithoutValidation("Authorization", $"Bearer {key}");
        request.Headers.TryAddWithoutValidation("Accept", "application/json");
        request.Headers.TryAddWithoutValidation("User-Agent", "agents-monitor");
        return Http.CheckedBody(await http.Send(request, stop));
    }
}
