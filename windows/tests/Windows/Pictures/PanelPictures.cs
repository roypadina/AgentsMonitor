using System.IO;
using System.Text.Json;
using AgentsMonitor.App;

namespace AgentsMonitor.Tests;

public sealed class PanelPictures
{
    public static TheoryData<string, string, bool, bool> Pictures()
    {
        using var file = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "vectors", "scenes.json")));
        var cases = new TheoryData<string, string, bool, bool>();
        foreach (var picture in file.RootElement.GetProperty("pictures").EnumerateArray())
        {
            var name = picture.GetProperty("name").GetString()!;
            if (!name.StartsWith("panel-", StringComparison.Ordinal) || name == "panel-totals" ||
                name.StartsWith("panel-key-", StringComparison.Ordinal) || name.StartsWith("panel-keys-", StringComparison.Ordinal))
                continue;
            var scrolls = picture.TryGetProperty("scrolls", out var value) && value.GetBoolean();
            cases.Add(name, picture.GetProperty("scene").GetString()!, picture.GetProperty("view").GetString() == "more", scrolls);
        }
        return cases;
    }

    [Theory, MemberData(nameof(Pictures))]
    public Task SavesPanel(string name, string scene, bool more, bool scrolls) => WpfHost.Run(() =>
    {
        using var s = Scenes.Load(scene);
        if (more) s.State.Page = PanelPage.More;
        WpfHost.Save(name, () => new PanelView(s.Store, s.Shell, s.State, capped: scrolls), s.Store.Settings.Look.PopoverWidth);
    });
}
