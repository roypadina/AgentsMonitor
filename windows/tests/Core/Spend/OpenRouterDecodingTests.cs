using System.Globalization;
using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

public sealed class OpenRouterDecodingTests
{
    internal static byte[] Fixture(string name) =>
        File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "fixtures", name + ".json"));

    private static DateTimeOffset Utc(string text) => DateTimeOffset.Parse(text, CultureInfo.InvariantCulture);

    [Fact]
    public void TestKeyList()
    {
        var now = Utc("2026-11-03T10:00:00Z");
        var (keys, _) = OpenRouter.DecodeKeyPage(Fixture("openrouter_keys"), now);
        Assert.Equal(new[] { "prod-agent", "research", "ci-runner" }, keys.Select(key => key.Name));
        Assert.Equal(64, keys[0].Id.Length);
        Assert.Equal(60, keys[0].CapPercent);
        Assert.Equal(Severity.Normal, keys[0].CapSeverity);
        Assert.Equal(3.2, keys[0].UsageDaily, tolerance: 0.001);
        Assert.Null(keys[1].CapPercent);
        Assert.Equal(0, keys[2].CapPercent);
        Assert.Equal(Utc("2030-01-01T00:00:00Z"), keys[2].ExpiresAt);
        Assert.Equal(Utc("2026-11-04T00:00:00Z"), keys[0].CapResetsAt(now));
    }

    [Fact]
    public void TestExpiredExpiryTreatedAsAbsent()
    {
        var (keys, _) = OpenRouter.DecodeKeyPage(Fixture("openrouter_keys"), Utc("2031-01-01T00:00:00Z"));
        Assert.Null(keys[2].ExpiresAt);
    }

    [Fact]
    public void TestSingleKeyWithBudget()
    {
        var now = Utc("2026-11-03T10:00:00Z");
        var key = OpenRouter.DecodeKey(Fixture("openrouter_key"), "pasted:X", now);
        Assert.Equal("pasted:X", key.Id);
        Assert.Null(key.Limit);
        Assert.Equal(50, key.Budget?.LimitUsd);
        Assert.Equal(25, key.CapPercent);
        Assert.Equal(37.5, key.CapRemaining ?? 0, tolerance: 0.001);
        Assert.Equal(Utc("2026-12-01T00:00:00Z"), key.CapResetsAt(now));
    }

    [Fact]
    public void TestCredits()
    {
        var balance = OpenRouter.DecodeCredits(Fixture("openrouter_credits"));
        Assert.Equal(42.17, balance.Usd, tolerance: 0.001);
    }

    [Fact]
    public void TestBadPayloads()
    {
        var now = Utc("2026-11-03T10:00:00Z");
        var error = Assert.Throws<UsageException>(() => OpenRouter.DecodeKeyPage("""{"data":{}}"""u8, now));
        Assert.Equal(UsageFault.Decode, error.Fault);
        Assert.Throws<UsageException>(() => OpenRouter.DecodeCredits("[]"u8));

        var (skipped, _) = OpenRouter.DecodeKeyPage("""{"data":[{"label":"x"},{"hash":"h","label":"y"}]}"""u8, now);
        Assert.Equal(new[] { "h" }, skipped.Select(key => key.Id));
        var (viaKeys, _) = OpenRouter.DecodeKeyPage("""{"keys":[{"hash":"h","label":"y"}]}"""u8, now);
        Assert.Single(viaKeys);
    }

    [Fact]
    public void TestConfigLenientDecode()
    {
        var config = OpenRouterKeyConfig.Read(JsonNode.Parse("""{"id":"x","source":"managed"}"""));
        Assert.NotNull(config);
        Assert.Equal(Placement.More, config.Placement);
        Assert.Equal("OpenRouter key", config.DisplayName);
    }

    [Fact]
    public void TestFormatting()
    {
        Assert.Equal("$3.20", OpenRouter.FormatUsd(3.2));
        Assert.Equal("$123", OpenRouter.FormatUsdCompact(123.4));
        Assert.Equal("$99.99", OpenRouter.FormatUsdCompact(99.994));
    }

    [Fact]
    public void TestResets()
    {
        var wed = Utc("2026-11-04T12:00:00Z");
        Assert.Equal(Utc("2026-11-04T00:00:00Z"), OpenRouter.NextUtcReset("daily", Utc("2026-11-03T10:00:00Z")));
        Assert.Equal(Utc("2026-11-09T00:00:00Z"), OpenRouter.NextUtcReset("weekly", wed));
        Assert.Equal(Utc("2026-12-01T00:00:00Z"), OpenRouter.NextUtcReset("monthly", wed));
        Assert.Null(OpenRouter.NextUtcReset(null, wed));
        Assert.Null(OpenRouter.NextUtcReset("hourly", wed));
        Assert.Equal(Utc("2026-11-02T00:00:00Z"), OpenRouter.UtcWindowStart("weekly", Utc("2026-11-08T23:59:00Z")));
    }

    [Fact]
    public void TestPastedIds()
    {
        var id = Guid.NewGuid();
        Assert.Equal(id, OpenRouter.PastedGuid(OpenRouter.PastedId(id)));
        Assert.Null(OpenRouter.PastedGuid("abc"));
    }

    [Fact]
    public void TestActivitySumsRowsPerDayAndModelAndFillsThirtyDays()
    {
        var json = """
            {"data":[
             {"date":"2026-12-13","model":"openai/gpt-4.1","usage":1.5,"byok_usage_inference":0.5,"requests":5,"prompt_tokens":100,"completion_tokens":50,"reasoning_tokens":10},
             {"date":"2026-12-13","model":"anthropic/claude-sonnet","usage":3,"requests":2,"prompt_tokens":30,"completion_tokens":20,"reasoning_tokens":0},
             {"date":"2026-12-13 00:00:00","model":"openai/gpt-4.1","usage":1,"requests":1,"prompt_tokens":1,"completion_tokens":1,"reasoning_tokens":0},
             {"date":"2026-11-20","model":"openai/gpt-4.1","usage":2,"requests":4,"prompt_tokens":8,"completion_tokens":8,"reasoning_tokens":0},
             {"date":"garbage","model":"x","usage":99}
            ]}
            """u8;
        var now = Utc("2026-12-14T09:00:00Z");
        var activity = OpenRouter.DecodeActivity(json, now);
        Assert.Equal(30, activity.Days.Count);
        var last = activity.Days[^1];
        Assert.Equal(TimeSpan.FromDays(1), OpenRouter.UtcDayStart(now) - last.Day);
        Assert.Equal(6, last.Usd, tolerance: 1e-9);
        Assert.Equal(8, last.Requests);
        Assert.Equal(8, activity.Usd, tolerance: 1e-9);
        Assert.Equal(new[] { "openai/gpt-4.1", "anthropic/claude-sonnet" }, activity.Models.Select(model => model.Model));
        var gpt = activity.Models.FirstOrDefault(model => model.Model == "openai/gpt-4.1");
        Assert.Equal(10, gpt?.Requests);
        Assert.Equal(10, gpt?.ReasoningTokens);
        Assert.Equal(12, activity.Requests);
        Assert.Throws<UsageException>(() => OpenRouter.DecodeActivity("""{"error":"x"}"""u8, now));
    }
}
