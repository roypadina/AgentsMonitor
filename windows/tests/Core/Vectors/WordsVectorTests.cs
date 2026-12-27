using System.Globalization;
using System.Text.Json.Nodes;
using static AgentsMonitor.Tests.Vectors.Dumps;

namespace AgentsMonitor.Tests.Vectors;

/// <summary>`words.json`, the words and view helpers (`Core/Words.cs`, `KeyWords.cs`, `Standing.cs`). The account sheets' decisions are in SheetVectorTests.</summary>
public class WordsVectorTests
{
    internal static readonly string[] SheetOperations =
        ["rowActions", "isAdded", "addPlanAndApply", "convertPlan", "converted", "signInPlanResolveApply", "expectedEmail",
         "unclaimedOwnLogins", "signInMessage"];

    private static string Marker(DateTimeOffset date) => $"<clock:{(long)Json.Epoch(date)}>";

    private static CultureInfo Culture => CultureInfo.InvariantCulture;

    private static Look ReadLook(VectorCase c) => Look.Read(Json.At(c.In, "look"))!;

    private static LimitInfo Limit(string kind, int percent, Severity severity = Severity.Normal, DateTimeOffset? reset = null) =>
        new(kind, percent, severity, reset);

    /// <summary>The words generator's short form of a state.</summary>
    internal static AccountState State(JsonNode n, DateTimeOffset now)
    {
        UsageSnapshot Numbers() => new(Json.Arr(n, "limits")!.Select(l => Limit(Json.Str(l, "kind")!, Json.Int(l, "percent")!.Value)), null, now)
        { RoomOutsideLimits = Json.Bool(n, "roomOutsideLimits") };
        return Json.Str(n, "kind") switch
        {
            "ok" => new AccountState.Ok(Numbers()),
            "stale" => new AccountState.Stale(Numbers(), Json.Str(n, "error")!),
            _ => ReadState(n, now),
        };
    }

    private static string? Skip(VectorCase c) => c.Operation switch
    {
        // PORTING.md, "Better than the Mac"
        _ when c.Name == "offers sign in again: claude Work notLoggedIn" => "here an own login that is gone offers the button too",
        "spoken" => "no C# function for `UsageMarks.spoken` (the tray icon's screen-reader text)",
        _ => null,
    };

    [Fact]
    public void EveryCase() => VectorFile.Run("words", Run, Skip, c => !SheetOperations.Contains(c.Operation));

