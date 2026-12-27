using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class ProviderBadge
{
    private static readonly Geometry Claude = Geometry.Parse("M6,0.8 V11.2 M1.5,3.4 L10.5,8.6 M1.5,8.6 L10.5,3.4");
    private static readonly Geometry Codex = Geometry.Parse("M4.3,1.5 H3.7 Q2.7,1.5 2.7,2.8 V4.3 Q2.7,6 1.2,6 Q2.7,6 2.7,7.7 V9.2 Q2.7,10.5 3.7,10.5 H4.3 M7.7,1.5 H8.3 Q9.3,1.5 9.3,2.8 V4.3 Q9.3,6 10.8,6 Q9.3,6 9.3,7.7 V9.2 Q9.3,10.5 8.3,10.5 H7.7");
    private static readonly Geometry Gemini = Geometry.Parse("M6,0 C6.7,3.7 8.3,5.3 12,6 C8.3,6.7 6.7,8.3 6,12 C5.3,8.3 3.7,6.7 0,6 C3.7,5.3 5.3,3.7 6,0 Z");

    /// <summary>The provider's own colour, the same in light and dark; a contrast theme's text colour instead.</summary>
    public static T Tinted<T>(T element, DependencyProperty property, Provider provider) where T : FrameworkElement
    {
        var rgb = provider.Tint();
        var brush = new SolidColorBrush(Color.FromRgb((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb));
        brush.Freeze();
        AccountRows.FollowTheme(element, () =>
        {
            if (PDLook.HighContrast) element.SetResourceReference(property, PDColor.Ink);
            else element.SetValue(property, brush);
        });
        return element;
    }

    public static FrameworkElement Glyph(Provider provider, bool colored)
    {
        T Paint<T>(T element, DependencyProperty property) where T : FrameworkElement =>
            colored ? Tinted(element, property, provider) : element.Color(property, PDColor.SecondaryInk);
        if (provider == Provider.OpenRouter) return Paint(Icon("\uEA3C", 12, PDColor.SecondaryInk), TextBlock.ForegroundProperty);  // as in the sidebar of Settings

        var path = Paint(new Path
        {
            Data = provider switch { Provider.Claude => Claude, Provider.Codex => Codex, _ => Gemini },
            StrokeThickness = 1.6,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            StrokeLineJoin = PenLineJoin.Round
        }, provider == Provider.Gemini ? Shape.FillProperty : Shape.StrokeProperty);
        return new Canvas { Width = 12, Height = 12, VerticalAlignment = VerticalAlignment.Center, Children = { path } }
            .Named(provider.DisplayName());
    }
}
