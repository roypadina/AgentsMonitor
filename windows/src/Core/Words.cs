using System.Globalization;

namespace AgentsMonitor;

public enum Heat { Calm, Hot, Blocked }
public enum NoteRole { Quiet, Warning, Error }
public sealed record CompactNote(string? Symbol, NoteRole Role, string Text, string? Tooltip = null);
public enum GraphSpan { Day, Week, Month }

public static class Words
{
    public static string? Spoken(this Heat heat) => heat switch { Heat.Hot => "warning", Heat.Blocked => "limit reached", _ => null };
    public static Heat HeatFor(int percent, Look look, Severity severity = Severity.Normal) => (Heat)look.Level(percent, severity);
    public static string ShortCountdown(DateTimeOffset date, DateTimeOffset now)
    {
        var seconds = Math.Max(0, (long)(date - now).TotalSeconds);
        var h = seconds / 3600; var m = seconds % 3600 / 60;
        return h > 0 ? $"{h}h {m}m" : $"{m}m";
    }
    public static string DayCountdown(DateTimeOffset date, DateTimeOffset now)
    {
        var hours = Math.Max(0, (long)(date - now).TotalSeconds) / 3600;
        return hours >= 24 ? $"{hours / 24}d {hours % 24}h" : ShortCountdown(date, now);
    }
    public static string ClockTime(DateTimeOffset date, DateTimeOffset now, CultureInfo? culture = null)
    {
        var d = date.ToLocalTime(); var n = now.ToLocalTime();
        return (d.Date == n.Date ? "" : d.ToString("ddd", culture) + " ") + d.ToString("t", culture);
    }
    public static string ResetCaption(LimitInfo limit, int slot, Look look, DateTimeOffset now, CultureInfo? culture = null)
    {
        if (limit.ResetsAt is not { } at || at <= now) return "not started";
        var text = look.ResetFormat switch {
            ResetFormat.Smart => slot == 0 ? ShortCountdown(at, now) : ClockTime(at, now, culture),
            ResetFormat.Relative => DayCountdown(at, now), ResetFormat.Clock => ClockTime(at, now, culture),
            _ => DayCountdown(at, now) + " · " + ClockTime(at, now, culture)
        };
        return (look.ResetPrefix switch { ResetPrefix.Resets => "resets ", ResetPrefix.Arrow => "↻ ", _ => "" }) + text;
    }
    public static CompactNote? CompactNote(Account account, AccountState state, CultureInfo? culture = null) => state switch {
        AccountState.Idle => new("clock", NoteRole.Quiet, "Waiting for first refresh…"),
        AccountState.NotLoggedIn when account.Provider == Provider.Gemini => new("person.crop.circle.badge.questionmark", NoteRole.Quiet, "Not available: " + account.Provider.ReauthHint()),
        AccountState.NotLoggedIn => new("person.crop.circle.badge.questionmark", NoteRole.Quiet, "Not logged in"),
        AccountState.Denied => new("lock.slash", NoteRole.Warning, "Can't open the saved login"),
        AccountState.NeedsReauth => new("exclamationmark.arrow.trianglehead.2.clockwise.rotate.90", NoteRole.Error, "Login token expired — " + account.Provider.ReauthHintShort(), "Login token expired — " + account.Provider.ReauthHint()),
        AccountState.NeedsSignIn => new("key.slash", NoteRole.Error, "Credentials expired"),
        AccountState.RateLimited r => new("hourglass", NoteRole.Warning, "Usage API throttled — retrying " + r.Until.ToLocalTime().ToString("t", culture)),
        AccountState.Failed f => new("xmark.octagon", NoteRole.Error, f.Message), _ => null
    };
    public static IReadOnlyList<LimitInfo?> CardSlots(UsageSnapshot snapshot) => new LimitInfo?[] {
        snapshot.Limits.FirstOrDefault(l => l.Kind is "session" or "five_hour"),
        snapshot.Limits.FirstOrDefault(l => l.Kind is "weekly_all" or "seven_day") ?? snapshot.Limits.FirstOrDefault(l => l.Kind == "monthly"),
        snapshot.Limits.Where(l => l.Kind == "weekly_scoped").OrderByDescending(l => l.Percent).FirstOrDefault()
    };
    public static string? Coverage(Account account, UsageSnapshot? snapshot) => snapshot is null ? null : account.Provider switch {
        Provider.Gemini => "Antigravity",
        Provider.Codex => OpenAI.Coverage(snapshot),
        _ => null
    };
    public static string SpokenLabel(Account account, AccountState state, Look look, DateTimeOffset now, CultureInfo? culture = null)
    {
        var parts = new List<string> { account.Name, account.Provider.DisplayName() };
        if (account.IsLocal) parts.Add("local");
        var snapshot = state.Numbers; var coverage = Coverage(account, snapshot);
        if (coverage is not null) parts.Add("covers " + coverage);
        var note = snapshot is null ? CompactNote(account, state, culture) : null;
        if (note is not null) parts.Add(note.Tooltip ?? note.Text);
        else if (snapshot is not null) {
            var slots = CardSlots(snapshot);
            for (var i = 0; i < slots.Count; i++) if (slots[i] is { } limit) {
                var words = new List<string> { limit.Label.Replace(" · ", " ") + $" {limit.Percent}%" };
                var heat = HeatFor(limit.Percent, look, limit.Severity).Spoken(); if (heat is not null) words.Add(heat);
                words.Add(limit.ResetsAt is null ? "not started" : "resets " + ResetCaption(limit, i, new Look(), now, culture));
                parts.Add(string.Join(", ", words));
            }
        }
        return string.Join(", ", parts);
    }
    public static string ExtraUsageTotal(SpendInfo spend) => spend.UsedFormatted + (spend.LimitFormatted is { } limit ? $" of {limit} · {spend.Percent}%" : "");
    public static string ExtraUsageStatus(SpendInfo? spend) => spend?.StatusLabel ?? "Off";
    public static bool OffersSignInAgain(Account account, AccountState state) => state is AccountState.NeedsSignIn || account.Provider == Provider.Claude
        // An own login that is gone or can't be decrypted (after a Windows password reset) comes back only this way.
        && (account.IsLocal ? state is AccountState.NeedsReauth or AccountState.NotLoggedIn : state is AccountState.NotLoggedIn or AccountState.Denied);
    public static IReadOnlyList<Account> Ordered(IReadOnlyList<Account> accounts, IReadOnlyDictionary<Guid, AccountState> states, Look look)
    {
        int? Peak(Account a) => states.TryGetValue(a.Id, out var s) ? s.Numbers?.Limits.Select(l => (int?)l.Percent).Max() : null;
        return look.Order switch { CardOrder.MostRoom => accounts.OrderBy(a => Peak(a) ?? 1000).ToArray(), CardOrder.BlockedLast => accounts.OrderBy(a => (Peak(a) ?? 0) >= look.BlockedAt).ToArray(), _ => accounts.ToArray() };
    }
    public static (string Text, Heat Heat)? OneLine(UsageSnapshot snapshot, Look look, DateTimeOffset now, CultureInfo? culture = null)
    {
        var worst = CardSlots(snapshot).Where(l => l is not null).OrderByDescending(l => l!.Percent).FirstOrDefault();
        if (worst is null) return null;
        var reset = worst.ResetsAt is { } at ? $" · resets in {DayCountdown(at, now)} ({ClockTime(at, now, culture)})" : " · not started";
        return ($"{worst.Label} {worst.Percent}%" + reset, HeatFor(worst.Percent, look, worst.Severity));
    }
    public static string LastKnownNumbers(UsageSnapshot snapshot, DateTimeOffset now) => $"Last known numbers · {ShortCountdown(now, snapshot.FetchedAt)} old";
    public static string LimitResetLine(LimitReset reset, Provider provider, CultureInfo? culture = null)
    {
        var parts = new List<string> { $"{reset.Left} left" };
        if (reset.ExpiresAt is { } at) {
            var c = culture ?? CultureInfo.CurrentCulture;
            var pattern = c.DateTimeFormat.ShortDatePattern;
            var yearFirst = pattern.IndexOf('y') < pattern.IndexOf('d') && pattern.IndexOf('y') < pattern.IndexOf('M');
            var monthFirst = pattern.IndexOf('M') < pattern.IndexOf('d');
            parts.Add("use by " + at.ToLocalTime().ToString(yearFirst ? "yyyy MMM d" : monthFirst ? "MMM d, yyyy" : "d MMM yyyy", c));
        }
        if (!reset.UsableNow) parts.Add(provider == Provider.Claude ? "paused" : "not usable now");
        return string.Join(" · ", parts);
    }
    public static string? LimitResetHint(IEnumerable<LimitReset> resets, Provider provider, DateTimeOffset now) => resets.Any(r => r.UsableNow && (r.ExpiresAt is null || r.ExpiresAt > now)) ? provider == Provider.Claude ? "Run /limit-reset in Claude Code on this profile" : "Use one in ChatGPT: Settings › Usage" : null;
    public static TimeSpan Seconds(this GraphSpan span) => TimeSpan.FromDays(span switch { GraphSpan.Day => 1, GraphSpan.Week => 7, _ => 30 });
    public static string Spoken(this GraphSpan span) => span switch { GraphSpan.Day => "last 24 hours", GraphSpan.Week => "last 7 days", _ => "last 30 days" };
    public static IReadOnlyList<T> Thin<T>(IReadOnlyList<T> points, int maxCount) { var step = Math.Max(1, points.Count / maxCount); return points.Where((_, i) => i % step == 0).ToArray(); }
    public static string Status(bool refreshing, DateTimeOffset? lastRefresh, IEnumerable<AccountState> states, DateTimeOffset now, CultureInfo? culture = null)
    {
        if (refreshing) return "Refreshing…";
        if (lastRefresh is null) return "Never refreshed";
        var list = states.ToArray(); var old = list.OfType<AccountState.Stale>().Select(s => (DateTimeOffset?)s.Snapshot.FetchedAt).Max();
        if (!list.Any(s => s is AccountState.Ok) && old is { } from) return "Can't refresh · numbers from " + ClockTime(from, now, culture);
        return "Updated " + lastRefresh.Value.ToLocalTime().ToString("t", culture);
    }
}
