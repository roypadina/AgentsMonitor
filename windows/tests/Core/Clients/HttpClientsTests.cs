using System.Net;
using System.Net.Sockets;

namespace AgentsMonitor.Tests;

public sealed class HttpClientsTests
{
    private const string Fixture = "fixture-value";
    private static readonly DateTimeOffset Now = new(2026, 12, 20, 12, 0, 0, TimeSpan.Zero);
    private static CancellationToken Stop => TestContext.Current.CancellationToken;

    [Theory]
    [InlineData(301, UsageFault.Http, UsageFault.Http)]
    [InlineData(308, UsageFault.Http, UsageFault.Http)]
    [InlineData(400, UsageFault.Http, UsageFault.Http)]
    [InlineData(401, UsageFault.Unauthorized, UsageFault.Unauthorized)]
    [InlineData(403, UsageFault.Unauthorized, UsageFault.Forbidden)]
    [InlineData(429, UsageFault.RateLimited, UsageFault.RateLimited)]
    [InlineData(500, UsageFault.Http, UsageFault.Http)]
    public async Task StatusAndHeaders(int status, UsageFault loginFault, UsageFault keyFault)
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var endpoints = Endpoints.Test(home, new("http://127.0.0.1:9090/"));
        var handler = new ClientHandler(_ => ClientHandler.Reply(status, Fixture));
        using var services = new UsageServices(home, endpoints, new Cache(), new TestClock(Now), handler);
        var credential = new Credential(Fixture, "work-account");

        await Fault(() => services.Claude(credential, null, Stop), loginFault, status);
        await Fault(() => services.OpenAI(credential, Stop), loginFault, status);
        await Fault(() => services.OpenRouterKeys(Fixture, Stop), keyFault, status);
        await Fault(() => services.OpenRouterCredits(Fixture, Stop), keyFault, status);
        await Fault(() => services.OpenRouterKey(Fixture, "work", Stop), keyFault, status);
        await Fault(() => services.OpenRouterActivity(Fixture, "work/weekly", Stop), keyFault, status);
        await Fault(() => services.AnthropicSpend(Fixture, Stop), keyFault, status);

        var requests = handler.Requests;
        Assert.Equal(7, requests.Length);
        var claude = requests[0];
        Assert.Equal(endpoints.ClaudeUsage, claude.Address);
        AssertHeaders(claude, ("Authorization", $"Bearer {Fixture}"), ("anthropic-beta", "oauth-2025-04-20"),
            ("Content-Type", "application/json"), ("User-Agent", "claude-cli/2.1.175 (external, cli)"));

        var codex = requests[1];
        Assert.Equal(endpoints.CodexUsage, codex.Address);
        AssertHeaders(codex, ("Authorization", $"Bearer {Fixture}"), ("Accept", "application/json"), ("originator", "codex_cli_rs"),
            ("User-Agent", "codex_cli_rs/0.153.2"), ("chatgpt-account-id", "work-account"));

        var paths = new[] { "keys?offset=0", "credits", "key", "activity?api_key_hash=work/weekly" };
        for (var i = 0; i < paths.Length; i++)
        {
            var router = requests[i + 2];
            Assert.Equal(new Uri(endpoints.OpenRouter, paths[i]), router.Address);
            AssertHeaders(router, ("Authorization", $"Bearer {Fixture}"), ("Accept", "application/json"),
                ("User-Agent", "agents-monitor"));
        }

        var spend = requests[6];
        Assert.Equal(new Uri(endpoints.AnthropicAdmin, "analytics/cost?starting_at=2026-11-20T00:00:00Z&limit=1"), spend.Address);
        AssertHeaders(spend, ("x-api-key", Fixture), ("anthropic-version", "2026-10-21"), ("Accept", "application/json"),
            ("User-Agent", "agents-monitor"), ("anthropic-beta", "analytics-usage-cost-2026-08-24"));

