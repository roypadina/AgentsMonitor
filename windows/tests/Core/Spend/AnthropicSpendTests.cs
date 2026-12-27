using System.Text;
using AgentsMonitor;

namespace AgentsMonitor.Tests;

public class AnthropicSpendTests
{
    private static byte[] Bytes(string s) => Encoding.UTF8.GetBytes(s);
    private static DateTimeOffset Utc(string s) => DateTimeOffset.Parse(s, System.Globalization.CultureInfo.InvariantCulture);

    [Fact]
    public void TestCostPageCentsAndNullKey()
    {
        var page = AnthropicSpend.DecodeCost(Bytes("""{"data":[{"starting_at":"2026-12-01T00:00:00Z","ending_at":"2026-12-02T00:00:00Z","group":{"model":null,"api_key_id":"apikey_A"},"cost":{"currency":"USD","amount":"1234.500000","list_amount":"1500.0"}},{"group":{"api_key_id":null},"cost":{"currency":"USD","amount":"100"}},{"group":{"api_key_id":"apikey_B"},"cost":{"currency":"USD","amount":"5"}}],"has_more":true,"next_page":"page_X","data_refreshed_at":"2026-12-02T10:00:00Z"}"""));
        Assert.Equal(3, page.Rows.Count);
        Assert.Equal("apikey_A", page.Rows[0].Id);
        Assert.Equal(12.345, page.Rows[0].Usd, 9);
        Assert.Null(page.Rows[1].Id);
        Assert.True(page.HasMore);
        Assert.Equal("page_X", page.NextPage);
        Assert.NotNull(page.RefreshedAt);
    }

    [Fact]
    public void TestEmptyMeansNoDataYet()
    {
        var page = AnthropicSpend.DecodeCost(Bytes("""{"data":[],"has_more":false,"next_page":null,"data_refreshed_at":null}"""));
        Assert.Empty(page.Rows); Assert.Null(page.RefreshedAt); Assert.False(page.HasMore);
    }

    [Fact]
    public void TestKeysAndSnapshot()
    {
        const string json = """
            {"data":[{"id":"apikey_A","name":"alpha","partial_key_hint":"sk-ant-api03-abc...wxyz","status":"active","type":"api_key"},
                     {"id":"apikey_B","name":"beta","partial_key_hint":null,"status":"active","type":"api_key"},
                     {"id":"apikey_C","name":"old","status":"archived","type":"api_key"}],
             "first_id":"apikey_A","has_more":false,"last_id":"apikey_B"}
            """;
        var keys = AnthropicSpend.DecodeKeys(Bytes(json));
        Assert.Equal(new[] { "alpha", "beta", "old" }, keys.Keys.Select(key => key.Name));
        Assert.Equal("apikey_B", keys.LastId);

        var now = Utc("2026-12-02T20:30:00Z");
        // Fetch drops keyless rows before passing totals to Snapshot.
        var cost = new AnthropicSpend.CostPage(
            [("apikey_A", 9, null), (null, 50, null), ("apikey_gone", 1, null)], false, null, now);
        var snapshot = AnthropicSpend.Fetch(cost, [cost], [], [keys], now);
        Assert.Equal(new[] { "alpha", "apikey_gone", "beta" }, snapshot.Keys.Select(key => key.Name));
        Assert.Equal(0, snapshot.Keys.LastOrDefault()?.TotalUsd);
        Assert.Equal(false, snapshot.Keys.FirstOrDefault(key => key.Id == "apikey_gone")?.Active);
    }

    [Fact]
    public void TestSplitAtRefreshHour()
    {
        var start = Utc("2026-11-02T00:00:00Z"); var now = Utc("2026-12-02T20:30:00Z");
        Assert.Equal(Utc("2026-12-01T00:00:00Z"), AnthropicSpend.Split(Utc("2026-12-02T17:04:11Z"), start, now));
        Assert.Equal(Utc("2026-11-30T09:00:00Z"), AnthropicSpend.Split(Utc("2026-11-30T09:40:00Z"), start, now));
        Assert.Equal(start, AnthropicSpend.Split(null, start, now));
        Assert.Equal(start, AnthropicSpend.Split(Utc("2026-10-01T00:00:00Z"), start, now));
        Assert.Equal(Utc("2026-12-01T00:00:00Z"), AnthropicSpend.Split(Utc("2026-12-03T00:00:00Z"), start, now));
    }

