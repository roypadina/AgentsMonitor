using System.Globalization;
using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>Stored as 0, 1, 2.</summary>
public enum AlertLevel { None, Warning, Critical }

/// <summary>What a pop-up style is chosen for: one per level. Stored as "warning", "critical".</summary>
public enum AlertCase { Warning, Critical }

/// <summary>An alert's numbers, for the Meter pop-up. `Threshold` null = no tick; `Value` null = the percent.</summary>
public sealed record AlertGauge(int Percent, int? Threshold, DateTimeOffset? ResetsAt, string? Value = null, string? Limit = null, string? Note = null);

public sealed record Alert(Guid AccountId, string AccountName, string Key, string Title, string Body, AlertLevel Level, AlertGauge? Gauge = null)
{
    public AlertCase Case => Level == AlertLevel.Critical ? AlertCase.Critical : AlertCase.Warning;
}

/// <summary>De-dupe memory of one limit, spend watch or spend rule. Dates are stored as Swift writes them (since 2001).</summary>
public sealed record MemoryEntry(AlertLevel Level, DateTimeOffset? Window, long? UsedMinor = null, DateTimeOffset? LastIncreaseAt = null);

/// <summary>`AlertEngine.swift` and the evaluation half of `SpendRules.swift`. Used on the window's thread only.</summary>
public sealed partial class AlertEngine
{
    public AlertThresholds Thresholds { get; set; } = new();
    public bool ExtraUsageAlerts { get; set; } = true;
    public static readonly TimeSpan WindowTolerance = TimeSpan.FromSeconds(120);
    /// <summary>An announced level counts as left only this many points below its line: a limit that moves between 79% and 80% is one alert, not one per rise.</summary>
    internal const int RearmMargin = 5;
    public static readonly TimeSpan SpendBurstIdle = TimeSpan.FromMinutes(30);
    internal Dictionary<string, MemoryEntry> Memory { get; private set; } = [];
    /// <summary>The lines each limit was judged with last, in this run.</summary>
    private readonly Dictionary<string, AlertThresholds> judgedWith = [];

    public Seq<Alert> Evaluate(Account account, AccountState state, DateTimeOffset now)
    {
        // Auth failures and old snapshots can report numbers or states that no longer hold.
        if (state is not AccountState.Ok { Snapshot: var snapshot }) return [];

        var alerts = new List<Alert>();
        foreach (var limit in snapshot.Limits)
            if (EvaluateLimit(account, limit) is { } alert) alerts.Add(alert);
        if (snapshot.Spend?.AsLimit is { } spendLimit && EvaluateLimit(account, spendLimit) is { } spendAlert)
            alerts.Add(spendAlert);
        if (EvaluateSpendBurst(account, snapshot.Spend, now) is { } burst) alerts.Add(burst);
        return alerts.ToSeq();
    }

    public JsonObject WriteMemory()
    {
        var result = new JsonObject();
        foreach (var (key, entry) in Memory)
        {
            var value = new JsonObject { ["level"] = (int)entry.Level };
            if (entry.Window is { } window) value["window"] = Json.SwiftDate(window);
            if (entry.UsedMinor is { } usedMinor) value["usedMinor"] = usedMinor;
            if (entry.LastIncreaseAt is { } lastIncrease) value["lastIncreaseAt"] = Json.SwiftDate(lastIncrease);
            result[key] = value;
        }
        return result;
    }

    /// <summary>An unreadable memory changes nothing.</summary>
    public void RestoreMemory(JsonNode? n)
    {
        if (n is not JsonObject obj) return;
        var restored = new Dictionary<string, MemoryEntry>(StringComparer.Ordinal);
        foreach (var (key, value) in obj)
        {
            var level = Json.Int(value, "level");
            if (value is not JsonObject || level is not (>= 0 and <= 2) ||
                ReadEntry(value, (AlertLevel)level.Value) is not { } entry) return;
            restored[key] = entry;
        }
        Memory = restored;
    }

    private static MemoryEntry? ReadEntry(JsonNode value, AlertLevel level)
    {
        var windowNode = Json.At(value, "window");
        var increaseNode = Json.At(value, "lastIncreaseAt");
        var usedNode = Json.At(value, "usedMinor");
        var window = Json.SwiftDate(windowNode);
        var increase = Json.SwiftDate(increaseNode);
        long? used = null;
        if (decimal.TryParse(Json.NumberText(usedNode), NumberStyles.Float, CultureInfo.InvariantCulture, out var number) &&
            number == decimal.Truncate(number) && number is >= long.MinValue and <= long.MaxValue)
            used = (long)number;

        return (windowNode is null || window is not null) &&
            (increaseNode is null || increase is not null) &&
            (usedNode is null || used is not null) ? new MemoryEntry(level, window, used, increase) : null;
    }

