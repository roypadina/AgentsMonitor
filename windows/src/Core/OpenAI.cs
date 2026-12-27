using System.Globalization;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace AgentsMonitor;

/// <summary>What the Codex usage endpoint's answer means (the decoding half of `Codex.swift`).</summary>
public static class OpenAI
{
    public static UsageSnapshot Decode(ReadOnlySpan<byte> json, DateTimeOffset fetchedAt)
    {
        if (Json.Parse(json) is not JsonObject root) throw new UsageException(UsageFault.Decode);

        var windows = Windows(Json.Obj(root, "rate_limit"), null, fetchedAt).ToArray();
        var limits = new List<LimitInfo>();
        foreach (var kind in new[] { "session", "weekly_all", "monthly" })
        {
            if (windows.Where(l => l.Kind == kind).MaxBy(l => l.Percent) is { } window) limits.Add(window);
        }
        if (ReadWindow(Json.Obj(root, "code_review_rate_limit"), "code_review", null, fetchedAt) is { } review)
            limits.Add(review);
        limits.AddRange(AdditionalLimits(Json.Arr(root, "additional_rate_limits"), fetchedAt));

        var notes = new List<string>();
        var control = Json.Obj(root, "spend_control");
        var reached = Json.Bool(control, "reached") == true;
        if (WorkspaceLimit(Json.Obj(control, "individual_limit"), fetchedAt) is { } cap)
        {
            limits.Add(cap.Limit);
            if (cap.Note is not null) notes.Add(cap.Note);
        }
        else if (reached)
        {
            notes.Add("Your workspace's spending limit is reached.");
        }

        var credits = Json.Obj(root, "credits");
        return new UsageSnapshot(limits, null, fetchedAt)
        {
            Plan = Json.Str(root, "plan_type"),
            CreditsLeft = CreditsLeft(credits),
            RoomOutsideLimits = reached ? false : CreditsRemain(credits),
            Notes = notes.ToSeq(),
            Resets = SavedResets(Json.Obj(root, "rate_limit_reset_credits")),
        };
    }

    private static IEnumerable<LimitInfo> Windows(JsonObject? rate, string? name, DateTimeOffset now)
    {
        foreach (var (key, place) in new[] { ("primary_window", "session"), ("secondary_window", "weekly_all") })
        {
            var obj = Json.Obj(rate, key);
            var kind = WindowKind(Json.Num(obj, "limit_window_seconds"), place);
            if (name is not null) kind = kind == "weekly_all" ? "weekly_scoped" : kind + "_scoped";
            if (ReadWindow(obj, kind, name, now) is { } window) yield return window;
        }
    }

    private static IEnumerable<LimitInfo> AdditionalLimits(JsonArray? raw, DateTimeOffset now)
    {
        if (raw is null) return [];
        var all = new List<LimitInfo>();
        foreach (var entry in raw)
        {
            var sent = new[] { Json.Str(entry, "limit_name"), Json.Str(entry, "metered_feature") }
                .FirstOrDefault(name => !string.IsNullOrEmpty(name));
            if (sent is null) continue;
            var name = sent.Contains('_') ? LimitInfo.Capitalized(sent.Replace('_', ' ')) : sent;
            all.AddRange(Windows(Json.Obj(entry, "rate_limit"), name, now));
        }
        // A window's row, history line and alert share an ID.
        return UsageSnapshot.FullestById(all);
    }

    private static (LimitInfo Limit, string? Note)? WorkspaceLimit(JsonObject? cap, DateTimeOffset now)
    {
        var limit = Amount(Json.At(cap, "limit"));
        var used = Amount(Json.At(cap, "used"));
        var percent = Amount(Json.At(cap, "used_percent"));
        if (percent is null && Amount(Json.At(cap, "remaining_percent")) is { } remaining) percent = 100 - remaining;
        if (percent is null && limit is > 0 && used is { } amount)
            percent = amount <= 0 ? 0 : amount >= limit.Value ? 100 : amount / limit.Value * 100;
        if (percent is null) return null;

        var resetsAt = Json.Num(cap, "reset_at") is { } epoch ? Json.FromEpoch(epoch) : (DateTimeOffset?)null;
        var row = Window((double)percent.Value, "workspace_limit", null, now, resetsAt, null);
        var unit = Json.Str(cap, "unit") ?? "credit";
        if (limit is null || used is null) return (row, null);
        var note = unit switch
        {
            "usd" => $"Workspace limit: ${Plain(used.Value)} of ${Plain(limit.Value)} used.",
            "credit" => $"Workspace limit: {Plain(used.Value)} of {Plain(limit.Value)} credits used.",
            _ => null,
        };
        return (row, note);
    }

