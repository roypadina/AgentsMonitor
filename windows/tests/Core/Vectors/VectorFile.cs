using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests.Vectors;

internal sealed record VectorCase(string File, string Name, JsonNode In, JsonNode Out)
{
    public string Operation => Json.Str(In, "operation") ?? "";
    public string S(string key) => Json.Str(In, key) ?? throw new InvalidOperationException($"input has no text {key}");
    public double N(string key) => Json.Num(In, key) ?? throw new InvalidOperationException($"input has no number {key}");
    public double? NOrNull(string key) => Json.Num(In, key);
    public bool B(string key) => Json.Bool(In, key) ?? throw new InvalidOperationException($"input has no flag {key}");
    public DateTimeOffset Date(string key) => Json.FromEpoch(N(key));
    public DateTimeOffset Now => Date("now");
    public byte[] Utf8(string key) => Encoding.UTF8.GetBytes(S(key));
}

/// <summary>Runs every case of one vector file and lists all that differ.</summary>
internal static class VectorFile
{
    public static List<VectorCase> Cases(string file)
    {
        var path = Path.Combine(AppContext.BaseDirectory, "vectors", file + ".json");
        var root = Json.Parse(System.IO.File.ReadAllBytes(path)) ?? throw new InvalidOperationException($"{file}: not JSON");
        var cases = Json.Arr(root, "cases")!.Select(c => new VectorCase(file, Json.Str(c, "name")!, Json.At(c, "in")!.DeepClone(), Json.At(c, "out")!.DeepClone())).ToList();
        Assert.NotEmpty(cases);
        return cases;
    }

    /// <param name="skip">The reason a case cannot apply, or null. Skipped cases are listed in the test's output.</param>
    /// <param name="only">The cases this test answers for; the others belong to another test of the same file.</param>
    public static void Run(string file, Func<VectorCase, JsonNode?> run, Func<VectorCase, string?>? skip = null, Func<VectorCase, bool>? only = null)
    {
        var cases = Cases(file).Where(c => only?.Invoke(c) ?? true).ToList();
        Assert.NotEmpty(cases);
        var bad = new List<string>();
        var skipped = new List<string>();
        foreach (var c in cases)
        {
            if (skip?.Invoke(c) is { } reason) { skipped.Add($"{c.Name}: {reason}"); continue; }
            try
            {
                var actual = run(c);
                var diffs = new List<string>();
                Compare(c.Out, actual, "out", diffs);
                if (diffs.Count > 0) bad.Add($"[{c.Name}] {string.Join("; ", diffs.Take(6))}{(diffs.Count > 6 ? $"; +{diffs.Count - 6} more" : "")}");
            }
            catch (Exception e)
            {
                var at = e.StackTrace?.Split('\n').FirstOrDefault(l => l.Contains(" in ")) ?? "";
                bad.Add($"[{c.Name}] threw {e.GetType().Name}: {e.Message.Split('\n')[0]} {at.Trim()}");
            }
        }
        var log = TestContext.Current.TestOutputHelper;
        log?.WriteLine($"{file}: {cases.Count - skipped.Count} run, {skipped.Count} skipped, {bad.Count} differ");
        foreach (var s in skipped) log?.WriteLine("skipped " + s);
        Assert.True(bad.Count == 0, $"{file}: {bad.Count} of {cases.Count - skipped.Count} cases differ\n" + string.Join("\n", bad));
    }

    /// <summary>By content. Numbers within 1e-9 relative, but never more than a microsecond apart (epoch times are large).</summary>
    private static void Compare(JsonNode? want, JsonNode? got, string at, List<string> diffs)
    {
        switch (want, got)
        {
            case (null, null): return;
            case (JsonObject w, JsonObject g):
                foreach (var (k, v) in w)
                    if (g.ContainsKey(k)) Compare(v, g[k], $"{at}.{k}", diffs);
                    else diffs.Add($"{at}.{k} missing (want {Short(v)})");
                foreach (var (k, v) in g)
                    if (!w.ContainsKey(k)) diffs.Add($"{at}.{k} extra {Short(v)}");
                return;
            case (JsonArray w, JsonArray g):
                if (w.Count != g.Count) diffs.Add($"{at} has {g.Count} items, want {w.Count}: got {Short(g)}");
                for (var i = 0; i < Math.Min(w.Count, g.Count); i++) Compare(w[i], g[i], $"{at}[{i}]", diffs);
                return;
            case (JsonValue w, JsonValue g) when w.GetValueKind() == g.GetValueKind():
                switch (w.GetValueKind())
                {
                    case JsonValueKind.Number:
                        double a = double.Parse(w.ToJsonString(), CultureInfo.InvariantCulture), b = double.Parse(g.ToJsonString(), CultureInfo.InvariantCulture);
                        if (Math.Abs(a - b) <= Math.Min(1e-9 * Math.Max(Math.Abs(a), Math.Abs(b)), 1e-6)) return;
                        break;
                    case JsonValueKind.String when string.Equals(w.GetValue<string>(), g.GetValue<string>(), StringComparison.Ordinal): return;
                    case JsonValueKind.True or JsonValueKind.False: return;
                }
                break;
        }
        diffs.Add($"{at} is {Short(got)}, want {Short(want)}");
    }

    private static string Short(JsonNode? n) => n is null ? "null" : Json.Text(n) is var t && t.Length > 160 ? t[..160] + "…" : Json.Text(n);
}