    private Alert? EvaluateLimit(Account account, LimitInfo limit)
    {
        var accountId = Json.Id(account.Id);
        var key = $"{accountId}|{limit.Id}";
        var reached = ThresholdLevel(limit.Percent);
        if (account.Provider == Provider.Claude)
        {
            var graded = limit.Severity switch
            {
                Severity.Warning => AlertLevel.Warning,
                Severity.Critical => AlertLevel.Critical,
                _ => AlertLevel.None
            };
            if (graded > reached) reached = graded;
        }

        var stored = Memory.GetValueOrDefault(key);
        // Older versions called the Codex week or month "session".
        if (stored is null && account.Provider == Provider.Codex && limit.Kind is "weekly_all" or "monthly" &&
            Memory.GetValueOrDefault($"{accountId}|session|") is { Window: not null } old &&
            IsSameWindow(old.Window, limit.ResetsAt))
            stored = old;

        // A reset time that is gone is no new window: the server still shows the ended one (decoding drops a time that has passed).
        var sameWindow = IsSameWindow(stored?.Window, limit.ResetsAt) || stored is not null && limit.ResetsAt is null;
        // A line the user has moved since is armed again.
        var sameLines = judgedWith.GetValueOrDefault(key, Thresholds) == Thresholds;
        judgedWith[key] = Thresholds;
        var held = sameWindow && sameLines && stored is not null ? HeldLevel(stored.Level, limit.Percent) : AlertLevel.None;
        var level = held > reached ? held : reached;
        var shouldFire = level > (stored?.Level ?? AlertLevel.None) ||
            (!sameWindow && stored is not null && level > AlertLevel.None);
        // Keep the first reset time so polling jitter cannot move the window a little at a time.
        Memory[key] = new MemoryEntry(level, sameWindow && stored is not null ? stored.Window : limit.ResetsAt);
        if (!shouldFire) return null;

        return new Alert(account.Id, account.Name, limit.Id, $"{account.Name} — {limit.Label}",
            FormattableString.Invariant($"{limit.Percent}% used"), level,
            new AlertGauge(limit.Percent, level == AlertLevel.Critical ? Thresholds.Critical : Thresholds.Warning, limit.ResetsAt));
    }

    private Alert? EvaluateSpendBurst(Account account, SpendInfo? spend, DateTimeOffset now)
    {
        if (spend is not { Enabled: true }) return null;
        var key = $"{Json.Id(account.Id)}|spendWatch";
        var stored = Memory.GetValueOrDefault(key);
        if (stored?.UsedMinor is not { } lastUsed || spend.UsedMinor < lastUsed)
        {
            Memory[key] = new MemoryEntry(AlertLevel.None, null, spend.UsedMinor);
            return null;
        }
        if (spend.UsedMinor == lastUsed) return null;
        // Switched off: the amount is still noted, so switching on later never reports what was spent meanwhile.
        if (!ExtraUsageAlerts)
        {
            Memory[key] = stored with { UsedMinor = spend.UsedMinor };
            return null;
        }

        var isNewBurst = stored.LastIncreaseAt is not { } lastIncrease || now - lastIncrease >= SpendBurstIdle || now < lastIncrease;
        Memory[key] = new MemoryEntry(AlertLevel.None, null, spend.UsedMinor, now);
        if (!isNewBurst) return null;

        var note = $"{spend.Format(spend.UsedMinor - lastUsed)} just used";
        var used = spend.UsedFormatted;
        var limit = spend.LimitFormatted;
        var monthly = limit is null ? $"{used} this month" : $"{used} of {limit} this month";
        var gauge = limit is null ? null : new AlertGauge(spend.Percent, null, null, used, limit, note);
        return new Alert(account.Id, account.Name, "spendBurst", $"{account.Name} — extra usage started",
            $"{note} · {monthly}", AlertLevel.Warning, gauge);
    }

    internal static bool IsSameWindow(DateTimeOffset? a, DateTimeOffset? b) =>
        a is { } first && b is { } second ? (first - second).Duration() < WindowTolerance : a == b;

    /// <summary>The highest level up to `level` whose line, less the margin, the limit is still above.</summary>
    private AlertLevel HeldLevel(AlertLevel level, int percent) =>
        level >= AlertLevel.Critical && percent > Thresholds.Critical - RearmMargin ? AlertLevel.Critical :
        level >= AlertLevel.Warning && percent > Thresholds.Warning - RearmMargin ? AlertLevel.Warning : AlertLevel.None;

    private AlertLevel ThresholdLevel(int percent) => percent >= Thresholds.Critical ? AlertLevel.Critical :
        percent >= Thresholds.Warning ? AlertLevel.Warning : AlertLevel.None;
}
