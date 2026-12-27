using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace AgentsMonitor;

public enum GeminiFault { ToolMissing, SignedOut, ApiKeyLogin, TimedOut, Unreadable, Failed }

/// <summary>An answer of Google's tool or the reason there is none.</summary>
public sealed record GeminiResult(UsageSnapshot? Snapshot, GeminiFault? Fault)
{
    public static implicit operator GeminiResult(UsageSnapshot s) => new(s, null);
    public static implicit operator GeminiResult(GeminiFault f) => new(null, f);
}

/// <summary>The decoding half of `Gemini.swift`; starting the tool is `GeminiRunner`'s.</summary>
public static class Gemini
{
    public static UsageSnapshot Decode(ReadOnlySpan<byte> json, DateTimeOffset fetchedAt)
    {
        JsonArray? groups;
        try { groups = Groups(Json.Parse(json), 0); }
        catch (ArgumentException) { throw new UsageException(UsageFault.Decode); }
        if (groups is null) throw new UsageException(UsageFault.Decode);

        var names = groups.Select(group => Regex.Replace(Json.Str(group, "name") ?? "", @"\A[\p{Zs}\t\u200B]+|[\p{Zs}\t\u200B]+\z", "")).ToArray();
        var main = Array.FindIndex(names, name => CultureInfo.CurrentCulture.CompareInfo.IndexOf(name, "gemini", CompareOptions.IgnoreCase) >= 0);
        var limits = new List<LimitInfo>();
        var notes = new List<string>();
        var numbers = 0;
        for (var i = 0; i < groups.Count; i++)
        {
            var shortName = Regex.Replace(names[i], @"\s+models?\z", "", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
            var scope = i == main ? null : shortName.Length == 0 ? "Other models" : shortName;
            if (UsageSnapshot.ObjectArray(Json.At(groups[i], "buckets")) is not { } buckets) continue;
            foreach (var bucket in buckets.Cast<JsonObject>())
            {
                if (Json.Bool(bucket, "disabled") == true || Kind(bucket) is not { } kind) continue;
                if (scope is not null) kind = Scoped(kind);

                if (Json.NumberOnly(Either(bucket, "remaining_fraction", "remainingFraction")) is >= 0 and <= 1 and { } left)
                {
                    // Only an empty bucket is used up.
                    var percent = left == 0 ? 100 : Math.Min(99, Json.Rounded((1 - left) * 100));
                    var reset = UsageSnapshot.ServiceDate(Either(bucket, "reset_time", "resetTime"));
                    numbers++;
                    limits.Add(new LimitInfo(kind, percent, UsageSnapshot.Graded(percent), UsageSnapshot.Future(reset, fetchedAt), scope));
                }
                else
                {
                    var label = new LimitInfo(kind, 0, model: scope).Label;
                    if (Amount(Either(bucket, "remaining_amount", "remainingAmount")) is { } amount)
                    {
                        numbers++;
                        notes.Add($"{label}: {amount} left. Google sends no percent for it.");
                    }
                    else
                    {
                        notes.Add($"{label}: Google sends no number for it now.");
                    }
                }
            }
        }
        if (numbers == 0) throw new UsageException(UsageFault.Decode);
        return new UsageSnapshot(UsageSnapshot.FullestById(limits), null, fetchedAt) { Notes = notes.ToSeq() };
    }

    private static JsonArray? Groups(JsonNode? value, int depth)
    {
        if (depth >= 6) return null;
        if (value is JsonObject obj)
        {
            if (UsageSnapshot.ObjectArray(Json.At(obj, "groups")) is { } groups
                && groups.Any(group => Json.Arr(group, "buckets") is not null)) return groups;
            foreach (var pair in obj.OrderBy(pair => pair.Key, StringComparer.Ordinal))
                if (Groups(pair.Value, depth + 1) is { } nested) return nested;
        }
        else if (value is JsonArray list)
        {
            foreach (var item in list)
                if (Groups(item, depth + 1) is { } nested) return nested;
        }
        else if (Json.Str(value) is { } text && text.Contains("\"groups\""))
        {
            return Groups(Json.Parse(text), depth + 1);
        }
        return null;
    }

    private static string? Kind(JsonObject bucket)
    {
        var name = Json.Str(bucket, "name");
        var texts = new[] { Json.Str(bucket, "window"), Json.Str(bucket, "id"), name };
        foreach (var text in texts)
        {
            if (string.IsNullOrEmpty(text)) continue;
            var lower = text.ToLowerInvariant();
            if (Regex.IsMatch(lower, @"^[0-9]{3,9}s\z"))
            {
                var seconds = int.Parse(lower.AsSpan(0, lower.Length - 1), CultureInfo.InvariantCulture);
                return seconds < 86400 ? "session" : seconds < 14 * 86400 ? "weekly_all" : "monthly";
            }
            if (Regex.IsMatch(lower, @"week|\b7[ _-]?d")) return "weekly_all";
            if (Regex.IsMatch(lower, @"\b5[ _-]?h|five[ _-]?h|session")) return "session";
            if (Regex.IsMatch(lower, @"month|\b30[ _-]?d")) return "monthly";
        }
        return (name ?? texts.FirstOrDefault(text => !string.IsNullOrEmpty(text)))?.ToLowerInvariant().Replace(' ', '_');
    }

    private static string Scoped(string kind) => kind switch
    {
        "weekly_all" => "weekly_scoped",
        "session" or "monthly" => kind + "_scoped",
        _ => kind,
    };

    // A present JSON null also takes precedence over the alternate spelling.
    private static JsonNode? Either(JsonObject obj, string first, string second) =>
        StoredJson.Contains(obj, first) ? Json.At(obj, first) : Json.At(obj, second);

    private static string? Amount(JsonNode? node)
    {
        if (Json.Str(node) is { } text) return Regex.IsMatch(text, @"^[0-9]{1,12}(\.[0-9]{1,4})?\z") ? text : null;
        return Json.NumberOnly(node) is >= 0 and < 1e12 and { } number
            ? number.ToString("G16", CultureInfo.InvariantCulture).ToLowerInvariant() : null;
    }
    public static GeminiResult Read(int exitCode, ReadOnlySpan<byte> output, ReadOnlySpan<byte> errors, DateTimeOffset now)
    {
        if (exitCode == 2) return GeminiFault.ApiKeyLogin;
        if (exitCode != 0)
        {
            var words = Encoding.UTF8.GetString(errors[..Math.Min(4000, errors.Length)]).ToLowerInvariant();
            return words.Contains("sign in") || words.Contains("authentication required") || words.Contains("not logged in")
                ? GeminiFault.SignedOut : GeminiFault.Failed;
        }
        try { return Decode(output, now); }
        catch (UsageException) { return GeminiFault.Unreadable; }
    }
    /// <summary>What to do about it, in Windows' words ("winget install Google.AntigravityCLI", "in a terminal").</summary>
    public static string Message(GeminiFault f) => f switch
    {
        GeminiFault.ToolMissing => "Not available: install Google's Antigravity tool (winget install Google.AntigravityCLI)",
        GeminiFault.SignedOut => "Not available: sign in with agy login in a terminal",
        GeminiFault.ApiKeyLogin => "Not available: the tool uses an API key, which has no plan limits. Run agy login in a terminal",
        GeminiFault.TimedOut => "Not available: Google's tool took too long. It is asked again at the next check",
        GeminiFault.Unreadable => "Not available: Google's tool sent an answer this version can't read. Check for an update",
        GeminiFault.Failed => "Not available: Google's tool reported an error. Run agy usage in a terminal to see it",
        _ => throw new ArgumentOutOfRangeException(nameof(f)),
    };
    public static readonly Seq<string> Notes = ["From Google's Antigravity tool, for work in Antigravity. Chats in the Gemini app have their own limit, shown only in that app: Settings › Usage limits."];
}
