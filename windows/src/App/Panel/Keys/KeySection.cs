using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class KeySection
{
    public const int Inset = 11;
    private const int HeaderHeight = 26;

    internal sealed record Problem(string Text, bool Error = false, bool Retry = false);
    internal sealed record HeaderWords(string? Words, string? Detail = null, Problem? Problem = null);
    internal sealed record FooterWords(int More, string? Total = null, string? Spoken = null,
        bool Waiting = false, string? Partial = null, string? Note = null, int Hidden = 0);

    public static UIElement WhenShown(AppStore store, Func<bool> shown, Func<int> gap, Func<Border> build) =>
        new Live<(bool Shown, int Gap)>(store, () => shown() ? (true, gap()) : (false, 0),
            value => value.Shown ? build().Margin(0, value.Gap) : new Border { Visibility = Visibility.Collapsed });

    public static Border Build(AppStore store, PanelState state, PanelSection section,
        string title, string spokenItems, Func<HeaderWords> header, UIElement rows, Func<FooterWords> footer,
        Action? openKeysSettings = null, UIElement? beforeRows = null)
    {
        bool Open() => state.OpenSections.Contains(section);

        var chevron = Icon(PDGlyph.Right, PDFont.Small.Size, PDColor.SecondaryInk);
        chevron.FontWeight = FontWeights.Bold;
        var expanded = Open();
        var rotation = new RotateTransform(expanded ? 90 : 0);
        chevron.RenderTransformOrigin = new Point(0.5, 0.5);
        chevron.RenderTransform = rotation;
        var toggle = Plain(H(6, chevron, Text(title, PDFont.BodyStrong)).Margin(0, 0, 6),
            title, () => state.ToggleSection(section));
        toggle.MinHeight = HeaderHeight;
        toggle.Padding = new Thickness(Inset - 5, 0, 0, 0);
        AutomationProperties.SetAutomationId(toggle, section.ToString());

        void UpdateHeader(bool animate)
        {
            var open = Open();
            if (open != expanded)
            {
                expanded = open;
                var previous = rotation.Angle;
                rotation.Angle = open ? 90 : 0;
                rotation.BeginAnimation(RotateTransform.AngleProperty,
                    animate && PDLook.Motion ? KeyDetails.Motion(previous, open ? 90 : 0, 0.18) : null);
            }
            toggle.Named((open ? "Collapse " : "Expand ") + spokenItems);
        }
        void StateChanged() => UpdateHeader(animate: true);
        toggle.Loaded += (_, _) =>
        {
            state.Changed -= StateChanged;
            state.Changed += StateChanged;
            UpdateHeader(animate: false);
        };
        toggle.Unloaded += (_, _) => state.Changed -= StateChanged;
        UpdateHeader(animate: false);

        var summary = new Live<HeaderWords>(store, header, value =>
            Fill(H(6, Said(value.Words ?? "", PDFont.Small, PDColor.SecondaryInk),
                    value.Problem is { } problem ? ProblemIcon(problem.Error) : null),
                right: value.Detail is { } detail ? Text(detail, PDFont.Small, PDColor.SecondaryInk).Margin(6) : null));
        var headerRow = new Border
        {
            Child = Fill(summary.Margin(0, 0, Inset - 5), left: toggle),
            Background = Brushes.Transparent, CornerRadius = new CornerRadius(PDRadius.Card - 5), Margin = new Thickness(5, 0, 5, 0),
        };
        headerRow.MouseEnter += (_, _) => headerRow.SetResourceReference(Border.BackgroundProperty, PDColor.SoftHover);
        headerRow.MouseLeave += (_, _) => headerRow.Background = Brushes.Transparent;

        var problemLine = new Live<(Problem? Problem, bool Refreshing)>(store,
            () =>
            {
                var problem = header().Problem;
                return (problem, problem?.Retry == true && store.IsRefreshing);
            },
            value =>
            {
                if (value.Problem is not { } problem) return new Border { Visibility = Visibility.Collapsed };
                var retry = problem.Retry
                    ? new PDButton("Try Again", async () => await store.Refresh(), "Ask OpenRouter again", small: true)
                        { IsEnabled = !value.Refreshing }.Margin(4)
                    : null;
                var line = Fill(Said(problem.Text, PDFont.Small, PDColor.SecondaryInk, lines: 2), right: retry);
                line.HorizontalAlignment = HorizontalAlignment.Left;
                return line.Margin(Inset, 0, Inset, 4);
            });

        var foot = new Live<FooterWords>(store, footer, value =>
        {
            UIElement? more = value.More > 0
                ? Plain(Text($"{value.More} more", PDFont.Small, PDColor.SecondaryInk),
                    $"Show {value.More} more {spokenItems}", () =>
                    {
                        if (Open()) return;
                        toggle.Focus();
                        state.ToggleSection(section);
                    })
                : null;
            var total = value.Total is { } words ? Amount(words, value.Waiting, strong: true) : null;
            if (total is not null)
            {
                total.HorizontalAlignment = HorizontalAlignment.Right;
                total.Named(value.Waiting ? "Total, checking" :
                    (value.Spoken ?? value.Total!) + (value.Partial is null ? "" : ", partial"));
            }
            var amount = value.Partial is not null && !value.Waiting && total is not null
                ? H(6, ProblemIcon(), total) : total;
            if (amount is not null) amount.HorizontalAlignment = HorizontalAlignment.Right;
            var summaryLine = more is not null || amount is not null
                ? Fill(amount ?? new Border(), left: more).Margin(Inset, 0, Inset)
                : null;
            if (summaryLine is not null) summaryLine.MinHeight = 24;
            var hidden = value.Hidden > 0 && openKeysSettings is not null
                ? Plain(Caption($"{KeyWords.KeyCount(value.Hidden, "hidden key")} — see Settings"),
                    $"{KeyWords.KeyCount(value.Hidden, "hidden key")} — see Settings", openKeysSettings, "Opens Settings")
                : null;

            return V(0, summaryLine,
                !value.Waiting && value.Total is not null && value.Partial is { } partial ? Caption(partial) : null,
                value.Note is { } note ? Caption(note) : null, hidden);
        }, state);

        KeyboardNavigation.SetDirectionalNavigation(rows, KeyboardNavigationMode.Contained);
        return Box(V(0, headerRow, problemLine, beforeRows, rows, foot), PDColor.Surface, PDRadius.Card, padY: 5, stroke: PDColor.Stroke);
    }

    private static FrameworkElement Caption(string words) =>
        Text(words, PDFont.Small, PDColor.SecondaryInk, wrap: true).Margin(Inset, 0, Inset, 4);

    public static PDButton Plain(UIElement content, string name, Action click, string tip = "") =>
        new PDButton(name, click, tip, PDButtonKind.Plain)
        {
            Content = content, Padding = new Thickness(0), HorizontalContentAlignment = HorizontalAlignment.Stretch,
        }.Named(name, tip);

    public static FrameworkElement ProblemIcon(bool error = false)
    {
        if (!error) return Icon(AccountRows.WarningGlyph, PDFont.Small.Size, PDColor.RoleInk(PDRole.Turn));

        // not in the library yet
        var ink = PDColor.RoleInk(PDRole.Fix);
        var size = PDFont.Small.Size;
        return new Grid
        {
            Width = size, Height = size, VerticalAlignment = VerticalAlignment.Center,
            Children =
            {
                new Path
                {
                    Data = Geometry.Parse("M4,1 H8 L11,4 V8 L8,11 H4 L1,8 V4 Z"),
                    StrokeThickness = 1,
                }.Color(Shape.StrokeProperty, ink),
                Icon(PDGlyph.Close, size / 2, ink),
            },
        };
    }

    public static FrameworkElement Amount(string words, bool waiting = false, bool strong = false, string color = PDColor.Ink)
    {
        var amount = Text(words, strong ? PDFont.SmallStrong : PDFont.Small, color);
        Typography.SetNumeralAlignment(amount, FontNumeralAlignment.Tabular);
        if (!waiting) return amount;

        amount.Visibility = Visibility.Hidden;
        return new Grid
        {
            Children =
            {
                amount,
                new PDCapsule { Height = 6.5, VerticalAlignment = VerticalAlignment.Center, Opacity = 0.25 }
                    .Color(Border.BackgroundProperty, PDColor.SecondaryInk),
            },
        }.Named("checking");
    }

    public static TextBlock Name(string name, PDFont font, double maxWidth, string color = PDColor.Ink)
    {
        var label = Said(name, font, color).Tip(name);
        label.MaxWidth = maxWidth;
        label.HorizontalAlignment = HorizontalAlignment.Left;
        return label;
    }

    public static ContextMenu RowMenu(AppStore store, KeyRef key, Placement placement, bool counted)
    {
        var entries = new List<PDMenuEntry?>
        {
            new("Show When Collapsed", async () => await store.SetPlacement(placement.WithPopover(!placement.ShowsInPopover()), [key]),
                On: placement.ShowsInPopover())
        };
        if (key.Provider == KeyProvider.OpenRouter)
            entries.Add(new("Show in Tray", async () => await store.SetPlacement(placement.WithMenuBar(!placement.ShowsInMenuBar()), [key]),
                On: placement.ShowsInMenuBar()));
        entries.Add(new("Count in Total", async () => await store.SetCounted(!counted, [key]), On: counted));
        entries.Add(null);
        entries.Add(new("Hide", async () => await store.SetPlacement(placement.WithMore(false), [key])));
        var menu = PDMenu.Make(entries);
        foreach (var item in menu.Items.OfType<MenuItem>().Take(entries.Count - 2)) item.IsCheckable = true;
        return menu;
    }

    public static Border Totals(AppStore store, PanelState state)
    {
        bool Open() => state.OpenSections.Contains(PanelSection.Totals);
        Seq<Guid> Shown() => store.SpendGroups.Where(g => Open() || g.ShowsWhenCollapsed).Select(g => g.Id).ToSeq();
        var rows = V(0, TotalRow(store, state, null),
            new Live<Seq<Guid>>(store, Shown, ids => V(0, ids.Select(id => TotalRow(store, state, id)).ToArray()), state));
        return Build(store, state, PanelSection.Totals, "Totals", "totals", () => new("UTC day, week, month"), rows,
            () => new(store.SpendGroups.Count - Shown().Count, Note: Open()
                ? "Day, week and month follow the UTC calendar." +
                    (store.AnthropicSpend is AnthropicSpendState.Off ? "" : " Anthropic's last day or two are estimates.")
                : null));
    }

    private sealed record TotalRowData(SpendGroup Group, SpendTotal Total, string? Partial,
        Seq<KeyLine> Breakdown, int Hidden, double HiddenMonth);

    private static UIElement TotalRow(AppStore store, PanelState state, Guid? groupId)
    {
        var id = groupId is { } guid ? "total:" + Json.Id(guid) : "total:main";
        var existing = new SpendGroup { Id = Guid.Empty, Name = "Total" };
        TotalRowData? Data()
        {
            var lines = store.KeyLines;
            var group = groupId is { } custom ? store.SpendGroups.FirstOrDefault(g => g.Id == custom)
                : existing with { Members = lines.Where(line => line.Counted).Select(line => line.Ref).ToSeq() };
            if (group is null) return null;
            var sources = store.SpendSources;
            var total = groupId is null ? SpendTotals.Main(lines, sources) : SpendTotals.Group(group, lines, sources);
            var (breakdown, hidden, hiddenMonth) = state.OpenKeys.Contains(id)
                ? SpendTotals.Breakdown(group, lines) : (Seq<KeyLine>.Empty, 0, 0d);
            var stale = (store.OpenRouterState as OpenRouterState.Stale)?.Snapshot.FetchedAt;
            var anthropicStale = (store.AnthropicSpend as AnthropicSpendState.Failed)?.Last?.FetchedAt;
            if (stale is null || anthropicStale < stale) stale = anthropicStale;
            return new(group, total, KeyWords.PartialWords(total, stale), breakdown, hidden, hiddenMonth);
        }

        return KeyDetails.Card(store, state, id, Data, (value, open, animate, radius) =>
        {
            var total = value.Total;
            var empty = value.Group.Members.Count == 0 && !total.IsWaiting;
            var name = Name(value.Group.Name, PDFont.BodyStrong, 96);
            var amount = empty ? Text("No keys", PDFont.Small, PDColor.SecondaryInk) :
                Amount(KeyWords.SpendAmounts(total.Today, total.Week, total.Month), total.IsWaiting);
            var right = H(6, total.IsPartial && !total.IsWaiting && !empty ? ProblemIcon() : null, amount);
            var header = V(3, Fill(name, right: right.Margin(6)),
                !empty && !total.IsWaiting && value.Partial is { } partial ? KeyDetails.Note(partial, wrap: false) : null)
                .Margin(0, 4, 0, 4);
            var menu = groupId is { } custom ? PDMenu.Make(
            [
                new("Show When Collapsed", async () => await store.SetShowsWhenCollapsed(!value.Group.ShowsWhenCollapsed, custom),
                    On: value.Group.ShowsWhenCollapsed),
            ]) : null;
            if (menu is not null && menu.Items[0] is MenuItem toggle) toggle.IsCheckable = true;
            return KeyDetails.CardBody(store, state, id, radius, open && !empty && !total.IsWaiting, animate,
                !empty && !total.IsWaiting, value.Group.Name, KeyWords.TotalSpoken(total, empty), header,
                () => TotalBreakdown(value), menu);
        });
    }

    private static UIElement TotalBreakdown(TotalRowData value)
    {
        const int listed = 8;
        var rows = V(3, KeyDetails.Note("This month by key"));
        UIElement Row(string name, string amount, string? provider = null)
        {
            var label = Name(name, PDFont.Small, double.PositiveInfinity);
            FrameworkElement words = label;
            if (provider is not null)
            {
                var labelAndProvider = Fill(label, right: Text(provider, PDFont.Small, PDColor.SecondaryInk).Margin(6));
                labelAndProvider.HorizontalAlignment = HorizontalAlignment.Left;
                words = labelAndProvider;
            }
            return Fill(words, right: Amount(amount).Margin(8)).Named(
                provider is null ? $"{name}, {amount}" : $"{name}, {provider}, {amount}");
        }

        foreach (var line in value.Breakdown.Take(listed))
            rows.Children.Add(Row(line.Name, line.Month is { } usd ? OpenRouter.FormatUsd(usd) : "—",
                line.Ref.Provider == KeyProvider.OpenRouter ? "OpenRouter" : "Anthropic"));
        if (value.Breakdown.Count > listed)
            rows.Children.Add(Row($"{value.Breakdown.Count - listed} more",
                OpenRouter.FormatUsd(value.Breakdown.Skip(listed).Sum(line => line.Month ?? 0))));
        if (value.Hidden > 0)
            rows.Children.Add(Row(KeyWords.KeyCount(value.Hidden, "hidden key"), OpenRouter.FormatUsd(value.HiddenMonth)));
        foreach (var note in KeyWords.BreakdownNotes(value.Total)) rows.Children.Add(KeyDetails.Note(note).Margin(0, 2));
        return rows;
    }
}
