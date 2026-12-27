using System.Globalization;
using System.Windows;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class HistoryViews
{
    private const double Inset = AccountRows.Inset;
    private sealed record Series(string Label, string Tag, int Percent, Heat Heat, Seq<(DateTimeOffset Date, int? Value)> Points);
    private sealed record HistoryData(DateTimeOffset Since, TimeSpan Span, string Spoken, Seq<Series> Lines);

    public static FrameworkElement Build(AppStore store, Shell shell, PanelState state, Look look,
        Func<UsageSnapshot?> snapshot, Func<Seq<UsageSample>> samples)
    {
        var picker = new Live<GraphSpan>(store, () => state.Span, span => new NeutralSegments<GraphSpan>("History span",
            [(GraphSpan.Day, "Day"), (GraphSpan.Week, "Week"), (GraphSpan.Month, "Month")], span, value => state.Span = value), state);
        var title = Fill(AccountRows.SectionTitle("History"), right: picker);
        title.MinHeight = AccountRows.RowHeight;

        var animate = true;
        var chart = new Live<HistoryData>(store, () =>
        {
            var span = state.Span.Seconds();
            var history = samples();
            var since = shell.Clock.GetUtcNow() - span;
            var lines = (snapshot()?.Limits ?? []).Select(l =>
                new Series(l.Label, l.ShortTag, l.Percent, Words.HeatFor(l.Percent, look, l.Severity),
                    history.Where(s => s.Date >= since).Select(s =>
                        (s.Date, s.Percents.TryGetValue(l.Label, out var percent) ? (int?)percent : null)).ToSeq()));
            return new(since, span, state.Span.Spoken(), lines.ToSeq());
        }, data =>
        {
            var tagWidth = data.Lines.Any(l => l.Tag.Length > 3) ? 32 : 18;
            var rows = V(0, [.. data.Lines.Select((l, i) => GraphRow(l, data, tagWidth, animate ? i : null))]);
            animate = false;
            return rows;
        }, state);
        return V(2, title, chart).Margin(Inset, 0, Inset);
    }

    private static FrameworkElement GraphRow(Series line, HistoryData data, int tagWidth, int? index)
    {
        var ink = line.Heat == Heat.Calm ? PDColor.SecondaryInk : AccountRows.Ink(line.Heat);
        var graph = Sparkline(line.Points, data.Since, data.Span, ink, index);
        var label = Text(line.Tag, PDFont.Small, PDColor.SecondaryInk).Margin(0, 0, 8);
        label.Width = tagWidth;
        var value = Text(line.Percent + "%", PDFont.SmallStrong, AccountRows.Ink(line.Heat)).Margin(8);
        value.Width = 38;
        value.TextAlignment = TextAlignment.Right;
        var row = Fill(graph, left: label, right: value);
        row.MinHeight = AccountRows.RowHeight + 2;
        return new ChartLabel(row, $"{line.Label}, {data.Spoken}, now {line.Percent}%");
    }

    private static Grid Sparkline(Seq<(DateTimeOffset Date, int? Value)> points, DateTimeOffset since, TimeSpan span,
        string ink, int? index)
    {
        var line = new Path { StrokeThickness = 1.4, StrokeLineJoin = PenLineJoin.Round }.Color(Shape.StrokeProperty, ink);
        var area = new Path { Opacity = 0.07 }.Color(Shape.FillProperty, PDColor.Ink);
        var paths = new Grid { Children = { area, line } };
        var chart = new Grid { Height = 22, VerticalAlignment = VerticalAlignment.Center, ClipToBounds = true, Children = { paths } };
        if (points.Count(p => p.Value is not null) < 2) chart.Children.Add(Collecting());
        var reveal = new ScaleTransform(1, 1);
        var clip = new RectangleGeometry { Transform = reveal };
        paths.Clip = clip;

        var runs = Runs(points).Select(run => Words.Thin(run, 150)).ToArray();
        chart.SizeChanged += (_, _) =>
        {
            var width = chart.ActualWidth;
            var height = chart.ActualHeight;
            clip.Rect = new Rect(0, 0, width, height);
            Point Position((DateTimeOffset Date, int Value) p) => new(
                Math.Clamp((p.Date - since) / span, 0, 1) * width,
                1 + (1 - Math.Clamp(p.Value / 100d, 0, 1)) * (height - 2));
            var stroke = new StreamGeometry();
            var fill = new StreamGeometry();
            using (var outline = stroke.Open())
            using (var under = fill.Open())
            {
                foreach (var run in runs)
                {
                    if (run.Count < 2) continue;
                    var locations = run.Select(Position).ToArray();
                    outline.BeginFigure(locations[0], isFilled: false, isClosed: false);
                    outline.PolyLineTo(locations[1..], isStroked: true, isSmoothJoin: true);
                    under.BeginFigure(new Point(locations[0].X, height), isFilled: true, isClosed: true);
                    under.PolyLineTo(locations, isStroked: false, isSmoothJoin: false);
                    under.LineTo(new Point(locations[^1].X, height), isStroked: false, isSmoothJoin: false);
                }
            }
            line.Data = stroke;
            area.Data = fill;
        };
        if (index is { } i)
            chart.Loaded += (_, _) =>
            {
                if (PDLook.Motion)
                    reveal.BeginAnimation(ScaleTransform.ScaleXProperty, AccountRows.Reveal(TimeSpan.FromSeconds(0.12 + i * 0.04), 0.22));
            };
        return chart;
    }

    private static IEnumerable<List<(DateTimeOffset Date, int Value)>> Runs(Seq<(DateTimeOffset Date, int? Value)> points)
    {
        var run = new List<(DateTimeOffset, int)>();
        foreach (var (date, value) in points)
        {
            if (value is { } present) run.Add((date, present));
            else if (run.Count > 0)
            {
                yield return run;
                run = [];
            }
        }
        if (run.Count > 0) yield return run;
    }

    private sealed record SpendData(SpendInfo? Spend, bool Month, bool Collecting, Seq<(string Label, long Minor)> Bars);

    public static FrameworkElement Spend(AppStore store, Shell shell, PanelState state,
        Func<Seq<UsageSample>> samples, Func<SpendInfo?> spend)
    {
        var grow = true;
        var previousMonth = state.ExtraMonth;
        return new Live<SpendData>(store, () =>
        {
            var month = state.ExtraMonth;
            var history = samples();
            var now = shell.Clock.GetUtcNow();
            var culture = CultureInfo.CurrentCulture;
            var today = DateOnly.FromDateTime(now.ToLocalTime().DateTime);
            var bars = month
                ? Burn.ExtraUsagePerMonth(history, TimeZoneInfo.Local).Select(p => (p.Month.ToString("MMM yyyy", culture), p.Minor))
                : Burn.ExtraUsagePerDay(history, 30, now, TimeZoneInfo.Local).Select((minor, i) => (KeyDetails.ShortDate(today.AddDays(i - 29).ToDateTime(default)), minor));
            return new(spend(), month, history.Where(s => s.Spend is not null).Take(2).Count() < 2, bars.ToSeq());
        }, s =>
        {
            var chart = SpendChart(s, grow || previousMonth != s.Month);
            (grow, previousMonth) = (false, s.Month);
            return chart;
        }, state);
    }

    private static Grid SpendChart(SpendData data, bool grow)
    {
        var bars = new Grid();
        var max = Math.Max(1, data.Bars.Select(b => b.Minor).DefaultIfEmpty().Max());
        var baseline = Hairline().Color(Border.BackgroundProperty, PDColor.ControlEdge);
        baseline.VerticalAlignment = VerticalAlignment.Bottom;
        baseline.IsHitTestVisible = false;
        AccountRows.FollowTheme(baseline, () => baseline.Opacity = PDLook.HighContrast ? 1 : 0.45);
        var grid = new Grid { Height = 44, Children = { bars, baseline } };
        for (var i = 0; i < data.Bars.Count; i++)
        {
            var (date, minor) = data.Bars[i];
            var last = i == data.Bars.Count - 1;
            var value = data.Spend?.Format(minor) ?? "";
            var bar = new Border
            {
                Height = 43 * ((double)minor / max), VerticalAlignment = VerticalAlignment.Bottom,
                CornerRadius = new CornerRadius(1.5, 1.5, 0, 0), Opacity = PDLook.HighContrast ? 1 : last ? 0.85 : 0.26
            }.Color(Border.BackgroundProperty, last ? PDColor.Ink : PDColor.SecondaryInk);
            var cell = new Grid
            {
                ColumnDefinitions =
                {
                    new() { Width = new GridLength(1, GridUnitType.Star) },
                    new() { Width = new GridLength(3, GridUnitType.Star) },
                    new() { Width = new GridLength(1, GridUnitType.Star) }
                },
                Children = { bar }
            };
            var when = last ? (data.Month ? "This month" : "Today") : date;
            var label = new ChartLabel(cell, when + ", " + value) { Background = Brushes.Transparent };
            label.Tip(date + " · " + value);
            Grid.SetColumn(bar, 1);
            Grid.SetColumn(label, i);
            bars.ColumnDefinitions.Add(new ColumnDefinition());
            bars.Children.Add(label);

            if (grow && minor > 0)
            {
                bar.RenderTransformOrigin = new Point(0.5, 1);
                var scale = new ScaleTransform(1, 1);
                bar.RenderTransform = scale;
                bar.Loaded += (_, _) =>
                {
                    if (PDLook.Motion)
                        scale.BeginAnimation(ScaleTransform.ScaleYProperty, AccountRows.Reveal(TimeSpan.FromSeconds(0.18), 0.22));
                };
            }
        }
        if (data.Collecting) grid.Children.Add(Collecting());
        return grid;
    }

    private sealed class ChartLabel : Border
    {
        public ChartLabel(UIElement child, string name)
        {
            Child = child;
            this.Named(name);
        }

        protected override AutomationPeer OnCreateAutomationPeer() => new ChartLabelPeer(this);

        private sealed class ChartLabelPeer(ChartLabel label) : FrameworkElementAutomationPeer(label)
        {
            protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Text;
            protected override string GetClassNameCore() => nameof(ChartLabel);
            protected override List<AutomationPeer>? GetChildrenCore() => null;
        }
    }

    private static TextBlock Collecting()
    {
        var text = Text("collecting data…", PDFont.Small, PDColor.SecondaryInk);
        text.HorizontalAlignment = HorizontalAlignment.Center;
        text.IsHitTestVisible = false;
        return text;
    }
}
