using System.Windows;
using System.Windows.Controls;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal sealed record PopupContent(string Title, string Meta, string Word, string Glyph, PDRole Role, PopupGauge? Gauge)
{
    public string NoticeText => Gauge?.Note is { } note ? $"{Meta} · {note}" : Meta;
    public string AccessibilityLabel => Gauge?.Note is { } note ? $"{Word}: {Title}, {Meta}, {note}" : $"{Word}: {Title}, {Meta}";
    public PDPill Pill() => new(Word, Glyph, Role, filled: true);
}

internal sealed record PopupGauge(double Fraction, string Value, string Unit, double? Tick, string? TickLabel,
    string End, string? Note, string NoteGlyph)
{
    public bool ShowEnd => (Tick ?? 0) < 0.85;
    public string ShortValue => Unit == "%" ? Value + Unit : Value;
}

internal static class PopupStyles
{
    public const double NoticeWidth = 420;

    public static PDPopupLook Look(PopupStyle style) => style switch
    {
        PopupStyle.Meter => PDPopupLook.Island,
        PopupStyle.Hairline => PDPopupLook.Hairline,
        PopupStyle.Capsule => PDPopupLook.Capsule,
        PopupStyle.Island => PDPopupLook.Island,
        _ => throw new ArgumentOutOfRangeException(nameof(style)),
    };

    public static PDPopupContent Single(Alert alert, PopupStyle chosen, DateTimeOffset now)
    {
        var content = alert.Popup(now);
        var style = alert.Style(chosen);
        return new(new PDSign(content.Role, content.Glyph, 44), content.Title)
        {
            Look = Look(style),
            Role = content.Role,
            Pill = content.Pill(),
            Text = content.NoticeText,
            Body = style == PopupStyle.Meter ? Meter(content.Title, content.Gauge!, content.Role) : null,
            Clicked = () => { },
        };
    }

    public static PDPopupGroupRow Row(Alert alert, DateTimeOffset now, bool expanded, Action? closed = null)
    {
        var content = alert.Popup(now);
        var gauge = content.Gauge;
        return new(content.Pill(), content.Title, gauge is null ? content.Meta : "", expanded || alert.Case == AlertCase.Critical)
        {
            // Without a gauge the whole line is the title's; what happened shows when the row opens.
            Side = gauge is null ? new Border() : H(8, Bar(gauge, content.Role, scale: false), Text(gauge.ShortValue, PDFont.BodyStrong)),
            OpenSide = gauge is null ? null : Text(gauge.ShortValue, PDFont.BodyStrong),
            Body = gauge is null ? null : Details(gauge, content.Role),
            Closed = closed,
        };
    }

    /// <summary>The Mac's words for a block of alerts.</summary>
    public static readonly PDPopupGroup.Words BlockWords = new("Dismiss All", "Close every alert here", "Dismiss {0}");

    public static PDPill Count(int count, AlertCase level) =>
        new(count == 1 ? "1 alert" : $"{count} alerts", level.Glyph(), level.Role(), filled: true);

    private static FrameworkElement Meter(string title, PopupGauge gauge, PDRole role)
    {
        // One text, so that the big number, its unit and the title share a line at the bottom.
        var value = new TextBlock { VerticalAlignment = VerticalAlignment.Bottom };
        foreach (var (words, font, ink) in new[] { (gauge.Value, PDFont.Page with { Size = 26, Weight = FontWeights.Heavy }, PDColor.Ink), (gauge.Unit, PDFont.Meta, PDColor.SecondaryInk) })
        {
            var run = new System.Windows.Documents.Run(words) { FontFamily = font.Family, FontSize = font.Size, FontWeight = font.Weight };
            run.SetResourceReference(System.Windows.Documents.TextElement.ForegroundProperty, ink);
            value.Inlines.Add(run);
        }
        var name = Said(title, PDFont.Headline);
        name.VerticalAlignment = VerticalAlignment.Bottom;
        return V(5, Fill(name.Margin(0, 0, 8, 3), right: value), Details(gauge, role));
    }

    private static FrameworkElement Details(PopupGauge gauge, PDRole role) =>
        V(7, Bar(gauge, role, scale: true),
            gauge.Note is { } note ? H(6, Icon(gauge.NoteGlyph, PDFont.Meta.Size, PDColor.SecondaryInk),
                Said(note, PDFont.Meta, PDColor.SecondaryInk)) : null);

    private static FrameworkElement Bar(PopupGauge gauge, PDRole role, bool scale)
    {
        var height = gauge.Tick is null ? scale ? 9 : 7 : scale ? 15 : 11;
        var track = new Grid { Height = height };
        track.Children.Add(new PDCapsule { Height = height }
            .Color(Border.BackgroundProperty, PDColor.Track));
        var fraction = Math.Clamp(gauge.Fraction, 0, 1);
        var fill = new Grid { Height = height };
        fill.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(fraction, GridUnitType.Star) });
        fill.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1 - fraction, GridUnitType.Star) });
        if (fraction > 0)
            fill.Children.Add(new PDCapsule().Color(Border.BackgroundProperty, PDColor.RoleCircle(role)));
        track.Children.Add(fill);
        track.Children.Add(new PDCapsule { Height = height, BorderThickness = new Thickness(1) }
            .Color(Border.BorderBrushProperty, PDColor.Stroke));

        if (gauge.Tick is { } tick)
        {
            var mark = new Border { Width = 2, Height = track.Height, SnapsToDevicePixels = true }
                .Color(Border.BackgroundProperty, PDColor.Ink);
            track.Children.Add(AtFraction(mark, tick));
        }
        if (!scale)
        {
            track.Width = 44;
            track.VerticalAlignment = VerticalAlignment.Center;
            return track;
        }

        var labels = new Grid();
        labels.Children.Add(Text("0", PDFont.Small, PDColor.SecondaryInk));
        if (gauge.ShowEnd)
            labels.Children.Add(new Border { HorizontalAlignment = HorizontalAlignment.Right, Child = Text(gauge.End, PDFont.Small, PDColor.SecondaryInk) });
        if (gauge.Tick is { } position && gauge.TickLabel is { } label)
            labels.Children.Add(AtFraction(Text(label, PDFont.Small, PDColor.SecondaryInk), position));
        return V(3, track, labels);
    }

    private static Canvas AtFraction(FrameworkElement mark, double fraction)
    {
        var canvas = new Canvas { IsHitTestVisible = false };
        canvas.Children.Add(mark);
        canvas.SizeChanged += (_, e) => Canvas.SetLeft(mark,
            Math.Clamp(e.NewSize.Width * fraction - mark.DesiredSize.Width / 2, 0, Math.Max(0, e.NewSize.Width - mark.DesiredSize.Width)));
        return canvas;
    }
}
