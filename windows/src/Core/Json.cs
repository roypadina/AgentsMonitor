using System.Globalization;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>
/// Loose JSON, as the Swift code reads it (`as? String`, `as? NSNumber`): what is missing, null or of another type is null here, never an error.
/// Swift's JSON numbers and booleans are one kind of object, so `true` reads as the number 1 and 0/1 as a boolean.
/// </summary>
public static class Json
{
    public static readonly JsonSerializerOptions Lines = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    /// <summary>null when the text is not JSON.</summary>
    public static JsonNode? Parse(ReadOnlySpan<byte> utf8)
    {
        try
        {
            if (utf8.StartsWith("\uFEFF"u8)) utf8 = utf8[3..];
            var root = JsonNode.Parse(utf8, documentOptions: new() { MaxDepth = 512 });
            Touch(root);
            return root;
        }
        catch (JsonException) { return null; }
        catch (ArgumentException) { return null; }  // the same key twice
        catch (InvalidOperationException) { return null; }  // a key that is not UTF-8
    }

    /// <summary>.NET looks at an object's keys only when it is first read. Here, so that damaged text is null at once and never an error later.</summary>
    private static void Touch(JsonNode? n)
    {
        if (n is JsonObject o)
            foreach (var (_, value) in o) Touch(value);
        else if (n is JsonArray a)
            foreach (var value in a) Touch(value);
    }

    public static JsonNode? Parse(string text) => Parse(System.Text.Encoding.UTF8.GetBytes(text));
    public static string Text(JsonNode node) => node.ToJsonString(Lines);
    public static byte[] Bytes(JsonNode node) => System.Text.Encoding.UTF8.GetBytes(Text(node));

    public static JsonObject? Obj(JsonNode? n) => n as JsonObject;
    public static JsonArray? Arr(JsonNode? n) => n as JsonArray;

    /// <summary>A field of an object; null when `n` is no object or has no such field.</summary>
    public static JsonNode? At(JsonNode? n, string key)
    {
        try { return n is JsonObject o && o.TryGetPropertyValue(key, out var v) ? v : null; }
        catch (ArgumentException) { return null; }
    }

    public static JsonObject? Obj(JsonNode? n, string key) => At(n, key) as JsonObject;
    public static JsonArray? Arr(JsonNode? n, string key) => At(n, key) as JsonArray;

    public static string? Str(JsonNode? n)
    {
        if (n is not JsonValue v || v.GetValueKind() != JsonValueKind.String) return null;
        try { return v.GetValue<string>(); }
        catch (InvalidOperationException) { return null; }  // half a surrogate pair
    }

    public static string? Str(JsonNode? n, string key) => Str(At(n, key));

    /// <summary>A JSON number, or a boolean as 1 and 0.</summary>
    public static double? Num(JsonNode? n) => n is not JsonValue v ? null : v.GetValueKind() switch
    {
        JsonValueKind.True => 1,
        JsonValueKind.False => 0,
        JsonValueKind.Number => double.TryParse(v.ToJsonString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) && double.IsFinite(d) ? d : null,
        _ => null,
    };

    public static double? Num(JsonNode? n, string key) => Num(At(n, key));

    /// <summary>A JSON number only: `true` is not one.</summary>
    public static double? NumberOnly(JsonNode? n) => n is JsonValue v && v.GetValueKind() == JsonValueKind.Number ? Num(n) : null;

    /// <summary>A number's own text ("9.99"), for amounts that must not pass through a double.</summary>
    public static string? NumberText(JsonNode? n) => n is JsonValue v && v.GetValueKind() == JsonValueKind.Number ? v.ToJsonString() : null;

    public static bool? Bool(JsonNode? n) => n is not JsonValue v ? null : v.GetValueKind() switch
    {
        JsonValueKind.True => true,
        JsonValueKind.False => false,
        JsonValueKind.Number => Num(n) switch { 0 => false, 1 => true, _ => null },
        _ => null,
    };

    public static bool? Bool(JsonNode? n, string key) => Bool(At(n, key));

    /// <summary>A whole number a strict Swift `Int` accepts.</summary>
    public static int? Int(JsonNode? n) => NumberOnly(n) is { } d && d == Math.Truncate(d) && Math.Abs(d) <= int.MaxValue ? (int)d : null;
    public static int? Int(JsonNode? n, string key) => Int(At(n, key));

    /// <summary>Swift's `Int(x.rounded())` for the numbers of this app: to the nearest, halves away from zero, never out of range.</summary>
    public static int Rounded(double d) => (int)Math.Clamp(Math.Round(d, MidpointRounding.AwayFromZero), int.MinValue, int.MaxValue);

    private static readonly DateTimeOffset Reference = new(2001, 1, 1, 0, 0, 0, TimeSpan.Zero);

    /// <summary>A date as Swift's JSON encoder writes it: seconds since 2001. Used in everything stored but the history files.</summary>
    public static double SwiftDate(DateTimeOffset d) => (d - Reference).TotalSeconds;
    public static DateTimeOffset? SwiftDate(JsonNode? n) => NumberOnly(n) is { } s && Math.Abs(s) < 1e11 ? Reference.AddSeconds(s) : null;

    public static double Epoch(DateTimeOffset d) => (d - DateTimeOffset.UnixEpoch).TotalSeconds;
    public static DateTimeOffset FromEpoch(double s) => DateTimeOffset.UnixEpoch.AddSeconds(Math.Clamp(s, -6e10, 2.5e11));

    /// <summary>ISO 8601 with or without fraction and with a zone, as the services send it.</summary>
    public static DateTimeOffset? IsoDate(JsonNode? n) => Str(n) is { Length: >= 20 } s && s[10] == 'T' && (s[^1] == 'Z' || s[^6] is '+' or '-')
        && DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var d) ? d : null;

    /// <summary>Ids are upper-case, as Swift writes them.</summary>
    public static string Id(Guid id) => id.ToString("D").ToUpperInvariant();
    public static Guid? Id(JsonNode? n) => Str(n) is { Length: 36 } s && Guid.TryParseExact(s, "D", out var g) ? g : null;
}
