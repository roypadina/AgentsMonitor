using AgentsMonitor.App;
using PadinaDesign;

namespace AgentsMonitor.Tests;

public sealed class KeySettingsPictures
{
    [Theory]
    [InlineData("settings-openrouter", "set-openrouter", "OpenRouter", 900)]
    [InlineData("settings-openrouter-empty", "set-openrouter-empty", "OpenRouter", 660)]
    [InlineData("settings-anthropic", "set-anthropic", "Anthropic API", 660)]
    [InlineData("settings-anthropic-off", "set-anthropic-off", "Anthropic API", 660)]
    [InlineData("settings-api-keys", "set-keys", "API Keys", 760)]
    public Task Settings(string name, string scene, string page, double height) => WpfHost.Run(() =>
    {
        using var s = Scenes.Load(scene);
        WpfHost.Save(name, () => new PDSettings(SettingsWindow.Pages(s.Store, s.Shell), page), 780, height);
    });

    [Fact]
    public Task Sheets() => WpfHost.Run(() =>
    {
        using var s = Scenes.Load("sheets");
        WpfHost.Save("sheet-add-key", () => OpenRouterPage.AddKeySheet(s.Store, Close), OpenRouterPage.AddWidth);
        WpfHost.Save("sheet-rule-spend", () => SpendRuleSheet.Build(s.Store,
            new SpendRule { Window = SpendWindow.UtcWeek, Threshold = 20 }, true, Close), SpendRuleSheet.Width);
        var rule = s.Store.SpendRules.Single(r => r.Id == Guid.Parse("00000000-0000-4000-8000-000000000203"));
        WpfHost.Save("sheet-rule-cap", () => SpendRuleSheet.Build(s.Store, rule, false, Close), SpendRuleSheet.Width);
        var total = s.Store.SpendGroups.Single(g => g.Id == Guid.Parse("00000000-0000-4000-8000-000000000102"));
        WpfHost.Save("sheet-total", () => TotalEditSheet.Build(s.Store, total, Close), TotalEditSheet.Width);
    });

    private static void Close() { }
}
