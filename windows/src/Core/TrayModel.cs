namespace AgentsMonitor;

public sealed record TrayMark(Guid Id, string Name, Provider Provider, int Percent, Severity Severity = Severity.Normal, bool Followed = false);
public sealed record TrayIconMark(Guid Id, int Level, int Percent);
public sealed record TrayIcon(int? Number, IReadOnlyList<TrayIconMark> Marks);

public sealed class TrayModel
{
    public IReadOnlyList<TrayMark> Marks { get; init; } = Array.Empty<TrayMark>();
    public int? Number { get; init; }
    public string? NumberAccount { get; init; }
    public IReadOnlyList<string> Extras { get; init; } = Array.Empty<string>();
    public string Text => string.Join(" · ", (Number is { } n ? new[] { $"{n}%" } : Array.Empty<string>()).Concat(Extras));
    public static UsageSnapshot? MenuBarSnapshot(AccountState state, DateTimeOffset now) => state switch { AccountState.Ok o => o.Snapshot, AccountState.Stale s when (now - s.Snapshot.FetchedAt).TotalSeconds < 3600 => s.Snapshot, _ => null };
    public static TrayModel MenuBarModel(IReadOnlyList<Account> accounts, IReadOnlyDictionary<Guid, AccountState> states, Settings settings, DateTimeOffset now, IEnumerable<string>? openRouterTexts = null)
    {
        var look = settings.Look;
        var live = accounts.Where(a => a.Placement.ShowsInMenuBar()).Select(a => (Account: a, Snapshot: states.TryGetValue(a.Id, out var s) ? MenuBarSnapshot(s, now) : null)).Where(p => p.Snapshot is not null).Select(p => (p.Account, Snapshot: p.Snapshot!)).ToArray();
        int? Percent(LimitSource source, Account a, UsageSnapshot s) => source.Percent(s) ?? (a.Provider == Provider.Claude ? null : s.BlockingPercent ?? s.Limits.Select(l => (int?)l.Percent).Max());
        var valued = live.Select(p => (p.Account, Percent: Percent(look.NumberSource, p.Account, p.Snapshot))).Where(p => p.Percent is not null).ToArray();
        var room = valued.OrderBy(p => p.Percent).FirstOrDefault();
        var followed = look.NumberFollows switch { NumberFollow.MostRoom => room, NumberFollow.Worst => valued.OrderByDescending(p => p.Percent).FirstOrDefault(), NumberFollow.Local => valued.FirstOrDefault(p => p.Account.IsLocal && p.Account.Provider == Provider.Claude), _ => valued.FirstOrDefault(p => Json.Id(p.Account.Id) == look.NumberFollows) };
        if (followed.Account is null) followed = room;
        var visible = followed.Account is not null && (look.NumberVisible == NumberVisible.Always || (look.NumberVisible == NumberVisible.FromWarn && look.Level(followed.Percent!.Value) > 0));
        var marks = new List<TrayMark>();
        if (look.MarkScope != MarkScope.None) foreach (var p in live) if (look.MarkScope == MarkScope.All || p.Account.Provider == Provider.Claude) { var percent = Percent(look.MarkSource, p.Account, p.Snapshot); if (percent is { } value) marks.Add(new(p.Account.Id, p.Account.Name, p.Account.Provider, value, Followed: p.Account.Id == followed.Account?.Id)); }
        var extras = new List<string>();
        if (settings.MenuBarShowSpend) {
            var spends = live.Select(p => p.Snapshot.Spend).Where(s => s is { Enabled: true, UsedMinor: > 0 }).Select(s => s!).ToArray();
            if (spends.Length > 0) { var first = spends[0]; extras.Add(new SpendInfo(spends.Where(s => s.Currency == first.Currency && s.Exponent == first.Exponent).Sum(s => s.UsedMinor), null, first.Exponent, first.Currency, 0, Severity.Normal, true).UsedCompact); }
        }
        if (openRouterTexts is not null) extras.AddRange(openRouterTexts);
        return new() { Marks = marks, Number = visible ? followed.Percent : null, NumberAccount = visible ? followed.Account!.Name : null, Extras = extras };
    }
    public static TrayIcon Icon(TrayModel model, Look look) => new(model.Number, model.Marks.Select(m => new TrayIconMark(m.Id, look.Level(m.Percent), m.Percent)).ToArray());
    public static string Tip(TrayModel model, Look look, IEnumerable<AccountState> trayStates)
    {
        var lines = new List<string>();
        if (model.Number is { } n) {
            var name = model.NumberAccount ?? "";
            if (name.Length > 24) { var at = name.IndexOf('@'); if (at >= 0) name = name[..at]; if (name.Length > 24) name = name[..23] + "…"; }
            var suffix = look.NumberFollows switch { NumberFollow.MostRoom => " has the most room", NumberFollow.Worst => " is the fullest", _ => "" };
            lines.Add($"{n}% · {name}{suffix}");
        }
        var standing = new Standing(trayStates, look);
        var counts = string.Join(", ", standing.Counts().Where(c => c.Count > 0).Select(c => $"{c.Count} {c.Words}"));
        if (counts.Length > 0) lines.Add(counts);
        if (model.Extras.Count > 0) lines.Add(string.Join(" · ", model.Extras));
        while (lines.Count > 0 && string.Join("\n", lines).Length > 127) lines.RemoveAt(lines.Count - 1);
        return lines.Count == 0 ? "Agents Monitor" : string.Join("\n", lines);
    }
    public static IReadOnlyDictionary<string, string> OpenRouterTags(IReadOnlyList<OpenRouterKeyConfig> keys)
    {
        var tags = keys.ToDictionary(k => k.Id, k => "o" + string.Concat(k.DisplayName.Where(char.IsNumber)));
        if (tags.Values.Distinct().Count() != keys.Count) for (var i = 0; i < keys.Count; i++) tags[keys[i].Id] = $"o{i + 1}";
        return tags;
    }
    public static int? OpenRouterPercent(OpenRouterKeyUsage? usage, IEnumerable<SpendRule> rules, Func<string, SpendWindow, double?> spent)
    {
        if (usage is null || usage.Error is not null) return null;
        if (usage.CapPercent is { } cap) return cap;
        var ratios = rules.Where(r => r.Enabled && r.Kind == SpendRuleKind.Spend && r.Threshold > 0 && (r.Scope is SpendScope.EachKey || r.Scope is SpendScope.Key k && k.Id == usage.Id)).Select(r => spent(usage.Id, r.Window) / r.Threshold * 100).Where(v => v.HasValue).ToArray();
        return ratios.Length == 0 ? null : Math.Clamp((int)Math.Round(ratios.Max()!.Value, MidpointRounding.AwayFromZero), 0, 100);
    }
    public static string OpenRouterSummary(OpenRouterState state, int keyCount, bool showBalance = true)
    {
        static string Short(string s) { var clause = s.Split(" — ")[0]; return clause.Length == 0 ? clause : char.ToLowerInvariant(clause[0]) + clause[1..]; }
        if (state is OpenRouterState.Idle) return "checking…";
        if (state is OpenRouterState.Failed f) return Short(f.Message);
        var snapshot = state.Numbers!;
        if (snapshot.ManagementError is { } error) return Short(error);
        var parts = new List<string>(); if (showBalance && snapshot.Balance is { } balance) parts.Add("balance " + OpenRouter.FormatUsd(balance.Usd)); if (keyCount > 0) parts.Add(KeyWords.KeyCount(keyCount)); return string.Join(" · ", parts);
    }
    public static IReadOnlyList<string> OpenRouterMenuBarTexts(OpenRouterState state, IReadOnlyList<OpenRouterKeyConfig> keys, bool hasTrayAccounts, OpenRouterSettings settings, DateTimeOffset now, IEnumerable<SpendRule> rules, Func<string, SpendWindow, double?> spent)
    {
        var snapshot = state switch { OpenRouterState.Ok o => o.Snapshot, OpenRouterState.Stale s when (now - s.Snapshot.FetchedAt).TotalSeconds < 3600 => s.Snapshot, _ => null };
        if (snapshot is null) return Array.Empty<string>();
        var shown = keys.Where(k => k.Placement.ShowsInMenuBar()).ToArray();
        var tags = shown.Length == 1 && !hasTrayAccounts ? new Dictionary<string, string>() : OpenRouterTags(shown);
        var texts = new List<string>();
        foreach (var key in shown) { var usage = snapshot.Keys.FirstOrDefault(u => u.Id == key.Id); if (usage is null || usage.Error is not null) continue; var p = OpenRouterPercent(usage, rules, spent); var value = p is { } percent ? $"{percent}%" : OpenRouter.FormatUsdCompact(usage.UsageDaily); texts.Add(tags.TryGetValue(key.Id, out var tag) ? tag + " " + value : value); }
        if (settings.BalancePlacement.ShowsInMenuBar() && snapshot.Balance is { } balance) texts.Add(OpenRouter.Money(balance.Usd, 0));
        return texts;
    }
}
