using System.Globalization;
using System.Text.RegularExpressions;

namespace AgentsMonitor;

public sealed record ApiKeyRow(KeyRef Id, string Name, string Tail, Placement Placement, bool Counted);
public static class KeyWords
{
    public static string KeyCount(int n, string noun = "key") => n == 1 ? $"1 {noun}" : $"{n} {noun}s";
    public static string SpendAmounts(double? today, double? week, double? month) => $"Today {Compact(today)} · Week {Compact(week)} · Month {Compact(month)}";
    private static string Compact(double? n) => n is { } v ? OpenRouter.FormatUsdCompact(v) : "—";
    private static string Full(double? n) => n is { } v ? OpenRouter.FormatUsd(v) : "unknown";
    public static string SpendSpoken(double? today, double? week, double? month) => $"{Full(today)} today, {Full(week)} this week, {Full(month)} this month";
    public static string TotalLabel(int counted, int all) => counted == all ? "Total" : $"Total ({counted} of {KeyCount(all)})";
    public static string? PartialWords(SpendTotal total, DateTimeOffset? staleSince = null, CultureInfo? culture = null)
    {
        var parts = new List<string>();
        if (total.Unread > 0) parts.Add($"Without {KeyCount(total.Unread)} that couldn't be read.");
        if (total.Stale && staleSince is { } at) parts.Add($"Includes numbers from {at.ToLocalTime().ToString("t", culture)}.");
        return parts.Count == 0 ? null : string.Join(" ", parts);
    }
    public static string TotalSpoken(SpendTotal total, bool empty) => empty ? "No keys" : total.IsWaiting ? "checking" : SpendSpoken(total.Today, total.Week, total.Month) + (total.IsPartial ? ", partial" : "");
    public static IReadOnlyList<string> BreakdownNotes(SpendTotal total)
    {
        var notes = new List<string>();
        if (total.Missing > 0) notes.Add(total.Missing == 1 ? "1 key is no longer in its provider's list." : $"{total.Missing} keys are no longer in their provider's list.");
        if (total.Off > 0) notes.Add(total.Off == 1 ? "1 key belongs to a provider that is not connected." : $"{total.Off} keys belong to a provider that is not connected.");
        return notes;
    }
    public static string AsOf(AnthropicSpendSnapshot snapshot, DateTimeOffset now, CultureInfo? culture = null) => "cost to " + Words.ClockTime(snapshot.CostThrough, now, culture) + (snapshot.UsageThrough is { } est && est > snapshot.CostThrough ? " · est. to " + Words.ClockTime(est, now, culture) : "");
    public static string CompactCount(double n) { var abs = Math.Abs(n); var (div, suffix, format) = abs >= 1e9 ? (1e9, "B", "F1") : abs >= 1e6 ? (1e6, "M", "F1") : abs >= 1e3 ? (1e3, "K", "F0") : (1d, "", "F0"); return (n / div).ToString(format, CultureInfo.InvariantCulture) + suffix; }
    public static string ShortModelName(string model) { var name = model.StartsWith("claude-", StringComparison.Ordinal) ? model[7..] : model; name = Regex.Replace(name, "-[0-9]{8}\\z", ""); return name.Length == 0 ? "unknown" : name; }
    public static string? MaskedLabel(string? label, string displayName) { if (string.IsNullOrEmpty(label) || label == displayName) return null; var i = label.LastIndexOf("...", StringComparison.Ordinal); return i < 0 ? label : (label.StartsWith("sk-or-", StringComparison.Ordinal) ? "sk-or-…" : "…") + label[(i + 3)..]; }
    public static string Money(OpenRouterKeyUsage usage) => SpendAmounts(usage.UsageDaily, usage.UsageWeekly, usage.UsageMonthly);
    public static string? CapText(OpenRouterKeyUsage usage, DateTimeOffset now) { if (usage.CapTotal is not { } total || usage.CapRemaining is not { } remaining) return null; var text = $"{OpenRouter.FormatUsd(Math.Max(total - remaining, 0))} of {OpenRouter.FormatUsd(total)}"; if (usage.CapResetsAt(now) is { } at) text += " · resets " + ((usage.LimitReset ?? usage.Budget?.ResetInterval) is { } interval ? interval + " " : "") + "in " + Words.DayCountdown(at, now); return text; }
    public static string AccessibilityValue(OpenRouterKeyUsage? usage, DateTimeOffset now) { if (usage is null) return "checking"; if (usage.Error is { } error) return error; var text = SpendSpoken(usage.UsageDaily, usage.UsageWeekly, usage.UsageMonthly); var cap = usage.CapPercent is null ? null : CapText(usage, now); return text + (cap is null ? "" : ", cap " + cap); }
    public static string ChartCaption(IReadOnlyList<double> days) { var total = days.Sum(); return $"{days.Count} days {OpenRouter.FormatUsd(total)} · avg {OpenRouter.FormatUsd(total / Math.Max(days.Count, 1))}/day"; }
    public static string AnthropicChartCaption(IReadOnlyList<AnthropicDaySpend> days) { var total = days.Sum(d => d.TotalUsd); return $"today {OpenRouter.FormatUsd(days.Count == 0 ? 0 : days[^1].TotalUsd)} · avg {OpenRouter.FormatUsd(total / Math.Max(days.Count, 1))}/day"; }
    public static string ChartValue(double usd, bool partial) => OpenRouter.FormatUsd(usd) + (partial ? ", partly estimated" : "");
    public static string KeyTail(string? label) { if (string.IsNullOrEmpty(label)) return ""; var i = label.LastIndexOf("...", StringComparison.Ordinal); return i < 0 ? label : "…" + label[(i + 3)..]; }
    public static IReadOnlyList<ApiKeyRow> Listed(IEnumerable<ApiKeyRow> all, KeyProvider? scope, string filter) { var query = filter.Trim(' '); return all.Where(r => (scope is null || r.Id.Provider == scope) && (query.Length == 0 || r.Name.Contains(query, StringComparison.CurrentCultureIgnoreCase) || r.Tail.Contains(query, StringComparison.CurrentCultureIgnoreCase))).ToArray(); }
    public static string CountLine(IEnumerable<ApiKeyRow> rows) { var all = rows.ToArray(); return $"{KeyCount(all.Length)} · {all.Count(r => r.Placement == Placement.Hidden)} hidden · {all.Count(r => !r.Counted)} not in the Total"; }
}
