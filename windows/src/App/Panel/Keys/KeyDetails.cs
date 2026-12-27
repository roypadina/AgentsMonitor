using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class KeyDetails
{
    private const int Bleed = 6;

    public static UIElement Card<T>(AppStore store, PanelState state, string id, Func<T?> data,
        Func<T, bool, bool, int, UIElement> build) where T : class
    {
        var wasOpen = state.OpenKeys.Contains(id);
        return new Live<(T? Data, bool Open, int Radius)>(store,
            () => (data(), state.OpenKeys.Contains(id), store.Settings.Look.CardRadius),
            value =>
            {
                var animate = value.Open && !wasOpen;
                wasOpen = value.Open;
                return value.Data is { } row
                    ? build(row, value.Open, animate, value.Radius)
                    : new Border { Visibility = Visibility.Collapsed };
            }, state);
    }

    public static FrameworkElement CardBody(AppStore store, PanelState state, string id, int radius,
        bool open, bool animate, bool canOpen, string spoken, string? value, UIElement header,
        Func<UIElement> detail, ContextMenu? menu = null, string tip = "", Action? opening = null)
    {
        string? openState = canOpen ? open ? "expanded" : "collapsed" : null;
        var name = string.Join(", ", new[] { spoken, openState, value }.OfType<string>());
        var hint = canOpen ? open ? "Hides the details" : "Shows the details" : "";
        var button = KeySection.Plain(header, name, () =>
        {
            if (!canOpen) return;
            var opens = !state.OpenKeys.Contains(id);
            state.ToggleKey(id, store.Settings.Look.ExpandOne);
            if (opens && !PDLook.Still) opening?.Invoke();
        }, tip);
        button.Named(name, hint);
        button.Padding = new Thickness(Bleed, 0, Bleed, 0);
        button.ContextMenu = menu;
        // A key with an error still needs keyboard access to its menu.
        button.Focusable = canOpen || menu is not null;
        button.Opacity = canOpen || PDLook.HighContrast ? 1 : 0.5;
        AutomationProperties.SetAutomationId(button, id);

        var card = new Border
        {
            CornerRadius = new CornerRadius(radius),
            Margin = new Thickness(KeySection.Inset - Bleed, 0, KeySection.Inset - Bleed, 0),
            Child = button,
        };
        if (!open) return card;

        var inside = new Border { Child = detail() }.Margin(2 * Bleed, 2, 2 * Bleed, 8);
        if (animate)
            inside.Loaded += (_, _) =>
            {
                if (PDLook.Motion) inside.BeginAnimation(UIElement.OpacityProperty, Motion(0, 1, 0.22));
            };

        card.Child = null;
        card.Child = V(0, button, inside);
        card.Padding = new Thickness(0, 4, 0, 4);
        card.Color(Border.BackgroundProperty, PDColor.Soft);
        if (PDLook.HighContrast)
        {
            card.BorderThickness = new Thickness(1);
            card.Color(Border.BorderBrushProperty, PDColor.Stroke);
        }
        return card;
    }

    internal sealed record Day(DateTimeOffset Date, double Usd, double Estimate = 0, bool InProgress = false);

    public static UIElement DailyChart(IReadOnlyList<Day> days, double height, string label, string caption,
        bool animate, bool sectionSummary = false)
    {
        var plot = new Grid { Height = height };
        var first = days[0].Date;
        var columns = (days[^1].Date - first).Days + 1;
        for (var index = 0; index < columns; index++)
            plot.ColumnDefinitions.Add(new ColumnDefinition());
        var baseline = Hairline().Color(Border.BackgroundProperty, PDColor.ControlEdge);
        baseline.VerticalAlignment = VerticalAlignment.Bottom;
        baseline.IsHitTestVisible = false;
        AccountRows.FollowTheme(baseline, () => baseline.Opacity = PDLook.HighContrast ? 1 : 0.45);
        var max = days.Max(d => d.Usd);
        foreach (var day in days)
        {
            var today = day == days[^1];
            var date = today ? "Today" : ShortDate(day.Date.UtcDateTime);
            var partial = day.Estimate > 0 || day.InProgress;
            var value = KeyWords.ChartValue(day.Usd, partial);
            var slot = new Grid();
            slot.ColumnDefinitions.Add(new() { Width = new GridLength(0.19, GridUnitType.Star) });
            slot.ColumnDefinitions.Add(new() { Width = new GridLength(0.62, GridUnitType.Star) });
            slot.ColumnDefinitions.Add(new() { Width = new GridLength(0.19, GridUnitType.Star) });
            var bar = new Border
            {
                Height = max > 0 ? Math.Max(0, day.Usd) / max * (height - baseline.Height) : 0,
                VerticalAlignment = VerticalAlignment.Bottom,
                CornerRadius = new CornerRadius(1.5, 1.5, 0, 0),
            };
            var opacity = today ? 0.85 : partial && !sectionSummary ? 0.4 : 0.28;
            AccountRows.FollowTheme(bar, () =>
            {
                bar.Opacity = PDLook.HighContrast ? 1 : opacity;
                bar.Color(Border.BackgroundProperty, PDLook.HighContrast && today ? PDColor.Accent : PDColor.Ink);
            });
            if (animate)
            {
                var scale = new ScaleTransform();
                bar.RenderTransformOrigin = new Point(0.5, 1);
                bar.RenderTransform = scale;
                bar.Loaded += (_, _) =>
                {
                    if (PDLook.Motion) scale.BeginAnimation(ScaleTransform.ScaleYProperty, Motion(0, 1, 0.22));
                };
            }
            Grid.SetColumn(bar, 1);
            slot.Children.Add(bar);
            var spoken = $"{date}, {value}";
            var cell = new ChartDay { Child = slot, Background = Brushes.Transparent }.Named(spoken).Tip(spoken);
            Grid.SetColumn(cell, (day.Date - first).Days);
            plot.Children.Add(cell);
        }

        Grid.SetColumnSpan(baseline, columns);
        plot.Children.Add(baseline);
        return new ChartGroup
        {
            Focusable = false,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Content = V(3, plot, Fill(Text(ShortDate(first.UtcDateTime), PDFont.Small, PDColor.SecondaryInk),
                right: KeySection.Amount(caption, color: PDColor.SecondaryInk).Margin(8))),
        }.Named(label);
    }

    public static string ShortDate(DateTime date) => date.ToString(
        CultureInfo.CurrentCulture.DateTimeFormat.MonthDayPattern.Replace("MMMM", "MMM", StringComparison.Ordinal),
        CultureInfo.CurrentCulture);

    private sealed class ChartGroup : ContentControl
    {
        protected override AutomationPeer OnCreateAutomationPeer() => new ChartGroupPeer(this);
    }

    private sealed class ChartGroupPeer(ChartGroup owner) : FrameworkElementAutomationPeer(owner)
    {
        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Group;
    }

    private sealed class ChartDay : Border
    {
        protected override AutomationPeer OnCreateAutomationPeer() => new ChartDayPeer(this);
    }

    private sealed class ChartDayPeer(ChartDay owner) : FrameworkElementAutomationPeer(owner)
    {
        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Text;
    }

    public static TextBlock Note(string words, bool wrap = true) => Text(words, PDFont.Small, PDColor.SecondaryInk, wrap: wrap);

    private static UIElement Facts(IEnumerable<(string Label, string Value)> rows) =>
        V(2, rows.Select(row => (UIElement)Fill(Said(row.Value, PDFont.Small).Tip(row.Value),
            left: new Border { Width = 74, Child = Note(row.Label, wrap: false) }.Margin(0, 0, 8))).ToArray());

    private sealed record ModelRow(string Name, double Usd, string Detail);

    private static UIElement ModelSplit(string title, IEnumerable<ModelRow> models)
    {
        const int shown = 5;
        var rows = models.ToArray();
        var block = V(2, AccountRows.SectionTitle(title));
        Grid.SetIsSharedSizeScope(block, true);
        foreach (var row in rows.Take(shown))
        {
            var amount = KeySection.Amount(OpenRouter.FormatUsd(row.Usd));
            amount.MinWidth = 62;
            TextBlock.SetTextAlignment(amount, TextAlignment.Right);
            var count = KeySection.Amount(row.Detail, color: PDColor.SecondaryInk).Margin(8, 0, 8);
            var line = new Grid
            {
                ColumnDefinitions =
                {
                    new ColumnDefinition(),
                    new() { Width = GridLength.Auto },
                    new() { Width = GridLength.Auto, SharedSizeGroup = "ModelAmount" },
                },
                Children = { Said(row.Name, PDFont.Small).Tip(row.Name), count, amount },
            };
            Grid.SetColumn(count, 1);
            Grid.SetColumn(amount, 2);
            block.Children.Add(line);
        }
        if (rows.Length > shown)
            block.Children.Add(Note($"{rows.Length - shown} more · {OpenRouter.FormatUsd(rows.Skip(shown).Sum(row => row.Usd))}"));
        return block;
    }

    public static UIElement Anthropic(AnthropicKeySpend key, bool animate)
    {
        var facts = new List<(string Label, string Value)>();
        if (key.Hint is { } hint) facts.Add(("Key", hint));
        facts.Add(("Status", key.Active ? "Active" : "Inactive or deleted"));
        var details = V(8, Facts(facts));
        if (key.Daily.Count == 0)
            details.Children.Add(Note("Spend per day isn't available right now: Anthropic's cost report didn't answer. It comes back at the next refresh."));
        else
        {
            var days = key.Daily.Select(day => new Day(day.Day, day.TotalUsd, day.EstimatedUsd)).ToArray();
            details.Children.Add(DailyChart(days, 52, $"{key.Name} spend per day, last 30 days",
                KeyWords.ChartCaption(days.Select(day => day.Usd).ToArray()), animate));
            if (key.EstimatedUsd > 0)
                details.Children.Add(Note("The last day or two are estimated from token counts at list prices; the cost report lands a day late."));
        }
        if (key.Models.Count == 0)
            details.Children.Add(Note("The model split isn't available right now: Anthropic's usage report didn't answer."));
        else
        {
            details.Children.Add(ModelSplit("By model · tokens at list price", key.Models.Select(model =>
                new ModelRow(KeyWords.ShortModelName(model.Model), model.Usd,
                    $"in {KeyWords.CompactCount(model.InputTokens)} · out {KeyWords.CompactCount(model.OutputTokens)} · " +
                    $"cache {KeyWords.CompactCount(model.CacheReadTokens + model.CacheWriteTokens)}"))));
            details.Children.Add(Note("Anthropic's usage report has no request counts, only tokens."));
        }
        return details;
    }

    public static UIElement OpenRouterDetail(AppStore store, OpenRouterKeyConfig config, OpenRouterKeyUsage usage, bool animate)
    {
        var facts = new List<(string Label, string Value)>();
        if (usage.Label.Length > 0) facts.Add(("Key", usage.Label));
        facts.Add(("All time", OpenRouter.FormatUsd(usage.Usage)));
        if (usage.ExpiresAt is { } expires)
            facts.Add(("Expires", ShortDate(expires.ToLocalTime().DateTime) + (CultureInfo.CurrentCulture.DateTimeFormat.MonthDayPattern.StartsWith('M') ? ", " : " ") + expires.ToLocalTime().Year));

        var activity = new Live<(bool Configured, OpenRouterActivityState? State)>(store,
            () => (store.Settings.OpenRouter.ManagementKeyConfigured, store.OpenRouterActivity.GetValueOrDefault(config.Id)),
            value =>
            {
                if (config.Source == KeySource.Pasted)
                    return Note("Per-day usage needs the management key. This key was added on its own, so OpenRouter only reports its today, week, month and all-time totals.");
                if (!value.Configured) return Note("Per-day usage needs the management key (Settings › OpenRouter).");
                if (value.State is OpenRouterActivityState.Failed failure)
                    return Said($"Couldn't load this key's days: {failure.Message}", PDFont.Small, PDColor.SecondaryInk, wrap: true);
                if (value.State is not OpenRouterActivityState.Ok loaded)
                {
                    animate = true;
                    return H(6, Icon(PDGlyph.Refresh, PDFont.Small.Size, PDColor.SecondaryInk), Note("Loading the last 30 days…"));
                }
                var view = Activity(config, usage, loaded.Activity, animate);
                animate = false;
                return view;
            });
        return V(8, Facts(facts), activity);
    }

    private static UIElement Activity(OpenRouterKeyConfig config, OpenRouterKeyUsage usage, OpenRouterKeyActivity activity, bool animate)
    {
        // The activity API ends at yesterday. The row's current total supplies today.
        var days = activity.Days.Select(day => new Day(day.Day, day.Usd))
            .Append(new Day(new DateTimeOffset(activity.FetchedAt.UtcDateTime.Date), usage.UsageDaily, InProgress: true))
            .TakeLast(30).ToArray();
        var requests = FormattableString.Invariant($"{activity.Requests:N0} requests · {KeyWords.CompactCount(activity.PromptTokens)} prompt · ") +
            $"{KeyWords.CompactCount(activity.CompletionTokens)} completion" +
            (activity.ReasoningTokens > 0 ? $" · {KeyWords.CompactCount(activity.ReasoningTokens)} reasoning" : "") +
            " in the 30 completed days.";
        return V(8,
            DailyChart(days, 52, $"{config.DisplayName} spend per day, last 30 days",
                KeyWords.ChartCaption(days.Select(day => day.Usd).ToArray()), animate),
            Note(requests), activity.Models.Count == 0 ? Note("No requests in the last 30 days.") :
                ModelSplit("By model", activity.Models.Select(model =>
                    new ModelRow(model.Model, model.Usd, FormattableString.Invariant($"{model.Requests:N0} req")))));
    }

    public static DoubleAnimation Motion(double from, double to, double seconds) => new(from, to, TimeSpan.FromSeconds(seconds))
    {
        EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseOut },
        FillBehavior = FillBehavior.Stop,
    };
}
