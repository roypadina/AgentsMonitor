using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using AgentsMonitor.App;
using PadinaDesign;

namespace AgentsMonitor.Tests;

public sealed class ToastStyleTests
{
    [Fact]
    public void MeterFallsBackOnlyWithoutNumbers()
    {
        var warning = Alert(AlertLevel.Warning);
        var critical = Alert(AlertLevel.Critical);
        Assert.Equal(PopupStyle.Capsule, warning.Style(PopupStyle.Meter));
        Assert.Equal(PopupStyle.Hairline, critical.Style(PopupStyle.Meter));
        Assert.Equal(PopupStyle.Island, critical.Style(PopupStyle.Island));
        Assert.Equal(PopupStyle.Meter, (warning with { Gauge = new(85, 80, null) }).Style(PopupStyle.Meter));
        Assert.Equal(PopupStyle.Meter, (critical with { Gauge = new(95, 95, null) }).Style(PopupStyle.Meter));
    }

    [Fact]
    public void DefaultLadderAndStoredStyles()
    {
        var defaults = new Settings();
        foreach (var level in Enum.GetValues<AlertCase>()) Assert.Equal(PopupStyle.Meter, AlertStylePage.Style(defaults, level));
        var stored = Settings.Read(Json.Parse("""{"alertStyles":{"warning":"island","critical":"classic"}}"""))!;
        Assert.Equal(PopupStyle.Island, AlertStylePage.Style(stored, AlertCase.Warning));
        Assert.Equal(PopupStyle.Meter, AlertStylePage.Style(stored, AlertCase.Critical));
        var chosen = defaults with { AlertStyles = new Dictionary<string, string> { { "critical", "island" } } };
        Assert.Equal(PopupStyle.Island, AlertStylePage.Style(Settings.Read(chosen.Write())!, AlertCase.Critical));
    }

    [Fact]
    public void GaugeWordsUseThresholdAndResetOrThePaidUsageNote()
    {
        var now = DateTimeOffset.UnixEpoch;
        var warning = (Alert(AlertLevel.Warning) with { Gauge = new(85, 80, now.AddMinutes(72)) }).Popup(now);
        var percent = Assert.IsType<PopupGauge>(warning.Gauge);
        Assert.Equal((0.85, "85%", 0.8, "80%", "limit"), (percent.Fraction, percent.ShortValue, percent.Tick, percent.TickLabel, percent.End));
        Assert.True(percent.ShowEnd);
        Assert.EndsWith(" · in 1h 12m", percent.Note);
        Assert.Equal(PDGlyph.Clock, percent.NoteGlyph);

        var critical = (Alert(AlertLevel.Critical) with { Gauge = new(97, 95, now.AddHours(59)) }).Popup(now);
        Assert.False(critical.Gauge!.ShowEnd);
        Assert.EndsWith(" · in 2d 11h", critical.NoticeText);

        var paid = (Alert(AlertLevel.Warning) with
        {
            Key = "spendBurst", Gauge = new(26, null, now, "$212.40", "$800.00", "$4.10 just used"),
        }).Popup(now);
        var money = Assert.IsType<PopupGauge>(paid.Gauge);
        Assert.Equal("Paid usage", paid.Word);
        Assert.Equal(("$212.40", " of $800.00", "cap", "$4.10 just used"), (money.ShortValue, money.Unit, money.End, money.Note));
        Assert.Null(money.TickLabel);
        Assert.Equal(AlertStyles.AddedGlyph, money.NoteGlyph);
    }

    [Fact]
    public Task StylesFitTheirPopupsAndTheCapsuleHasTwoHeights() => WpfHost.Run(() =>
    {
        var alert = Alert(AlertLevel.Critical) with { Gauge = new(85, 80, null) };
        var now = DateTimeOffset.UnixEpoch;
        foreach (var (style, look, width) in new[]
        {
            (PopupStyle.Meter, PDPopupLook.Island, PopupStyles.NoticeWidth),
            (PopupStyle.Hairline, PDPopupLook.Hairline, PopupStyles.NoticeWidth),
            (PopupStyle.Capsule, PDPopupLook.Capsule, PopupStyles.NoticeWidth),
            (PopupStyle.Island, PDPopupLook.Island, PopupStyles.NoticeWidth),
        })
        {
            var content = PopupStyles.Single(alert, style, now);
            Assert.Equal(look, content.Look);
            var view = PDPopup.MakeContent(content);
            Assert.InRange(Height(view, width), 1, 160);
            Arrange(view, width);
            Assert.Equal(width, view.ActualWidth);
        }
        var capsule = PDPopup.MakeContent(PopupStyles.Single(alert, PopupStyle.Capsule, now), expanded: true);
        Assert.Equal(112, Height(capsule));
        var compact = PDPopup.MakeContent(PopupStyles.Single(alert, PopupStyle.Capsule, now));
        Assert.Equal(82, Height(compact));
    });

