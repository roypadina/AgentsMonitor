namespace AgentsMonitor.Tests;

public sealed class HistoryTests
{
    private static UsageSnapshot Snapshot(int session, int week, int fable, DateTimeOffset at) =>
        new([
            new LimitInfo("session", session, group: "session"),
            new LimitInfo("weekly_all", week, group: "weekly"),
            new LimitInfo("weekly_scoped", fable, model: "Fable", isActive: false, group: "weekly"),
        ], null, at);

    [Fact]
    public void TestSamplesRoundTripAndPrune()
    {
        using var dirs = new TestDirs();
        var history = new UsageHistory(Path.Combine(dirs.New("am-history"), "history.jsonl"));
        var account = Guid.NewGuid();
        var first = DateTimeOffset.FromUnixTimeSeconds(1_000);
        var second = DateTimeOffset.FromUnixTimeSeconds(2_000);
        var cutoff = DateTimeOffset.FromUnixTimeSeconds(1_500);
        var old = UsageSample.From(account, Snapshot(1, 2, 3, first), first);
        var recent = UsageSample.From(account, Snapshot(24, 21, 11, second), second);
        history.Append([old]);
        history.Append([recent]);

        AssertSamples(history.Load(DateTimeOffset.MinValue), old, recent);
        Assert.Equal(new Dictionary<string, int> { ["Session"] = 24, ["Week"] = 21, ["Week · Fable"] = 11 }, recent.Percents);
        AssertSamples(history.Load(cutoff), recent);

        history.Prune(cutoff);
        AssertSamples(history.Load(DateTimeOffset.MinValue), recent);
    }

    [Fact]
    public void TestPruneAndLoadIsPruneThenLoad()
    {
        using var dirs = new TestDirs();
        var folder = dirs.New("am-history");
        var account = Guid.NewGuid();
        UsageSample[] samples = [.. new[] { 1_000, 2_000, 3_000 }.Select(t => DateTimeOffset.FromUnixTimeSeconds(t))
            .Select(at => UsageSample.From(account, Snapshot((int)(at.ToUnixTimeSeconds() / 100), 21, 11, at), at))];
        DateTimeOffset before = DateTimeOffset.FromUnixTimeSeconds(1_500), since = DateTimeOffset.FromUnixTimeSeconds(2_500);
        UsageHistory one = new(Path.Combine(folder, "one.jsonl")), two = new(Path.Combine(folder, "two.jsonl"));
        one.Append(samples);
        two.Append(samples);

        one.Prune(before);
        AssertSamples(two.PruneAndLoad(before, since), [.. one.Load(since)]);
        AssertSamples(two.Load(DateTimeOffset.MinValue), samples[1], samples[2]);
    }

    private static void AssertSamples(Seq<UsageSample> actual, params UsageSample[] expected)
    {
        Assert.Equal(expected.Length, actual.Count);
        for (int index = 0; index < expected.Length; index++)
        {
            var sample = expected[index];
            var loaded = actual[index];
            Assert.Equal(sample.T, loaded.T);
            Assert.Equal(sample.Id, loaded.Id);
            Assert.Equal(sample.Percents, loaded.Percents);
            Assert.Equal(sample.Spend, loaded.Spend);
            Assert.Equal(sample.Resets, loaded.Resets);
        }
    }

    [Fact]
    public void TestExtraUsagePerDayAndMonth()
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(1_796_947_200 + 12 * 3600);
        UsageSample Sample(double age, int? used)
        {
            var spend = used is { } amount ? new SpendInfo(amount, 10_000, 2, "USD", 0, Severity.Normal, true) : null;
            var at = now.AddSeconds(-age);
            return UsageSample.From(Guid.NewGuid(), new UsageSnapshot([], spend, at), at);
        }

        const double day = 86400;
        UsageSample[] samples =
        [
            Sample(12 * day, 9_000), Sample(11 * day, 9_500), Sample(10 * day, 300),
            Sample(day, 1_300), Sample(day - 60, null), Sample(0, 1_450),
        ];
        Assert.Equal(new long[] { 500, 300, 0, 0, 0, 0, 0, 0, 0, 0, 1_000, 150 },
            Burn.ExtraUsagePerDay(samples, 12, now, TimeZoneInfo.Utc));
        Assert.Equal(new long[] { 0, 0, 0 }, Burn.ExtraUsagePerDay([Sample(0, 4_000)], 3, now, TimeZoneInfo.Utc));
        Assert.Equal(new long[] { 9_500, 1_450 }, Burn.ExtraUsagePerMonth(samples, TimeZoneInfo.Utc).Select(month => month.Minor));
    }

    [Fact]
    public void TestMissingFileLoadsEmpty()
    {
        using var dirs = new TestDirs();
        var history = new UsageHistory(Path.Combine(dirs.New("am-history"), "history.jsonl"));

        Assert.Empty(history.Load(DateTimeOffset.MinValue));
    }

    [Fact]
    public void TestProjectedFull()
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(100_000);
        LimitInfo Session(int percent, double hours) =>
            new("session", percent, resetsAt: now.AddHours(hours), group: "session");

        var rising = new[] { (now.AddHours(-1), 20), (now, 40) };
        var full = Burn.ProjectedFull(rising, Session(40, 4), now);
        Assert.Equal(3 * 3600, (full - now)?.TotalSeconds ?? 0, tolerance: 1);
        Assert.Null(Burn.ProjectedFull(rising, Session(40, 2), now));
        Assert.Null(Burn.ProjectedFull([(now.AddHours(-1), 40), (now, 40)], Session(40, 4), now));
        Assert.Null(Burn.ProjectedFull([(now.AddSeconds(-300), 30), (now, 40)], Session(40, 4), now));
        Assert.Null(Burn.ProjectedFull([(now.AddHours(-3), 0), (now.AddHours(-2), 90)], Session(10, 4.5), now));
    }
}
