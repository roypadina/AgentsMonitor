using AgentsMonitor.App;
using PadinaDesign;

namespace AgentsMonitor.Tests;

public sealed class BasicPictures
{
    [Theory]
    [InlineData("settings-alerts", "Alerts", 900)]
    [InlineData("settings-alert-style", "Alert Style", 660)]
    [InlineData("settings-appearance-top", "Appearance", 660)]
    [InlineData("settings-appearance-scrolled", "Appearance", 660, true)]
    [InlineData("settings-appearance-whole", "Appearance", 2500)]
    [InlineData("settings-general", "General", 900)]
    [InlineData("settings-about", "About", 660)]
    public Task Settings(string name, string page, double height, bool bottom = false) => WpfHost.Run(() =>
    {
        using var scene = Scenes.Load("set-general");
        var pages = SettingsWindow.Pages(scene.Store, scene.Shell);
        WpfHost.Save(name, () => new PDSettings(pages.Select(p => p.Title != page || !bottom ? p : p with
        {
            Content = () =>
            {
                var pane = Assert.IsType<PDPane>(p.Content());
                pane.Loaded += (_, _) => pane.ScrollToBottom();
                return pane;
            }
        }).ToArray(), page), 780, height);
    });
}