        Assert.All(requests, request =>
        {
            Assert.Equal(HttpMethod.Get, request.Method);
            Assert.Empty(request.Body);
        });
    }

    [Theory]
    [InlineData(200, null)]
    [InlineData(429, "3.5")]
    [InlineData(429, "Fri, 20 Nov 2026 12:00:00 GMT")]
    [InlineData(403, null)]
    public async Task SharedClaudePassesRawReplyAndOwnerToTheCache(int status, string? retry)
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var folder = Path.Combine(home.UserHome, "work");
        var endpoints = Endpoints.Test(home, new("http://127.0.0.1:9090/"));
        var handler = new ClientHandler(_ =>
        {
            var response = ClientHandler.Reply(status, "{}");
            if (retry is not null) response.Headers.TryAddWithoutValidation("Retry-After", retry);
            return response;
        });
        var cache = new Cache();
        using var services = new UsageServices(home, endpoints, cache, new TestClock(Now), handler);

        await Assert.ThrowsAsync<CacheReached>(() => services.Claude(new(Fixture, Owner: "work-owner"), folder, Stop));
        Assert.Equal(folder, cache.Folder);
        Assert.Equal("work-owner", cache.Owner);
        Assert.Equal(Stop, cache.Stop);
        var reply = Assert.IsType<UsageReply>(cache.Reply);
        Assert.Equal(status, reply.Status);
        Assert.Equal("{}", System.Text.Encoding.UTF8.GetString(reply.Body));
        Assert.Equal(retry == "3.5" ? TimeSpan.FromSeconds(3.5) : (TimeSpan?)null, reply.RetryAfter);
        Assert.Single(handler.Requests);
    }

    [Theory]
    [InlineData(200)]
    [InlineData(299)]
    public async Task LoginClientsDecodeSuccessfulReplies(int status)
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var handler = new ClientHandler(_ => ClientHandler.Reply(status, "{}"));
        using var services = new UsageServices(home, Endpoints.Test(home, new("http://127.0.0.1:9090/")), new Cache(), new TestClock(Now), handler);

        Assert.Equal(Now, (await services.Claude(new(Fixture), null, Stop)).FetchedAt);
        Assert.Equal(Now, (await services.OpenAI(new(Fixture), Stop)).FetchedAt);
        Assert.False(handler.Requests[1].Headers.ContainsKey("chatgpt-account-id"));
    }

    [Fact]
    public async Task OpenRouterPagesByRawCountAndStopsAtTen()
    {
        var full = "{\"data\":[" + string.Join(",", Enumerable.Repeat("{}", 99).Append("{\"hash\":\"work\",\"label\":\"Work\"}")) + "]}";
        var handler = new ClientHandler(_ => ClientHandler.Reply(200, full));
        using var http = new Http(handler);
        var client = new OpenRouterClient(http, Endpoints.Real, new TestClock(Now));

        var keys = await client.ListKeys(Fixture, Stop);
        Assert.Equal(10, keys.Count);
        Assert.All(keys, k => Assert.Equal("work", k.Id));
        Assert.Equal(Enumerable.Range(0, 10).Select(i => $"?offset={i * 100}"), handler.Requests.Select(r => r.Address.Query));
    }

    [Fact]
    public async Task OpenRouterDecodesKeyBalanceAndActivity()
    {
        var handler = new ClientHandler(i => ClientHandler.Reply(200, i switch
        {
            0 => """{"data":{"name":"Work","usage":3.5}}""",
            1 => """{"data":{"total_credits":10,"total_usage":3.5}}""",
            _ => """{"data":[{"date":"2026-12-19","usage":3.5,"requests":2}]}""",
        }));
        using var http = new Http(handler);
        var client = new OpenRouterClient(http, Endpoints.Real, new TestClock(Now));

        var key = await client.Key(Fixture, "work", Stop);
        Assert.Equal("work", key.Id);
        Assert.Equal(3.5, key.Usage);
        Assert.Equal(6.5, (await client.Credits(Fixture, Stop)).Usd);
        var activity = await client.Activity(Fixture, "work", Stop);
        Assert.Equal(30, activity.Days.Count);
        Assert.Equal(3.5, activity.Usd);
        Assert.Equal(2, activity.Requests);
    }

    [Theory]
    [InlineData(SocketError.TimedOut, "timed out")]
    [InlineData(SocketError.NetworkUnreachable, "no internet connection")]
    [InlineData(SocketError.ConnectionReset, "connection lost")]
    [InlineData(SocketError.HostNotFound, "server not found")]
    [InlineData(SocketError.ConnectionRefused, "connection refused")]
    public async Task SocketReasonsDoNotExposeExceptionText(SocketError error, string reason)
    {
        using var http = new Http(new ClientHandler(_ => throw new HttpRequestException(Fixture, new SocketException((int)error))));
        using var request = new HttpRequestMessage(HttpMethod.Get, Endpoints.Real.ClaudeUsage);

        var fault = await Fault(() => http.Send(request, Stop), UsageFault.Transport, 0);
        Assert.Equal(reason, fault.Detail);
    }

    [Theory]
    [InlineData(HttpRequestError.SecureConnectionError, "secure connection failed")]
    [InlineData(HttpRequestError.NameResolutionError, "server not found")]
    [InlineData(HttpRequestError.InvalidResponse, null)]
    public async Task HttpReasonsDoNotExposeExceptionText(HttpRequestError error, string? reason)
    {
        using var http = new Http(new ClientHandler(_ => throw new HttpRequestException(error, Fixture)));
        using var request = new HttpRequestMessage(HttpMethod.Get, Endpoints.Real.ClaudeUsage);

        var fault = await Fault(() => http.Send(request, Stop), UsageFault.Transport, 0);
        if (reason is not null) Assert.Equal(reason, fault.Detail);
        Assert.NotEmpty(fault.Detail);
        Assert.False(char.IsUpper(fault.Detail[0]));
        Assert.False(fault.Detail.EndsWith('.'));
    }

    [Fact]
    public void ProductionHandlerDisablesRedirectsAndCookies()
    {
        using var handler = Http.CreateHandler();
        Assert.False(handler.AllowAutoRedirect);
        Assert.False(handler.UseCookies);
        Assert.Equal(DecompressionMethods.All, handler.AutomaticDecompression);
    }

    private static void AssertHeaders(ClientRequest request, params (string Name, string Value)[] expected)
    {
        Assert.Equal(expected.Length, request.Headers.Count);
        foreach (var (name, value) in expected)
            Assert.Equal(value, request.Headers[name]);
    }

    private static async Task<UsageException> Fault(Func<Task> action, UsageFault expected, int status)
    {
        var fault = await Assert.ThrowsAsync<UsageException>(action);
        Assert.Equal(expected, fault.Fault);
        Assert.Equal(status, fault.Status);
        Assert.Null(fault.InnerException);
        Assert.DoesNotContain(Fixture, fault.ToString(), StringComparison.Ordinal);
        Assert.DoesNotContain(Fixture, fault.Detail, StringComparison.Ordinal);
        return fault;
    }

    private sealed class CacheReached : Exception;

    private sealed class Cache : IUsageCache
    {
        public string? Folder { get; private set; }
        public string? Owner { get; private set; }
        public CancellationToken Stop { get; private set; }
        public UsageReply? Reply { get; private set; }

        public async Task<UsageSnapshot> Through(string folder, string? owner, Func<Task<UsageReply>> ask, CancellationToken stop)
        {
            (Folder, Owner, Stop) = (folder, owner, stop);
            Reply = await ask();
            throw new CacheReached();
        }
    }
}