    private static JsonNode? Run(VectorCase c)
    {
        WindowsWords.MapSentences(c.Out);
        if (Json.Str(c.Out) is { } sentence) c = c with { Out = V(WindowsWords.Map(sentence))! };
        switch (c.Operation)
        {
            case "countdowns":
                return O(("short", Words.ShortCountdown(c.Date("date"), c.Now)), ("day", Words.DayCountdown(c.Date("date"), c.Now)));
            case "resetCaption":
            {
                var reset = c.NOrNull("resetsAt") is { } r ? Json.FromEpoch(r) : (DateTimeOffset?)null;
                var look = new Look { ResetFormat = Names.Parse<ResetFormat>(c.S("format"))!.Value, ResetPrefix = Names.Parse<ResetPrefix>(c.S("prefix"))!.Value };
                var text = Words.ResetCaption(Limit("session", 0, reset: reset), (int)c.N("slot"), look, c.Now, Culture);
                if (reset is { } at) text = text.Replace(Words.ClockTime(at, c.Now, Culture), Marker(at), StringComparison.Ordinal);
                return V(text);
            }
            case "clockTime":
            {
                var at = c.Date("date");
                return V(Words.ClockTime(at, at, Culture) == at.ToLocalTime().ToString("t", Culture) ? Marker(at) : "no clock time");
            }
            case "heat":
            {
                var look = ReadLook(c);
                var heat = Words.HeatFor((int)c.N("percent"), look, SeverityOf(c.S("severity")));
                // The glyph beside a hot percent is the panel's (package 3b), not a word.
                c.Out.AsObject().Remove("symbol");
                return O(("level", (int)heat), ("spoken", heat.Spoken()));
            }
            case "compactNote":
            {
                var account = Account.Read(Json.At(c.In, "account"))!;
                var state = State(Json.At(c.In, "state")!, DateTimeOffset.UnixEpoch);
                var note = Words.CompactNote(account, state, Culture);
                var text = note?.Text;
                if (state is AccountState.RateLimited limited)
                    text = text?.Replace(limited.Until.ToLocalTime().ToString("t", Culture), Marker(limited.Until), StringComparison.Ordinal);
                return O(("symbol", note?.Symbol), ("text", text), ("tooltip", note?.Tooltip));
            }
            case "standing":
            {
                var standing = new Standing(Json.Arr(c.In, "states")!.Select(s => State(s!, DateTimeOffset.UnixEpoch)), ReadLook(c));
                JsonArray Counts(bool narrow) => A(standing.Counts(narrow), x => O(("role", x.Role), ("count", x.Count), ("words", x.Words)));
                return O(("sentence", standing.Sentence), ("counts", Counts(false)), ("narrow", Counts(true)), ("tip", standing.Tip), ("total", standing.Total));
            }
            case "keyCount": return V(KeyWords.KeyCount((int)c.N("count"), c.S("noun")));
            case "totalLabel": return V(KeyWords.TotalLabel((int)c.N("counted"), (int)c.N("all")));
            case "spendAmounts":
                return O(("text", KeyWords.SpendAmounts(c.NOrNull("today"), c.NOrNull("week"), c.NOrNull("month"))),
                    ("spoken", KeyWords.SpendSpoken(c.NOrNull("today"), c.NOrNull("week"), c.NOrNull("month"))));
            case "partialWords":
            {
                var since = c.NOrNull("staleSince") is { } s ? Json.FromEpoch(s) : (DateTimeOffset?)null;
                var text = KeyWords.PartialWords(new SpendTotal { Unread = (int)c.N("unread"), Stale = c.B("stale") }, since, Culture);
                if (since is { } at) text = text?.Replace(at.ToLocalTime().ToString("t", Culture), Marker(at), StringComparison.Ordinal);
                return O(("text", text));
            }
            case "asOf":
            {
                var cost = c.Date("costThrough");
                var usage = c.NOrNull("usageThrough") is { } u ? Json.FromEpoch(u) : (DateTimeOffset?)null;
                var text = KeyWords.AsOf(new AnthropicSpendSnapshot([], cost, usage, cost, []), cost, Culture);
                text = text.Replace(Words.ClockTime(cost, cost, Culture), Marker(cost), StringComparison.Ordinal);
                if (usage is { } est) text = text.Replace(Words.ClockTime(est, cost, Culture), Marker(est), StringComparison.Ordinal);
                return O(("text", text));
            }
            case "compactCount": return V(KeyWords.CompactCount(c.N("count")));
            case "shortModelName": return V(KeyWords.ShortModelName(c.S("model")));
            case "maskedLabelAndTail":
                return O(("masked", KeyWords.MaskedLabel(Json.Str(c.In, "label"), c.S("displayName"))), ("tail", KeyWords.KeyTail(Json.Str(c.In, "label"))));
            case "listed":
            {
                var rows = Json.Arr(c.In, "rows")!.Select(r => new ApiKeyRow(KeyRef.Parse(Json.Str(r, "id"))!.Value, Json.Str(r, "name")!,
                    Json.Str(r, "tail")!, Placements.Parse(Json.Str(r, "placement"))!.Value, Json.Bool(r, "counted")!.Value));
                KeyProvider? scope = Json.Str(c.In, "scope") switch { "or" => KeyProvider.OpenRouter, "an" => KeyProvider.Anthropic, _ => null };
                return A(KeyWords.Listed(rows, scope, c.S("filter")), r => r.Id.ToString());
            }
            case "offersSignInAgain":
                return V(Words.OffersSignInAgain(Account.Read(Json.At(c.In, "account"))!, State(Json.At(c.In, "state")!, DateTimeOffset.UnixEpoch)));
            default: throw new ArgumentException(c.Operation);
        }
    }
}