    [Fact]
    public void TestFable51CacheReadRate()
    {
        var t = new AnthropicPricing.Tokens(0, 0, 1_000_000, 0, 0);
        Assert.Equal(0.25, AnthropicPricing.Usd(t, "claude-fable-5-1", false), 9);
        Assert.Equal(1.00, AnthropicPricing.Usd(t, "claude-fable-5", false), 9);
        Assert.Equal(0.25, AnthropicPricing.Usd(t, "claude-mythos-5-1", false), 9);
    }

    [Fact]
    public void TestDayStartIsUtc() => Assert.Equal("2026-12-02T00:00:00Z", AnthropicSpend.Iso(AnthropicSpend.DayStart(Utc("2026-12-02T23:30:00Z"))));

    [Fact]
    public void TestUsageEstimate()
    {
        const string json = """
            {"data":[{"starting_at":"2026-12-02T17:00:00Z","ending_at":"2026-12-02T18:00:00Z","results":[
              {"uncached_input_tokens":1000000,"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":1000000},
               "cache_read_input_tokens":1000000,"output_tokens":1000000,"api_key_id":"apikey_A","model":"claude-fable-5-2","speed":"standard"},
              {"uncached_input_tokens":0,"cache_creation":{},"cache_read_input_tokens":0,"output_tokens":1000000,
               "api_key_id":"apikey_A","model":"claude-opus-5-5","speed":"fast"}]},
              {"starting_at":"2026-12-02T18:00:00Z","ending_at":"2026-12-02T19:00:00Z","results":[]}],
             "has_more":false,"next_page":null}
            """;
        var page = AnthropicSpend.DecodeUsage(Bytes(json));
        Assert.Equal(98.20, page.Rows.Sum(row => row.Usd), tolerance: 1e-6);
        Assert.NotNull(page.Through);
        Assert.Equal("2026-12-02T18:00:00Z", AnthropicSpend.Iso(page.Through.Value));

        var now = Utc("2026-12-02T20:30:00Z");
        var snapshot = AnthropicSpend.Snapshot(new Dictionary<string, double> { ["apikey_A"] = 10 },
            new Dictionary<string, (string, string?, bool)>(), now, now,
            estimated: new Dictionary<string, double> { ["apikey_A"] = 5 });
        Assert.Equal(15, snapshot.Keys.FirstOrDefault()?.TotalUsd);
    }

    [Fact]
    public void TestRowsCarryTheirDay()
    {
        const string cost = """{"data":[{"starting_at":"2026-12-01T00:00:00Z","ending_at":"2026-12-02T00:00:00Z","group":{"api_key_id":"apikey_A"},"cost":{"currency":"USD","amount":"250"}}],"has_more":false}""";
        var rows = AnthropicSpend.DecodeCost(Bytes(cost)).Rows;
        Assert.NotEmpty(rows);
        Assert.Equal("2026-12-01T00:00:00Z", rows[0].Start is { } day ? AnthropicSpend.Iso(day) : null);

        const string usage = """{"data":[{"starting_at":"2026-12-02T17:00:00Z","ending_at":"2026-12-02T18:00:00Z","results":[{"output_tokens":1000000,"api_key_id":"apikey_A","model":"claude-opus-5-5","speed":"standard"}]}],"has_more":false}""";
        var hours = AnthropicSpend.DecodeUsage(Bytes(usage)).Rows;
        Assert.NotEmpty(hours);
        Assert.Equal("2026-12-02T17:00:00Z", hours[0].Start is { } hour ? AnthropicSpend.Iso(hour) : null);
    }

