using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class BasicSettings
{
    public static void Save(AppStore store, Settings settings)
    {
        store.Settings = settings;
        _ = store.Save();
    }

    public static PDGroup WithCaption(PDGroup group, string caption, int lines = 2)
    {
        if (group.Title.Length > 0) ((FrameworkElement)group.Children[0]).Margin(4, 0, 4, 1);
        group.Children.Insert(group.Children.Count - 1, Caption(caption, lines: lines).Margin(4, 0, 4, 7));
        return group;
    }

    // not in the library yet
    public static FrameworkElement Caption(string caption, PDFont? font = null, int lines = 2)
    {
        font ??= PDFont.Caption;
        var words = Said(caption, font, PDColor.SecondaryInk, lines: lines).Named(caption);
        var full = Said(caption, font, PDColor.SecondaryInk, wrap: true);
        full.LineHeight = words.LineHeight;
        full.LineStackingStrategy = words.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
        var foldedHeight = words.MaxHeight;
        var open = false;
        var linkText = Text("More", font with { Weight = PDFont.SmallStrong.Weight }, PDColor.Accent);
        linkText.LineHeight = words.LineHeight;
        linkText.LineStackingStrategy = words.LineStackingStrategy;
        var more = TextLink("More", () => { }, "Show all of it", font);
        more.Content = linkText;
        more.VerticalAlignment = VerticalAlignment.Bottom;
        more.Padding = new Thickness(6, 0, 0, 0);
        more.Visibility = Visibility.Collapsed;
        var row = Fill(words, right: more);
        more.Click += (_, _) =>
        {
            open = !open;
            words.MaxHeight = open ? double.PositiveInfinity : foldedHeight;
            linkText.Text = open ? "Less" : "More";
            var tip = open ? "Fold these words" : "Show all of it";
            more.Tip(tip).Named(linkText.Text, tip);
            ShowLink();
        };
        row.SizeChanged += (_, _) => ShowLink();
        return row;

        void ShowLink()
        {
            full.Measure(new Size(row.ActualWidth, double.PositiveInfinity));
            more.Visibility = open || full.DesiredSize.Height > foldedHeight
                ? Visibility.Visible : Visibility.Collapsed;
        }
    }

    /// <summary>The number with + over − beside it, as the Mac's.</summary>
    public static PDStepper Stacked(PDStepper stepper)
    {
        var control = (Border)stepper.Children[^1];
        var parts = (PDStack)control.Child;
        var less = (PDButton)parts.Children[0];
        var amount = (TextBlock)parts.Children[1];
        var more = (PDButton)parts.Children[2];
        parts.Children.Clear();
        amount.MinWidth = 0;
        (more.Width, more.Height, less.Width, less.Height) = (24, 18, 24, 18);
        control.Child = H(6, amount, V(0, more, less));
        return stepper;
    }

    public static PDButton TextLink(string words, Action click, string tip, PDFont font, string ink = PDColor.Accent) =>
        new PDButton(words, click, tip, PDButtonKind.Plain)
        {
            FontFamily = font.Family,
            FontSize = font.Size,
            FontWeight = PDFont.SmallStrong.Weight,
            HorizontalAlignment = HorizontalAlignment.Left,
            Padding = new Thickness(0),
        }.Color(Control.ForegroundProperty, ink);

    public static Color MediaColor(uint rgb) => System.Windows.Media.Color.FromRgb((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb);

    public static uint ThemeRgb(string key)
    {
        var colour = ((SolidColorBrush)Application.Current.FindResource(key)).Color;
        return (uint)(colour.R << 16 | colour.G << 8 | colour.B);
    }

    public static void OnTheme(FrameworkElement element, Action refresh)
    {
        element.Loaded += (_, _) =>
        {
            PDLook.Changed -= refresh;
            PDLook.Changed += refresh;
            refresh();
        };
        element.Unloaded += (_, _) => PDLook.Changed -= refresh;
    }

    public static void OnActivation(FrameworkElement page, Action refresh)
    {
        Window? window = null;
        void Activated(object? sender, EventArgs e) => refresh();
        page.Loaded += (_, _) =>
        {
            if (PDLook.Still) return;
            if (window is null && Window.GetWindow(page) is { } owner)
            {
                window = owner;
                window.Activated += Activated;
            }
            refresh();
        };
        page.Unloaded += (_, _) =>
        {
            if (window is not null) window.Activated -= Activated;
            window = null;
        };
    }
}
