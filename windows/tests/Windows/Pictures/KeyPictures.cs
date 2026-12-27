using AgentsMonitor.App;

namespace AgentsMonitor.Tests;

public sealed class KeyPictures
{
    [Theory]
    [InlineData("panel-keys-open", "keys-open")]
    [InlineData("panel-key-openrouter", "key-openrouter")]
    [InlineData("panel-key-anthropic", "key-anthropic")]
    [InlineData("panel-totals", "totals")]
    [InlineData("panel-keys-calendar", "keys-calendar")]
    public Task Panel(string name, string sceneName) => WpfHost.Run(() =>
    {
        using var scene = Scenes.Load(sceneName);
        WpfHost.Save(name, () => new PanelView(scene.Store, scene.Shell, scene.State, capped: false),
            scene.Store.Settings.Look.PopoverWidth);
    });
}