    [Fact]
    public void TestDailyCoversEveryDayThroughToday()
    {
        var now = Utc("2026-12-14T09:30:00Z"); var today = AnthropicSpend.DayStart(now); var start = today.AddDays(-30);
        var days = AnthropicSpend.Daily(new Dictionary<DateTimeOffset, double> { [start] = 4, [start.AddDays(1)] = 6 }, new Dictionary<DateTimeOffset, double> { [today.AddDays(-1)] = 2, [today] = 1.5 }, start, now);
        Assert.Equal(31, days.Count); Assert.Equal(4, days[0].TotalUsd); Assert.Equal(6, days[1].ActualUsd);
        Assert.Equal(2, days[29].EstimatedUsd); Assert.Equal(today, days[^1].Day); Assert.Equal(1.5, days[^1].TotalUsd);
        Assert.Equal(13.5, days.Sum(d => d.TotalUsd), 9);
    }

    [Fact]
    public void TestModelUsageKeepsKeyModelAndTokens()
    {
        const string json = """
            {"data":[{"starting_at":"2026-12-01T00:00:00Z","ending_at":"2026-12-02T00:00:00Z","results":[
               {"api_key_id":"apikey_A","model":"claude-opus-5-5","speed":"standard","uncached_input_tokens":1000000,"output_tokens":100000,
                "cache_read_input_tokens":2000000,"cache_creation":{"ephemeral_5m_input_tokens":0,"ephemeral_1h_input_tokens":0}},
               {"api_key_id":null,"model":"claude-opus-5-5","uncached_input_tokens":5,"output_tokens":5}]}],
             "has_more":true,"next_page":"page_Y"}
            """;
        var page = AnthropicSpend.DecodeModelUsage(Bytes(json));
        Assert.Equal(2, page.Rows.Count);
        Assert.Equal("apikey_A", page.Rows[0].Id);
        Assert.Equal("claude-opus-5-5", page.Rows[0].Model);
        Assert.Equal(100_000, page.Rows[0].Tokens.Output);
        Assert.True(page.Rows[0].Usd > 0);
        Assert.Null(page.Rows[1].Id);
        Assert.True(page.HasMore);
        Assert.Equal("page_Y", page.NextPage);
        Assert.Throws<UsageException>(() => AnthropicSpend.DecodeModelUsage("[]"u8));
    }

    [Fact]
    public void TestPerKeyDailySeries()
    {
        var now = Utc("2026-12-14T12:00:00Z");
        var today = OpenRouter.UtcDayStart(now);
        var start = today.AddDays(-30);
        var names = new Dictionary<string, (string Name, string? Hint, bool Active)>
        {
            ["apikey_A"] = ("alpha", null, true),
            ["apikey_B"] = ("beta", null, true)
        };
        var snapshot = AnthropicSpend.Snapshot(
            new Dictionary<string, double> { ["apikey_A"] = 7 }, names, today.AddDays(-1), now,
            estimated: new Dictionary<string, double> { ["apikey_A"] = 2 },
            keyActualByDay: new Dictionary<string, Dictionary<DateTimeOffset, double>>
            {
                ["apikey_A"] = new() { [start] = 3, [today.AddDays(-2)] = 4 }
            },
            keyEstimatedByDay: new Dictionary<string, Dictionary<DateTimeOffset, double>>
            {
                ["apikey_A"] = new() { [today] = 2 }
            },
            windowStart: start,
            models: new Dictionary<string, Seq<AnthropicModelUse>> { ["apikey_A"] = [new("m", 9, 1, 2, 3, 4)] });

        var a = snapshot.Keys.First(key => key.Id == "apikey_A");
        var b = snapshot.Keys.First(key => key.Id == "apikey_B");
        Assert.Equal(31, a.Daily.Count);
        Assert.Equal(3, a.Daily.FirstOrDefault()?.ActualUsd);
        Assert.Equal(today, a.Daily.LastOrDefault()?.Day);
        Assert.Equal(2, a.Daily.LastOrDefault()?.EstimatedUsd);
        Assert.Equal(9, a.Daily.Sum(day => day.TotalUsd), tolerance: 1e-9);
        Assert.Equal(10, a.Models.FirstOrDefault()?.TotalTokens);
        Assert.Equal(31, b.Daily.Count);
        Assert.Equal(0, b.Daily.Sum(day => day.TotalUsd));

        var failed = AnthropicSpend.Snapshot(new Dictionary<string, double>(), names, today, now);
        Assert.All(failed.Keys, key =>
        {
            Assert.Empty(key.Daily);
            Assert.Empty(key.Models);
        });
    }
}
