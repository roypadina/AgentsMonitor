using System.Globalization;

namespace AgentsMonitor.Tests;

public sealed class ResetCaptionTests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
    private static readonly CultureInfo Culture = CultureInfo.InvariantCulture;

    private static LimitInfo Limit(int? resetsIn) =>
        new("session", 50, resetsAt: Now + (resetsIn is { } seconds ? TimeSpan.FromSeconds(seconds) : (TimeSpan?)null));

    [Fact]
    public void SessionSlotIsACountdown()
    {
        Assert.Equal("2h 14m", Words.ResetCaption(Limit(2 * 3600 + 14 * 60 + 5), 0, new Look(), Now, Culture));
        Assert.Equal("12m", Words.ResetCaption(Limit(12 * 60 + 5), 0, new Look(), Now, Culture));
    }

    [Fact]
    public void WeekSlotsAreDayAndTime()
    {
        var at = Now.AddDays(3);
        Assert.Equal(Words.ClockTime(at, Now, Culture), Words.ResetCaption(Limit(3 * 86_400), 1, new Look(), Now, Culture));
        Assert.Equal(Words.ClockTime(at, Now, Culture), Words.ResetCaption(Limit(3 * 86_400), 2, new Look(), Now, Culture));
    }

    [Fact]
    public void NotStartedWhenUnknownOrPast()
    {
        Assert.Equal("not started", Words.ResetCaption(Limit(null), 1, new Look(), Now, Culture));
        Assert.Equal("not started", Words.ResetCaption(Limit(-60), 0, new Look(), Now, Culture));
    }

    [Fact]
    public void FormatAndPrefixFollowTheLook()
    {
        const int seconds = 3 * 86_400 + 2 * 3600 + 30;
        var week = Limit(seconds);
        var at = Now.AddSeconds(seconds);
        var look = new Look { ResetFormat = ResetFormat.Relative };
        Assert.Equal("3d 2h", Words.ResetCaption(week, 1, look, Now, Culture));
        look = look with { ResetFormat = ResetFormat.Both, ResetPrefix = ResetPrefix.Resets };
        Assert.Equal("resets 3d 2h · " + Words.ClockTime(at, Now, Culture), Words.ResetCaption(week, 1, look, Now, Culture));
        look = look with { ResetFormat = ResetFormat.Clock, ResetPrefix = ResetPrefix.Arrow };
        Assert.Equal("↻ " + Words.ClockTime(Now.AddSeconds(600), Now, Culture), Words.ResetCaption(Limit(600), 0, look, Now, Culture));
    }
}
