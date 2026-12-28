using AgentsMonitor;

namespace AgentsMonitor.Tests;

public class SpendWindowTests
{
    private static DateTimeOffset Utc(string value) => DateTimeOffset.Parse(value, System.Globalization.CultureInfo.InvariantCulture);
    private static OpenRouterSample S(double t, double u) => new(t, "k", u);

    [Fact]
    public void TestStarts()
    {
        var now = Utc("2026-11-03T10:00:00Z");
        Assert.Equal(Utc("2026-11-03T00:00:00Z"), SpendWindow.UtcDay.Start(now));
        Assert.Equal(Utc("2026-11-02T00:00:00Z"), SpendWindow.UtcWeek.Start(now));
        Assert.Equal(Utc("2026-11-01T00:00:00Z"), SpendWindow.UtcMonth.Start(now));
        Assert.Equal(Utc("2026-11-03T09:00:00Z"), SpendWindow.LastHour.Start(now));
        Assert.Equal(Utc("2026-11-02T10:00:00Z"), SpendWindow.Last24h.Start(now));
        Assert.Equal(Utc("2026-11-02T00:00:00Z"), SpendWindow.UtcWeek.Start(Utc("2026-11-08T23:59:00Z")));
    }

    [Fact]
    public void TestCalendarSpendFromKey()
    {
        var key = new OpenRouterKeyUsage { Id = "k", Label = "l", UsageDaily = 1, UsageWeekly = 2, UsageMonthly = 3 };
        Assert.Equal  (1, key.Spend(SpendWindow.UtcDay));
        Assert.Equal(2, key.Spend(SpendWindow.UtcWeek));
        Assert.Equal(3, key.Spend(SpendWindow.UtcMonth));
        Assert.Null(key.Spend(SpendWindow.LastHour));
    }

    [Fact]
    public void TestSpentMath()
    {
        var since = DateTimeOffset.FromUnixTimeSeconds(1000);
        var exact = OpenRouterHistory.Spent([S(500, 1), S(1000, 2), S(1500, 3)], since, 5, TimeSpan.MaxValue)!.Value;
        Assert.Equal(3, exact.Usd, 9); Assert.False(exact.Partial);
        var earlier = OpenRouterHistory.Spent([S(900, 2), S(1500, 3)], since, 5, TimeSpan.MaxValue)!.Value;
        Assert.Equal(3, earlier.Usd, 9); Assert.False(earlier.Partial);
        var partial = OpenRouterHistory.Spent([S(1200, 2), S(1500, 3)], since, 5, TimeSpan.MaxValue)!.Value;
        Assert.Equal(3, partial.Usd, 9); Assert.True(partial.Partial);
        Assert.Null(OpenRouterHistory.Spent([], since, 5, TimeSpan.MaxValue));
        var reset = OpenRouterHistory.Spent([S(900, 10)], since, 5, TimeSpan.MaxValue)!.Value;
        Assert.Equal(0, reset.Usd); Assert.False(reset.Partial);
    }

    [Fact]
    public void TestHistoryRoundTripAndPrune()
    {
        using var dirs = new TestDirs();
        var path = Path.Combine(dirs.New(), "history.jsonl");
        var history = new OpenRouterHistory(path);
        history.Append([S(100, 1), S(200, 2), S(300, 3)]);
        Assert.Equal(new double[] { 1, 2, 3 }, history.Load(DateTimeOffset.FromUnixTimeSeconds(0)).Select(s => s.U));
        Assert.Equal(new double[] { 2, 3 }, history.Load(DateTimeOffset.FromUnixTimeSeconds(200)).Select(s => s.U));
        var before = File.ReadAllBytes(path);
        history.Prune(DateTimeOffset.FromUnixTimeSeconds(50));
        Assert.Equal(before, File.ReadAllBytes(path));
        history.Prune(DateTimeOffset.FromUnixTimeSeconds(200));
        Assert.Equal(new double[] { 2, 3 }, history.Load(DateTimeOffset.FromUnixTimeSeconds(0)).Select(s => s.U));
    }
}
