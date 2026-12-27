using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>One account's numbers at one poll. `T` and the values of `Resets` are epoch seconds.</summary>
public sealed record UsageSample(double T, Guid Id, IReadOnlyDictionary<string, int> Percents, long? Spend, IReadOnlyDictionary<string, double>? Resets)
{
    public DateTimeOffset Date => Json.FromEpoch(T);
    public static UsageSample From(Guid account, UsageSnapshot s, DateTimeOffset at)
    {
        var percents = new Dictionary<string, int>(StringComparer.Ordinal);
        var resets = new Dictionary<string, double>(StringComparer.Ordinal);
        foreach (var limit in s.Limits)
        {
            percents[limit.Label] = limit.Percent;
            if (limit.ResetsAt is { } reset) resets[limit.Label] = Json.Epoch(reset);
            else resets.Remove(limit.Label);
        }
        return new UsageSample(Json.Epoch(at), account, percents, s.Spend is { Enabled: true } spend ? spend.UsedMinor : null,
            resets.Count > 0 ? resets : null);
    }
    public JsonObject Write()
    {
        var obj = new JsonObject
        {
            ["t"] = T,
            ["id"] = Json.Id(Id),
            ["p"] = WriteMap(Percents),
        };
        if (Spend is { } spend) obj["spend"] = spend;
        if (Resets is { } resets) obj["r"] = WriteMap(resets);
        return obj;
    }

    private static JsonObject WriteMap<T>(IReadOnlyDictionary<string, T> map) =>
        new(map.Select(pair => new KeyValuePair<string, JsonNode?>(pair.Key, JsonValue.Create(pair.Value))));
    public static UsageSample? Read(JsonNode? n)
    {
        if (Json.NumberOnly(Json.At(n, "t")) is not { } time || Json.Id(Json.At(n, "id")) is not { } id
            || ReadMap(Json.At(n, "p"), StoredJson.WholeInt) is not { } percents) return null;
        var rawSpend = Json.At(n, "spend");
        var spend = StoredJson.WholeLong(rawSpend);
        if (rawSpend is not null && spend is null) return null;
        var rawResets = Json.At(n, "r");
        var resets = ReadMap(rawResets, Json.NumberOnly);
        if (rawResets is not null && resets is null) return null;
        return new UsageSample(time, id, percents, spend, resets);
    }

    private static Dictionary<string, T>? ReadMap<T>(JsonNode? node, Func<JsonNode?, T?> read) where T : struct
    {
        if (node is not JsonObject obj) return null;
        var values = new Dictionary<string, T>(StringComparer.Ordinal);
        try
        {
            foreach (var (key, raw) in obj)
            {
                if (read(raw) is not { } value) return null;
                values[key] = value;
            }
        }
        catch (ArgumentException) { return null; }
        return values;
    }
    /// <summary>A sample turned back into rows (Swift: `UsageSnapshot(sample:)`).</summary>
    public UsageSnapshot ToSnapshot()
    {
        var rows = Percents.Select(pair =>
        {
            var (kind, model) = KindAndModel(pair.Key);
            var reset = Resets is not null && Resets.TryGetValue(pair.Key, out var epoch) ? Json.FromEpoch(epoch) : (DateTimeOffset?)null;
            return new LimitInfo(kind, pair.Value, UsageSnapshot.Graded(pair.Value), reset, model);
        });
        return new UsageSnapshot(rows.OrderBy(row => row.Kind switch
        {
            "session" => 0, "weekly_all" => 1, "monthly" => 2, "weekly_scoped" => 3, _ => 4,
        }).ThenBy(row => row.Label, StringComparer.Ordinal), null, Date);
    }

    private static (string Kind, string? Model) KindAndModel(string label)
    {
        const string week = "Week · ", session = "Session · ", month = "Month · ", separator = " · ";
        switch (label)
        {
            case "Session": return ("session", null);
            case "Week": return ("weekly_all", null);
            case "Month": return ("monthly", null);
        }
        if (label.StartsWith(week, StringComparison.Ordinal)) return ("weekly_scoped", label[week.Length..]);
        if (label.StartsWith(session, StringComparison.Ordinal)) return ("session_scoped", label[session.Length..]);
        if (label.StartsWith(month, StringComparison.Ordinal)) return ("monthly_scoped", label[month.Length..]);
        var split = label.IndexOf(separator, StringComparison.Ordinal);
        var kind = split < 0 ? label : label[..split];
        return (kind.ToLowerInvariant().Replace(' ', '_'), split < 0 ? null : label[(split + separator.Length)..]);
    }
}

