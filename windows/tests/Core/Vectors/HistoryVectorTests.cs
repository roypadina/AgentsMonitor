using System.Text;
using System.Text.Json.Nodes;
using static AgentsMonitor.Tests.Vectors.Dumps;

namespace AgentsMonitor.Tests.Vectors;

public class HistoryVectorTests
{
    /// <summary>Operations of `history.json` that StoreRuleVectorTests runs.</summary>
    private static bool Elsewhere(VectorCase c) => c.Operation is "lastKnownSnapshot" or "nextPollDelay" or "backoff";

    [Fact]
    public void EveryCase()
    {
        using var dirs = new TestDirs();
        var files = 0;
        string NewFile() => Path.Combine(dirs.New(), $"history{files++}.jsonl");
        VectorFile.Run("history", c =>
        {
            switch (c.Operation)
            {
                case "load":
                    var path = NewFile();
                    if (Json.Str(c.In, "lines") is { } lines) File.WriteAllText(path, lines);
                    return A(new UsageHistory(path).Load(c.Date("since")), s => s.Write());
                case "snapshot":
                    return Snapshot(UsageSample.Read(Json.At(c.In, "sample"))!.ToSnapshot());
                case "sample":
                    return UsageSample.From(Guid.Parse(c.S("id")), ReadSnapshot(Json.At(c.In, "snapshot")!, c.Now), c.Now).Write();
                case "append":
                    var written = NewFile();
                    new UsageHistory(written).Append([UsageSample.From(Guid.Parse(c.S("id")), ReadSnapshot(Json.At(c.In, "snapshot")!, c.Now), c.Now)]);
                    var bytes = File.ReadAllBytes(written);
                    var text = Encoding.UTF8.GetString(bytes);
                    // The order of the keys in a line is free: both sides are compared as JSON.
                    c.Out["line"] = Json.Parse(Json.Str(c.Out, "line")!);
                    return O(("finalNewline", bytes is [.., 0x0A]), ("line", text.Count(x => x == '\n') == 1 ? Json.Parse(text.TrimEnd('\n')) : JsonValue.Create(text)));
                case "projectedFull":
                    var points = Json.Arr(c.In, "points")!.Select(p => (Json.FromEpoch(Json.Num(p, "date")!.Value), Json.Int(p, "percent")!.Value));
                    return O(("date", Burn.ProjectedFull(points, ReadLimit(Json.At(c.In, "limit")!), c.Now)));
                case "extraUsage":
                    var zone = TimeZoneInfo.FindSystemTimeZoneById(c.S("timeZone"));
                    var samples = Json.Arr(c.In, "samples")!.Select(s => UsageSample.Read(s)!).ToList();
                    double Start(DateOnly month)
                    {
                        var local = month.ToDateTime(TimeOnly.MinValue);
                        return Json.Epoch(new DateTimeOffset(local, zone.GetUtcOffset(local)));
                    }
                    var months = Burn.ExtraUsagePerMonth(samples, zone);
                    // The empty case dumps the months' amounts only.
                    return O(("daily", A(Burn.ExtraUsagePerDay(samples, (int)c.N("days"), c.Now, zone), d => d)),
                        ("monthly", samples.Count == 0 ? A(months, m => m.Minor) : A(months, m => O(("month", Start(m.Month)), ("minor", m.Minor)))));
                default: throw new ArgumentException(c.Operation);
            }
        }, only: c => !Elsewhere(c));
    }
}