    [Fact]
    public Task BlockShowsFiveRowsNewestFirstAndCountsTheRest() => WpfHost.Run(() =>
    {
        var seven = Enumerable.Range(0, 7).Select(i => Row(i)).Reverse().ToArray();
        var counted = 0;
        var group = PDPopupGroup.MakeContent("", seven, number => PopupStyles.Count(counted = number, AlertCase.Warning), PopupStyles.BlockWords);
        Assert.Equal(7, counted);
        Assert.Equal(["Dismiss Alert 6", "Dismiss Alert 5", "Dismiss Alert 4", "Dismiss Alert 3", "Dismiss Alert 2"], CloseNames(group));
        Assert.Contains(Descendants(group).OfType<TextBlock>(), item => item.Text == "+2 more");
        var five = Group(Enumerable.Range(0, 5).Select(i => Row(i)).ToArray());
        Assert.Equal(26, Height(group) - Height(five));
    });

    [Fact]
    public Task TheAccordionKeepsUrgentRowsIndependent() => WpfHost.Run(() =>
    {
        var group = Group(Row(3, AlertLevel.Critical), Row(2), Row(1));
        var original = Height(group);
        Assert.True(Open(group, 3));
        Assert.False(Open(group, 2));
        Press(Toggle(group, 2));
        Assert.True(Open(group, 3));
        Assert.True(Open(group, 2));
        Assert.True(Height(group) > original);
        Press(Toggle(group, 1));
        Assert.False(Open(group, 2));
        Assert.True(Open(group, 1));
        Press(Toggle(group, 3));
        Assert.False(Open(group, 3));
        Assert.True(Open(group, 1));
        Press(Toggle(group, 1));
        Assert.False(Open(group, 1));
        Assert.True(Height(group) < original);

        var expanded = Group(Row(2, expanded: true), Row(1, expanded: true));
        Assert.True(Open(expanded, 1));
        Assert.True(Open(expanded, 2));
    });

    [Fact]
    public Task RowCloseReportsAndRemovesItsAlert() => WpfHost.Run(() =>
    {
        var closed = new List<int>();
        var rows = Enumerable.Range(0, 6).Select(i => Row(i, closed: () => closed.Add(i))).Reverse().ToArray();
        var group = Group(rows);
        Press(Descendants(group).OfType<PDButton>().Single(b => AutomationProperties.GetName(b) == "Dismiss Alert 5"));
        Assert.Equal([5], closed);
        Assert.DoesNotContain("Dismiss Alert 5", CloseNames(group));
    });

    [Fact]
    public Task TextContrastOnBothEndsOfTheGradientAndOnCards() => WpfHost.Run(() =>
    {
        try
        {
            foreach (var dark in new[] { false, true })
            {
                PDLook.Use(dark);
                foreach (var background in new[] { PDColor.HeroTop, PDColor.HeroBottom, PDColor.Surface })
                    foreach (var foreground in new[] { PDColor.Ink, PDColor.SecondaryInk })
                        Assert.True(PDContrast.Ratio(Rgb(foreground), Rgb(background)) >= 4.5);
            }
        }
        finally { PDLook.Use(false); }

        static uint Rgb(string key)
        {
            var color = ((SolidColorBrush)Application.Current.FindResource(key)).Color;
            return (uint)(color.R << 16 | color.G << 8 | color.B);
        }
    });

    private static Alert Alert(AlertLevel level) => new(Guid.NewGuid(), "Work", "session", "Work — Session", "85% used", level);

    private static PDPopupGroupRow Row(int number, AlertLevel level = AlertLevel.Warning, bool expanded = false, Action? closed = null) =>
        PopupStyles.Row(Alert(level) with { Title = $"Alert {number}", Gauge = new(85, 80, null) },
            DateTimeOffset.UnixEpoch, expanded, closed);

    private static FrameworkElement Group(params PDPopupGroupRow[] rows) =>
        PDPopupGroup.MakeContent("", rows, count => PopupStyles.Count(count, AlertCase.Critical), PopupStyles.BlockWords);

    private static IEnumerable<string> CloseNames(DependencyObject group) =>
        Descendants(group).OfType<PDButton>().Select(AutomationProperties.GetName).Where(name => name.StartsWith("Dismiss Alert ", StringComparison.Ordinal));

    private static bool Open(DependencyObject group, int number) =>
        AutomationProperties.GetName(Toggle(group, number)).StartsWith("Hide details", StringComparison.Ordinal);

    private static PDButton Toggle(DependencyObject group, int number) =>
        Descendants(group).OfType<PDButton>().Single(b =>
            AutomationProperties.GetName(b).Contains($"details for Alert {number}.", StringComparison.Ordinal));

    private static void Press(PDButton button) => button.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Primitives.ButtonBase.ClickEvent));
    private static void Arrange(FrameworkElement view, double width) => view.Arrange(new Rect(0, 0, width, Height(view, width)));

    private static double Height(FrameworkElement view, double width = PopupStyles.NoticeWidth)
    {
        view.Measure(new Size(width, double.PositiveInfinity));
        return view.DesiredSize.Height;
    }

    private static IEnumerable<DependencyObject> Descendants(DependencyObject parent)
    {
        foreach (var child in LogicalTreeHelper.GetChildren(parent).OfType<DependencyObject>())
        {
            yield return child;
            foreach (var descendant in Descendants(child)) yield return descendant;
        }
    }
}