    private static string? CreditsLeft(JsonObject? credits)
    {
        if (Json.Bool(credits, "unlimited") == true) return "Unlimited";
        if (Json.Bool(credits, "has_credits") != true) return null;
        var left = Amount(Json.At(credits, "balance")) is { } amount ? Plain(amount) : "Available, amount not given";
        return Json.Bool(credits, "overage_limit_reached") == true ? left + " · limit reached" : left;
    }

    private static bool? CreditsRemain(JsonObject? credits)
    {
        if (Json.Bool(credits, "unlimited") == true) return true;
        if (Json.Bool(credits, "has_credits") is not { } has) return null;
        return has && Json.Bool(credits, "overage_limit_reached") != true && Amount(Json.At(credits, "balance")) is not <= 0;
    }

    private static Seq<LimitReset> SavedResets(JsonObject? obj)
    {
        var left = int.CreateSaturating(Json.Num(obj, "available_count") ?? 0);
        if (left <= 0) return [];
        var applicable = int.CreateSaturating(Json.Num(obj, "applicable_available_count") ?? 1);
        return [new LimitReset("openai", "Each one refills the plan's limits once", left, null, applicable > 0)];
    }

    private static decimal? Amount(JsonNode? node)
    {
        var text = Json.Str(node) ?? NumericAmountText(node);
        return text is not null && Regex.IsMatch(text, @"^-?[0-9]{1,15}(\.[0-9]+)?\z")
            && decimal.TryParse(text, NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var value)
            ? value : null;
    }

    private static string? NumericAmountText(JsonNode? node)
    {
        if (Json.Num(node) is not { } number) return null;
        // Foundation keeps long fractional literals as decimal numbers.
        var literal = Json.NumberText(node);
        if (literal is not null && literal.Contains('.') && literal.TrimStart('-', '0').Replace(".", "").Length > 17
            && !literal.Contains('e', StringComparison.OrdinalIgnoreCase))
            return literal;
        return number.ToString("G16", CultureInfo.InvariantCulture);
    }

    private static string Plain(decimal value) =>
        decimal.Round(value, 2, MidpointRounding.AwayFromZero).ToString("0.##", CultureInfo.InvariantCulture);

    private static string WindowKind(double? seconds, string place) =>
        seconds is not > 0 ? place : seconds < 86400 ? "session" : seconds < 14 * 86400 ? "weekly_all" : "monthly";

    private static LimitInfo? ReadWindow(JsonObject? obj, string kind, string? name, DateTimeOffset now)
    {
        if (Json.Num(obj, "used_percent") is not { } used) return null;
        var length = Json.Num(obj, "limit_window_seconds");
        var window = length > TimeSpan.MinValue.TotalSeconds && length < TimeSpan.MaxValue.TotalSeconds
            ? TimeSpan.FromSeconds(length.Value) : (TimeSpan?)null;
        // Prefer the absolute time: the countdown drifts with response latency.
        DateTimeOffset? resetsAt = null;
        if (Json.Num(obj, "reset_at") is { } epoch)
            resetsAt = Json.FromEpoch(epoch);
        else if (Json.Num(obj, "reset_after_seconds") is { } after)
            resetsAt = Json.FromEpoch(Json.Epoch(now) + after);
        return Window(used, kind, name, now, resetsAt, window);
    }

    private static LimitInfo Window(double used, string kind, string? name, DateTimeOffset now, DateTimeOffset? resetsAt, TimeSpan? window)
    {
        var percent = Json.Rounded(Math.Clamp(used, 0, 100));
        return new LimitInfo(kind, percent, UsageSnapshot.Graded(percent), UsageSnapshot.Future(resetsAt, now), name, window: window);
    }

    /// <summary>"Chat, Codex, Skydive", "Chat, Codex" or "Codex".</summary>
    public static string Coverage(UsageSnapshot s) => s.Plan switch
    {
        "pro" or "prolite" or "promax" or "self_serve_business_prolite" when !s.Limits.Any(l => l.Kind == "session") => "Chat, Codex, Skydive",
        "team" => "Chat, Codex",
        _ => "Codex",
    };

    public static Seq<string> Notes(UsageSnapshot s, DateTimeOffset now) => Coverage(s) switch
    {
        "Chat, Codex, Skydive" => ["ChatGPT chat, Codex and Skydive share this one allowance. OpenAI sends no split between them."],
        "Chat, Codex" => ["ChatGPT chat and Codex share this one allowance. OpenAI sends no split between them.", SkydiveNote(now)],
        _ when s.Plan == "plus" => ["ChatGPT chat counts here too once OpenAI has turned on shared usage for the account.", SkydiveNote(now)],
        _ => [],
    };

    private static string SkydiveNote(DateTimeOffset now) => now < Json.FromEpoch(1_798_912_800)
        ? "Skydive has its own free 60 minutes a week until Jan 2, 2027, where offered. OpenAI sends no number for it."
        : "OpenAI sends no separate Skydive number for this plan.";
}