/// <summary>Append-only JSON lines, one sample per line. A half last line (a crash while writing) never spoils the next one.</summary>
public sealed class UsageHistory(string path)
{
    public const int KeepDays = 90;
    public static readonly TimeSpan MinGap = TimeSpan.FromSeconds(120);
    public string FilePath { get; } = path;
    public void Append(IReadOnlyList<UsageSample> samples)
    {
        if (samples.Count > 0) JsonLines.Append(FilePath, samples.Select(sample => sample.Write()));
    }
    public Seq<UsageSample> Load(DateTimeOffset since)
    {
        var cutoff = Json.Epoch(since);
        return RelabelOldSessions(JsonLines.Read(FilePath).Select(UsageSample.Read).OfType<UsageSample>())
            .Where(sample => sample.T >= cutoff).ToSeq();
    }
    /// <summary>Both at once: reading the file is what takes long.</summary>
    public Seq<UsageSample> PruneAndLoad(DateTimeOffset before, DateTimeOffset since)
    {
        var cutoff = Json.Epoch(since);
        return RelabelOldSessions(Keep(before)).Where(sample => sample.T >= cutoff).ToSeq();
    }
    public void Prune(DateTimeOffset before) => Keep(before);
    private UsageSample[] Keep(DateTimeOffset before)
    {
        var cutoff = Json.Epoch(before);
        var all = JsonLines.Read(FilePath).Select(UsageSample.Read).OfType<UsageSample>().ToArray();
        var kept = all.Where(sample => sample.T >= cutoff).ToArray();
        if (kept.Length < all.Length) JsonLines.Rewrite(FilePath, kept.Select(sample => sample.Write()));
        return kept;
    }
    /// <summary>The samples of a file's text, with the old "Session" names corrected.</summary>
    public static Seq<UsageSample> Parse(ReadOnlySpan<byte> text) =>
        RelabelOldSessions(JsonLines.Parse(text).Select(UsageSample.Read).OfType<UsageSample>()).ToSeq();

    private static IEnumerable<UsageSample> RelabelOldSessions(IEnumerable<UsageSample> source)
    {
        var samples = source.ToArray();
        var longest = new Dictionary<(Guid Id, double Reset), double>();
        foreach (var sample in samples)
        {
            if (sample.Resets is null || !sample.Resets.TryGetValue("Session", out var reset)) continue;
            var key = (sample.Id, Math.Floor(reset));
            var left = reset - sample.T;
            longest[key] = longest.TryGetValue(key, out var previous) ? Math.Max(previous, left) : left;
        }

        // Old OpenAI history called weeks and months "Session".
        foreach (var sample in samples)
        {
            if (sample.Resets is null || !sample.Resets.TryGetValue("Session", out var reset)
                || !longest.TryGetValue((sample.Id, Math.Floor(reset)), out var length) || length <= 86400)
            {
                yield return sample;
                continue;
            }
            var label = length > 14 * 86400 ? "Month" : "Week";
            if (sample.Percents.ContainsKey(label) || sample.Resets.ContainsKey(label))
            {
                yield return sample;
                continue;
            }

            var percents = new Dictionary<string, int>(sample.Percents, StringComparer.Ordinal);
            if (percents.Remove("Session", out var percent)) percents[label] = percent;
            var resets = new Dictionary<string, double>(sample.Resets, StringComparer.Ordinal);
            resets.Remove("Session");
            resets[label] = reset;
            yield return sample with { Percents = percents, Resets = resets };
        }
    }
}

