namespace AgentsMonitor.Tests;

public sealed class SettingsCodableTests
{
    [Fact]
    public void TestOldSettingsBlobDecodesWithoutLosingUserValues()
    {
        const string old = """
            {"pollSeconds":300,"thresholds":{"warning":70,"critical":90},"ntfyServer":"https://ntfy.example",
             "ntfyDefaultTopic":"my-topic","showPercentInMenuBar":false,"toastEnabled":false,"soundEnabled":false}
            """;

        var settings = Settings.Read(Json.Parse(old));
        Assert.NotNull(settings);
        Assert.Equal(300, settings.PollSeconds);
        Assert.Equal(70, settings.Thresholds.Warning);
        Assert.Equal("my-topic", settings.NtfyDefaultTopic);
        Assert.False(settings.SoundEnabled);
        Assert.True(settings.ExtraUsageAlerts);
    }

    [Fact]
    public void TestAlertSwitchesFilterByLevel()
    {
        static Alert Alert(string key, AlertLevel level) => new(Guid.NewGuid(), "a", key, "t", "b", level);

        var settings = new Settings();
        Assert.True(settings.Allows(Alert("five_hour", AlertLevel.Warning)));
        settings = settings with { WarningAlerts = false };
        Assert.False(settings.Allows(Alert("five_hour", AlertLevel.Warning)));
        Assert.True(settings.Allows(Alert("five_hour", AlertLevel.Critical)));
        Assert.True(settings.Allows(Alert("spendBurst", AlertLevel.Warning)));
        settings = settings with { AlertsEnabled = false };
        Assert.False(settings.Allows(Alert("five_hour", AlertLevel.Critical)));
        Assert.False(settings.Allows(Alert("spendBurst", AlertLevel.Warning)));
    }

    [Fact]
    public void TestEmptyObjectDecodesToDefaults()
    {
        var decoded = Settings.Read(Json.Parse("{}"));
        Assert.NotNull(decoded);
        var defaults = new Settings();
        Assert.Equal(defaults.AlertStyles, decoded.AlertStyles);
        Assert.Equal(defaults, decoded with { AlertStyles = defaults.AlertStyles });
    }
}
