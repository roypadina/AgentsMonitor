using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using AgentsMonitor.App;
using PadinaDesign;

namespace AgentsMonitor.Tests;

public sealed class PopupPictures
{
    private static readonly Lazy<JsonElement[]> Recipes = new(() =>
    {
        using var file = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "vectors", "scenes.json")));
        return file.RootElement.GetProperty("pictures").EnumerateArray()
            .Where(p => p.GetProperty("name").GetString()!.StartsWith("popup-", StringComparison.Ordinal))
            .Select(p => p.Clone()).ToArray();
    });

    public static TheoryData<string> Names
    {
        get
        {
            var names = new TheoryData<string>();
            foreach (var picture in Recipes.Value) names.Add(picture.GetProperty("name").GetString()!);
            return names;
        }
    }

    [Theory]
    [MemberData(nameof(Names))]
    public Task Popup(string name) => WpfHost.Run(() =>
    {
        using var scene = Scenes.Load("main");
        var now = scene.Shell.Clock.GetUtcNow();
        var picture = Recipes.Value.Single(p => p.GetProperty("name").GetString() == name);
        var alerts = picture.GetProperty("alerts").EnumerateArray().Select(e => e.GetString()!).ToArray();
        var hasOpen = picture.TryGetProperty("open", out var open);
        if (picture.GetProperty("view").GetString() == "group")
        {
            var expanded = hasOpen ? open.EnumerateArray().First().GetString() : null;
            var entries = alerts.Reverse().Select(id => (Id: id, Alert: Scenes.Alert(id))).ToArray();
            var level = entries.Any(e => e.Alert.Case == AlertCase.Critical) ? AlertCase.Critical : AlertCase.Warning;
            WpfHost.Save(name, () => new Border
            {
                Padding = new Thickness(16),
                Child = PDPopupGroup.MakeContent("", entries.Select(e => PopupStyles.Row(e.Alert, now, e.Id == expanded)),
                    count => PopupStyles.Count(count, level), PopupStyles.BlockWords),
            }, PopupStyles.NoticeWidth + 32);
            return;
        }

        var alert = Scenes.Alert(alerts[0]);
        var style = AgentsMonitor.Names.Parse<PopupStyle>(picture.GetProperty("style").GetString()!)!.Value;
        if (style == PopupStyle.Meter)
            WpfHost.Save(name, () => PDPopup.MakeContent(PopupStyles.Single(alert, style, now)), PopupStyles.NoticeWidth);
        else
            WpfHost.Save(name, () => new Border
            {
                Padding = new Thickness(24, 0, 24, 0), VerticalAlignment = VerticalAlignment.Top,
                Child = PDPopup.MakeContent(PopupStyles.Single(alert, style, now), expanded: hasOpen),
            }, PopupStyles.NoticeWidth + 48, style == PopupStyle.Capsule ? 359 : 369);
    });
}
