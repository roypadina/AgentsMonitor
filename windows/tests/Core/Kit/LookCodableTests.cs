namespace AgentsMonitor.Tests;

public sealed class LookCodableTests
{
    [Fact]
    public void TestOldMenuBarSwitchesCarryOver()
    {
        const string old = """{"showPercentInMenuBar":false,"menuBarBlockedDot":false,"menuBarMetric":"weekly"}""";
        var decoded = Settings.Read(Json.Parse(old));

        Assert.NotNull(decoded);
        Assert.Equal(NumberVisible.Never, decoded.Look.NumberVisible);
        Assert.Equal(MarkScope.None, decoded.Look.MarkScope);
        Assert.Equal(LimitSource.Week, decoded.Look.NumberSource);
        Assert.Equal(500, decoded.Look.PopoverWidth);
    }

    [Fact]
    public void TestRoundTripAndUnknownValuesFallBack()
    {
        var settings = new Settings { Look = new Look { BarStyle = BarStyle.Segmented, NumberFollows = NumberFollow.Worst } };
        var roundTrip = Settings.Read(Json.Parse(Json.Bytes(settings.Write())));
        Assert.Equal(settings.Look, roundTrip?.Look);

        const string odd = """{"look":{"barStyle":"zigzag","popoverWidth":420}}""";
        var decoded = Settings.Read(Json.Parse(odd));
        Assert.NotNull(decoded);
        Assert.Equal(BarStyle.Outlined, decoded.Look.BarStyle);
        Assert.Equal(420, decoded.Look.PopoverWidth);
    }
}
