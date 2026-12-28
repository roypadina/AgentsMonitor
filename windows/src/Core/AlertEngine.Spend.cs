using System.Globalization;

namespace AgentsMonitor;

public sealed partial class AlertEngine
{
    public Seq<Alert> EvaluateSpendRules(IReadOnlyList<SpendRule> rules, OpenRouterSnapshot snapshot, Func<string, string> displayName,
        Func<string, SpendWindow, double?> spent, DateTimeOffset now)
    {
        var alerts = new List<Alert>();
        var healthy = snapshot.Keys.Where(key => key.Error is null).ToArray();

        void Check(SpendRule rule, string target, bool breached, DateTimeOffset? window, string title, string body)
        {
            var key = $"or|{Json.Id(rule.Id)}|{target}";
            var stored = Memory.GetValueOrDefault(key);
            var fire = breached && (stored is null || !IsSameWindow(stored.Window, window) || stored.Level == AlertLevel.None);
            Memory[key] = new MemoryEntry(breached ? rule.Level : AlertLevel.None, window);
            if (fire) alerts.Add(new Alert(OpenRouter.AlertAccountId, "OpenRouter", key, title, body, rule.Level));
        }

        IEnumerable<OpenRouterKeyUsage> Scoped(SpendScope scope) =>
            scope is SpendScope.Key single ? healthy.Where(key => key.Id == single.Id) : healthy;

        double? Value(OpenRouterKeyUsage key, SpendWindow window) =>
            window.IsRolling() ? spent(key.Id, window) : key.Spend(window);

        foreach (var rule in rules.Where(rule => rule.Enabled))
        {
            switch (rule.Kind)
            {
                case SpendRuleKind.Spend:
                    var window = rule.Window.IsRolling() ? (DateTimeOffset?)null : rule.Window.Start(now);
                    void Test(string target, double total, string name) =>
                        Check(rule, target, total >= rule.Threshold, window, $"OpenRouter — {name}",
                            $"{OpenRouter.FormatUsd(total)} spent {rule.Window.Phrase()} · over {OpenRouter.FormatUsd(rule.Threshold)}");

                    if (rule.Scope is SpendScope.AllKeys)
                    {
                        var values = healthy.Select(key => Value(key, rule.Window)).OfType<double>().ToArray();
                        var total = values.Sum();
                        // A key that can't be read right now still has its last amount. Under the threshold without it but not with it: no
                        // verdict, so that its return is not told as new spend.
                        var missing = snapshot.Keys.Where(key => key.Error is not null).Sum(key => Value(key, rule.Window) ?? 0);
                        if (values.Length > 0 && (total >= rule.Threshold || total + missing < rule.Threshold)) Test("all", total, "all keys");
                    }
                    else
                    {
                        foreach (var key in Scoped(rule.Scope))
                            if (Value(key, rule.Window) is { } total) Test(key.Id, total, displayName(key.Id));
                    }
                    break;

                case SpendRuleKind.CapRemaining:
                    // An all-keys cap rule checks each cap separately.
                    foreach (var key in Scoped(rule.Scope))
                    {
                        if (key.CapTotal is not { } total || key.CapRemaining is not { } remaining || total <= 0)
                            continue;
                        var capWindow = OpenRouter.UtcWindowStart(key.LimitReset ?? key.Budget?.ResetInterval, now);
                        var percent = remaining / total * 100;
                        var isPercent = rule.Unit == SpendUnit.Percent;
                        var value = isPercent ? percent : remaining;
                        var left = isPercent
                            ? ((long)Math.Round(percent, MidpointRounding.AwayFromZero)).ToString(CultureInfo.InvariantCulture) + "% left"
                            : $"{OpenRouter.FormatUsd(remaining)} of {OpenRouter.FormatUsd(total)} left";
                        Check(rule, key.Id, value <= rule.Threshold, capWindow,
                            $"OpenRouter — {displayName(key.Id)} cap", $"{left} · below {rule.ThresholdText()}");
                    }
                    break;

                case SpendRuleKind.Balance:
                    if (snapshot.Balance is { } balance)
                        Check(rule, "balance", balance.Usd <= rule.Threshold, null, "OpenRouter — balance",
                            $"{OpenRouter.FormatUsd(balance.Usd)} left · below {OpenRouter.FormatUsd(rule.Threshold)}");
                    break;
            }
        }
        return alerts.ToSeq();
    }
}
