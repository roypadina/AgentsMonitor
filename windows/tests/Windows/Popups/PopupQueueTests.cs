using AgentsMonitor.App;

namespace AgentsMonitor.Tests;

public sealed class PopupQueueTests
{
    [Fact]
    public void OneAlertUsesItsStyleAndTwoUseTheBlock()
    {
        var first = Entry();
        var second = Entry();
        var single = new PopupQueue.Shown(first);
        var block = PopupQueue.Shown.Block;
        Assert.Null(PopupQueue.Target([], null, held: false));
        Assert.Equal(single, PopupQueue.Target([first], null, held: false));
        Assert.Equal(block, PopupQueue.Target([first, second], single, held: false));
        Assert.Equal(single, PopupQueue.Target([first, second], single, held: true));
        Assert.Equal(block, PopupQueue.Target([second], block, held: true));
        Assert.Equal(new(second), PopupQueue.Target([second], block, held: false));
        Assert.Equal(new(second), PopupQueue.Target([second], single, held: true));
        Assert.Null(PopupQueue.Target([], block, held: true));
    }

    [Theory]
    [InlineData(AlertLevel.Warning, 4)]
    [InlineData(AlertLevel.Critical, 8)]
    public void AFlushStartsTheClock(AlertLevel level, int duration)
    {
        var clock = new Clock();
        var queue = new PopupQueue(clock);
        var entry = Entry(level);
        queue.Enqueue(entry);
        clock.Advance(2);
        Assert.Null(queue.Target(null, held: false));
        Assert.True(queue.Flush());
        Assert.False(queue.Flush());
        Assert.Equal(clock.GetUtcNow().AddSeconds(duration), entry.Deadline);
        Assert.Equal(duration, queue.Seconds(new(entry)));
    }

    [Fact]
    public void ABlockKeepsItsLatestDeadlineAndGetsTimeAfterHover()
    {
        var clock = new Clock();
        var queue = new PopupQueue(clock);
        var warning = Entry();
        var critical = Entry(AlertLevel.Critical);
        queue.Enqueue(warning);
        queue.Flush();
        clock.Advance(1);
        queue.Enqueue(critical);
        queue.Flush();
        var block = PopupQueue.Shown.Block;
        Assert.Equal(8, queue.Seconds(block));

        clock.Advance(4);
        queue.Released(block);
        Assert.Equal(2, queue.Seconds(new(warning)));
        Assert.Equal(4, queue.Seconds(block));
        clock.Advance(10);
        queue.Released(block);
        Assert.Equal(2, queue.Seconds(block));

        queue.DismissBlock();
        Assert.Null(queue.Target(block, held: true));
    }

    [Fact]
    public void LeavingASingleGivesItTwoSecondsAndLetsAWaitingAlertJoin()
    {
        var clock = new Clock();
        var queue = new PopupQueue(clock);
        var first = Entry(AlertLevel.Critical);
        var second = Entry();
        queue.Enqueue(first);
        queue.Flush();
        var single = new PopupQueue.Shown(first);
        queue.Enqueue(second);
        queue.Flush();
        Assert.Equal(single, queue.Target(single, held: true));
        queue.Released(single);
        Assert.Equal(2, queue.Seconds(single));
        Assert.Equal(PopupQueue.Shown.Block, queue.Target(single, held: false));
        Assert.Equal(4, queue.Seconds(PopupQueue.Shown.Block));

        queue.Dismiss(first);
        Assert.Equal(new(second), queue.Target(single, held: true));
    }

    [Fact]
    public void PreviewIsAloneReplacedByTheNextAndEndedByARealBatch()
    {
        var queue = new PopupQueue(new Clock());
        var first = Entry();
        var second = Entry();
        var sample = Entry(AlertLevel.Critical);
        queue.Enqueue(first);
        queue.Flush();

        queue.Preview(sample);
        Assert.Equal(new(sample), queue.Target(new(first), held: true));
        Assert.Equal(8, queue.Seconds(new(sample)));
        queue.Preview(second);
        Assert.Equal(new(second), queue.Target(new(sample), held: true));
        queue.Dismiss(second);
        Assert.Equal(new(first), queue.Target(null, held: false));

        queue.Preview(sample);
        queue.Enqueue(second);
        queue.Flush();
        Assert.Null(queue.Previewed);
        Assert.Equal(PopupQueue.Shown.Block, queue.Target(null, held: false));

        queue.Enqueue(Entry());
        queue.Clear();
        Assert.False(queue.Flush());
        Assert.Empty(queue.Items);
    }

    [Fact]
    public void SoundIsTakenOnceForEachBatchWhenItCanBeShown()
    {
        var queue = new PopupQueue(new Clock());
        var warning = Entry(sound: true);
        queue.Enqueue(warning);
        queue.Flush();
        queue.Enqueue(Entry(AlertLevel.Critical, sound: true));
        queue.Enqueue(Entry(sound: true));
        queue.Flush();
        queue.Enqueue(Entry(AlertLevel.Critical));
        queue.Enqueue(Entry(sound: true));
        queue.Flush();

        Assert.Equal([AlertCase.Warning], queue.TakeSounds(new(warning)));
        Assert.Empty(queue.TakeSounds(new(warning)));
        Assert.Equal([AlertCase.Critical, AlertCase.Warning], queue.TakeSounds(PopupQueue.Shown.Block));
        Assert.Empty(queue.TakeSounds(PopupQueue.Shown.Block));

        var dismissed = Entry(sound: true);
        queue.Enqueue(dismissed);
        queue.Flush();
        queue.Dismiss(dismissed);
        Assert.Empty(queue.TakeSounds(PopupQueue.Shown.Block));
    }

    [Fact]
    public void DismissingABlockAlsoClearsTheAlertsBehindTheVisibleRows()
    {
        var queue = new PopupQueue(new Clock());
        for (var i = 0; i < 7; i++) queue.Enqueue(Entry(sound: true));
        queue.Flush();
        queue.DismissBlock();
        Assert.Empty(queue.Items);
        Assert.Empty(queue.TakeSounds(PopupQueue.Shown.Block));
    }

    private static PopupQueue.Entry Entry(AlertLevel level = AlertLevel.Warning, bool sound = false) =>
        new(new(Guid.NewGuid(), "Work", "session", "Work — Session", "85% used", level), PopupStyle.Capsule, sound);

    private sealed class Clock : TimeProvider
    {
        private DateTimeOffset now = DateTimeOffset.UnixEpoch;
        public override DateTimeOffset GetUtcNow() => now;
        public void Advance(int seconds) => now = now.AddSeconds(seconds);
    }
}
