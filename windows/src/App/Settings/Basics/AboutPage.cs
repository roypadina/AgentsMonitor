using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class AboutPage
{
    private static readonly Uri Source = new("https://github.com/roypadina/AgentsMonitor");

    public static UIElement Build(AppStore store, Shell shell)
    {
        var assembly = typeof(AboutPage).Assembly;
        var version = assembly.GetName().Version?.ToString(3);
        var author = assembly.GetCustomAttribute<AssemblyCompanyAttribute>()?.Company;
        var icon = new Border
        {
            Background = new ImageBrush(PDLook.AppIcon) { Stretch = Stretch.Uniform },
            Width = 64,
            Height = 64
        };
        var description = Text("I'm a software engineer from Israel who builds small, focused tools to fix the little annoyances in my own day — then shares them free and open source.",
            PDFont.Body, wrap: true);
        description.TextAlignment = TextAlignment.Center;
        description.MaxWidth = 390;
        var links = new PDFlow(8,
            new PDButton("GitHub", () => shell.OpenAddress(Source), "Open the source code in the browser"),
            new PDButton("Report a Bug", shell.ReportBug, "Open the issues page on GitHub"),
            new PDButton("MIT", () => shell.OpenAddress(new Uri(Source.AbsoluteUri + "/blob/main/LICENSE")), "Read the licence on GitHub"))
        {
            HorizontalAlignment = HorizontalAlignment.Center
        };
        var content = V(10, icon,
            Center(Text("Agents Monitor", PDFont.Sentence)),
            Center(Text($"Version {version}", PDFont.Meta, PDColor.SecondaryInk)),
            Center(Text($"Made by {author}", PDFont.Title)),
            Center(description), links);
        return new PDPane(new PDGroup("", new PDBlock(content.Margin(0, 15, 0, 14))));
    }

    private static TextBlock Center(TextBlock words)
    {
        words.TextAlignment = TextAlignment.Center;
        return words;
    }
}
