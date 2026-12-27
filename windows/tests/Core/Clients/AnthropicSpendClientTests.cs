namespace AgentsMonitor.Tests;

public sealed class AnthropicSpendClientTests
{
    private const string Fixture = "fixture-value";
    private static readonly DateTimeOffset Now = new(2026, 12, 20, 12, 0, 0, TimeSpan.Zero);
    private static CancellationToken Stop => TestContext.Current.CancellationToken;

    [Theory]
    [InlineData(false, false)]
    [InlineData(true, false)]
    [InlineData(false, true)]
    public async Task PagesFollowTheSplitAndOptionalReportsCanFail(bool noDaily, bool noModels)
    {
        var handler = new ClientHandler(i => i switch
        {
            0 => ClientHandler.Reply(200, """{"data_refreshed_at":"2026-12-17T14:35:00Z"}"""),
            1 => ClientHandler.Reply(200, """
                {"data":[{"group":{"api_key_id":"work"},"cost":{"amount":"100"}},{"cost":{"amount":"500"}}],
                 "has_more":true,"next_page":"cost+next"}
                """),
            2 => ClientHandler.Reply(200, """{"data":[{"group":{"api_key_id":"work"},"cost":{"amount":"50"}}]}"""),
            3 => ClientHandler.Reply(200, """
                {"data":[{"starting_at":"2026-12-17T14:00:00Z","ending_at":"2026-12-17T15:00:00Z",
                  "results":[{"api_key_id":"work","model":"claude-sonnet-4-6","uncached_input_tokens":1000000}]}],
                 "has_more":true,"next_page":"usage-next"}
                """),
            4 => ClientHandler.Reply(200, "{}"),
            5 => ClientHandler.Reply(200, """
                {"data":[{"id":"work","name":"Work","status":"active"}],"has_more":true,"last_id":"work"}
                """),
            6 => ClientHandler.Reply(200, """{"data":[{"id":"personal","name":"Personal","status":"active"}]}"""),
            7 when noDaily => ClientHandler.Reply(503, Fixture),
            7 => ClientHandler.Reply(200, """
                {"data":[{"group":{"api_key_id":"work"},"starting_at":"2026-12-16T00:00:00Z","cost":{"amount":"150"}}]}
                """),
            8 when noModels => ClientHandler.Reply(503, Fixture),
            8 => ClientHandler.Reply(200, """
                {"data":[{"results":[{"api_key_id":"work","model":"claude-sonnet-4-6","uncached_input_tokens":1000000,
                 "cache_creation":{"ephemeral_5m_input_tokens":3,"ephemeral_1h_input_tokens":4}}]}]}
                """),
            _ => throw new InvalidOperationException(),
        });
        using var http = new Http(handler);
        var result = await new AnthropicSpendClient(http, Endpoints.Real, new TestClock(Now)).Fetch(Fixture, Stop);

        Assert.Equal(Now, result.FetchedAt);
        Assert.Equal(new DateTimeOffset(2026, 12, 17, 14, 0, 0, TimeSpan.Zero), result.CostThrough);
        Assert.Equal(result.CostThrough.AddHours(1), result.UsageThrough);
        Assert.Equal(new[] { "Work", "Personal" }, result.Keys.Select(row => row.Name));
        Assert.Equal(1.50, result.Keys[0].ActualUsd);
        Assert.Equal(3, result.Keys[0].EstimatedUsd);
        Assert.Equal(noDaily ? 0 : 31, result.Daily.Count);
        Assert.Equal(noDaily ? 0 : 31, result.Keys[0].Daily.Count);
        if (noModels) Assert.Empty(result.Keys[0].Models);
        else Assert.Equal(7, Assert.Single(result.Keys[0].Models).CacheWriteTokens);

        var queries = handler.Requests.Select(request => request.Address.Query).ToArray();
        Assert.Equal(new[]
        {
            "?starting_at=2026-11-20T00:00:00Z&limit=1",
            "?starting_at=2026-11-20T00:00:00Z&ending_at=2026-12-17T14:00:00Z&group_by%5B%5D=api_key_id&limit=1000",
            "?starting_at=2026-11-20T00:00:00Z&ending_at=2026-12-17T14:00:00Z&group_by%5B%5D=api_key_id&limit=1000&page=cost+next",
            "?starting_at=2026-12-17T14:00:00Z&bucket_width=1h&group_by%5B%5D=api_key_id&group_by%5B%5D=model&group_by%5B%5D=speed&limit=168",
            "?starting_at=2026-12-17T14:00:00Z&bucket_width=1h&group_by%5B%5D=api_key_id&group_by%5B%5D=model&group_by%5B%5D=speed&limit=168&page=usage-next",
            "?limit=1000",
            "?limit=1000&after_id=work",
            "?starting_at=2026-11-20T00:00:00Z&ending_at=2026-12-17T14:00:00Z&time_bucket_width=1d&group_by%5B%5D=api_key_id&limit=1000",
            "?starting_at=2026-11-20T00:00:00Z&bucket_width=1d&group_by%5B%5D=api_key_id&group_by%5B%5D=model&group_by%5B%5D=speed&limit=31",
        }, queries);
        foreach (var request in handler.Requests)
        {
            var cost = request.Address.AbsolutePath.EndsWith("/analytics/cost", StringComparison.Ordinal);
            Assert.Equal(Fixture, request.Headers["x-api-key"]);
            Assert.Equal("2026-10-21", request.Headers["anthropic-version"]);
            Assert.Equal(cost, request.Headers.TryGetValue("anthropic-beta", out var beta));
            if (cost) Assert.Equal("analytics-usage-cost-2026-08-24", beta);
        }
    }

    [Fact]
    public async Task KeyNamesFailureStopsTheFetch()
    {
        var handler = new ClientHandler(i => ClientHandler.Reply(i == 2 ? 403 : 200, "{}"));
        using var http = new Http(handler);
        var client = new AnthropicSpendClient(http, Endpoints.Real, new TestClock(Now));

        var error = await Assert.ThrowsAsync<UsageException>(() => client.Fetch(Fixture, Stop));
        Assert.Equal(UsageFault.Forbidden, error.Fault);
        Assert.Equal(3, handler.Requests.Length);
        Assert.EndsWith("/api_keys", handler.Requests[2].Address.AbsolutePath, StringComparison.Ordinal);
    }

    [Fact]
    public async Task RequiredReportFailsAfterTenPages()
    {
        var handler = new ClientHandler(i => ClientHandler.Reply(200, i == 0 ? "{}" : """{"has_more":true,"next_page":"next"}"""));
        using var http = new Http(handler);
        var client = new AnthropicSpendClient(http, Endpoints.Real, new TestClock(Now));

        var error = await Assert.ThrowsAsync<UsageException>(() => client.Fetch(Fixture, Stop));
        Assert.Equal(UsageFault.Decode, error.Fault);
        Assert.Equal("usage report: too many pages", error.Detail);
        Assert.Equal(11, handler.Requests.Length);
    }
}
