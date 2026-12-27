namespace AgentsMonitor.Tests;

public sealed class ProviderPresentationTests
{
    [Fact]
    public void TestProviderTintsAreDistinct()
    {
        var tints = Enum.GetValues<Provider>().Select(provider =>
        {
            uint rgb = provider.Tint();
            return (Red: (rgb >> 16) / 255.0, Green: ((rgb >> 8) & 0xff) / 255.0, Blue: (rgb & 0xff) / 255.0);
        }).ToArray();

        for (int index = 0; index < tints.Length; index++)
        {
            var a = tints[index];
            foreach (var b in tints.Skip(index + 1))
            {
                double red = a.Red - b.Red;
                double green = a.Green - b.Green;
                double blue = a.Blue - b.Blue;
                double distance = Math.Sqrt(red * red + green * green + blue * blue);
                Assert.True(distance > 0.35, "Provider tints are too close to tell apart.");
            }
        }

        foreach (var tint in tints)
        {
            Assert.InRange(tint.Red, 0, 1);
            Assert.InRange(tint.Green, 0, 1);
            Assert.InRange(tint.Blue, 0, 1);
        }
    }

    [Fact]
    public void TestOldSettingsBlobDefaultsToShowingTheBadge()
    {
        var settings = Settings.Read(Json.Parse("""{"pollSeconds":300,"toastEnabled":true}"""));

        Assert.NotNull(settings);
        Assert.Equal(ProviderBadgeStyle.IconAndName, settings.ProviderBadge);
        Assert.True(settings.ProviderColors);
    }
}