public static class Burn
{
    public static DateTimeOffset? ProjectedFull(IEnumerable<(DateTimeOffset Date, int Percent)> points, LimitInfo limit, DateTimeOffset now)
    {
        if (limit.ResetsAt is not { } reset || limit.WindowLength <= TimeSpan.Zero || limit.Percent >= 100) return null;
        var window = limit.WindowLength.TotalSeconds;
        (DateTimeOffset Date, int Percent)? first = null;
        (DateTimeOffset Date, int Percent)? last = null;
        foreach (var point in points)
        {
            if (point.Date > now || (reset - point.Date).TotalSeconds > window || (now - point.Date).TotalSeconds > window / 5)
                continue;
            first ??= point;
            last = point;
        }

        if (first is not { } start || last is not { } end || end.Percent <= start.Percent) return null;
        var span = (end.Date - start.Date).TotalSeconds;
        if (span < window / 20) return null;
        var perSecond = ((double)end.Percent - start.Percent) / span;
        var untilFull = (100 - limit.Percent) / perSecond;
        return untilFull < (reset - now).TotalSeconds ? now.AddSeconds(untilFull) : null;
    }
    /// <summary>Extra usage per day in `zone`, oldest first, the last entry today.</summary>
    public static Seq<long> ExtraUsagePerDay(IReadOnlyList<UsageSample> samples, int days, DateTimeOffset now, TimeZoneInfo zone)
    {
        var today = LocalDate(now, zone);
        var totals = new long[days];
        long? last = null;
        foreach (var sample in samples)
        {
            if (sample.Spend is not { } value) continue;
            if (last is { } previous)
            {
                var back = today.DayNumber - LocalDate(sample.Date, zone).DayNumber;
                if (back >= 0 && back < days) totals[days - 1 - back] += value >= previous ? value - previous : value;
            }
            last = value;
        }
        return new Seq<long>(totals);
    }
    /// <summary>`Month` is its first day.</summary>
    public static Seq<(DateOnly Month, long Minor)> ExtraUsagePerMonth(IReadOnlyList<UsageSample> samples, TimeZoneInfo zone)
    {
        var totals = new SortedDictionary<DateOnly, long>();
        foreach (var sample in samples)
        {
            if (sample.Spend is not { } value) continue;
            var day = LocalDate(sample.Date, zone);
            var month = new DateOnly(day.Year, day.Month, 1);
            totals[month] = Math.Max(totals.GetValueOrDefault(month), value);
        }
        return totals.Select(pair => (pair.Key, pair.Value)).ToSeq();
    }

    private static DateOnly LocalDate(DateTimeOffset date, TimeZoneInfo zone) =>
        DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(date, zone).DateTime);
}

/// <summary>JSON lines on disk, shared by the two histories.</summary>
internal static class JsonLines
{
    public static IEnumerable<JsonNode> Read(string path)
    {
        try
        {
            return StateFile.ReadBytes(path) is { } bytes ? Parse(bytes) : [];
        }
        catch (IOException) { return []; }
        catch (UnauthorizedAccessException) { return []; }
    }

    internal static List<JsonNode> Parse(ReadOnlySpan<byte> text)
    {
        var lines = new List<JsonNode>();
        while (!text.IsEmpty)
        {
            var next = text.IndexOf((byte)'\n');
            var line = next < 0 ? text : text[..next];
            if (Json.Parse(line) is { } node) lines.Add(node);
            text = next < 0 ? [] : text[(next + 1)..];
        }
        return lines;
    }
    public static void Append(string path, IEnumerable<JsonNode> lines)
    {
        var bytes = Encode(lines);
        if (bytes.Length == 0) return;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
            using var file = new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.Read);
            if (file.Length > 0)
            {
                file.Seek(-1, SeekOrigin.End);
                // Keep a partial line from spoiling the first new sample.
                if (file.ReadByte() != '\n') file.WriteByte((byte)'\n');
            }
            file.Write(bytes);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
    public static void Rewrite(string path, IEnumerable<JsonNode> lines)
    {
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                file.Write(Encode(lines));
                file.Flush(flushToDisk: true);
            }
            File.Move(temp, path, overwrite: true);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        finally
        {
            try { File.Delete(temp); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    private static byte[] Encode(IEnumerable<JsonNode> lines)
    {
        using var bytes = new MemoryStream();
        foreach (var line in lines)
        {
            byte[] encoded;
            try { encoded = Json.Bytes(line); }
            catch (ArgumentException) { continue; }
            bytes.Write(encoded);
            bytes.WriteByte((byte)'\n');
        }
        return bytes.ToArray();
    }
}
