namespace AgentsMonitor.Tests;

/// <summary>Temp folders for tests, removed when disposed.</summary>
public sealed class TestDirs : IDisposable
{
    private readonly List<string> dirs = [];

    public string New(string prefix = "amon")
    {
        var d = Path.Combine(Path.GetTempPath(), $"{prefix}-{Guid.NewGuid().ToString("N")[..10]}");
        Directory.CreateDirectory(d);
        dirs.Add(d);
        return d;
    }

    public AppHome Home()
    {
        var home = AppHome.Test(New());
        Directory.CreateDirectory(home.UserHome);
        return home;
    }

    public void Dispose()
    {
        foreach (var d in dirs) try { Directory.Delete(d, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }
}

public sealed class MemorySecrets : ISecretStore
{
    private readonly Dictionary<string, byte[]> items = [];
    /// <summary>Names whose reading fails as if they could not be decrypted.</summary>
    public HashSet<string> Broken { get; } = [];
    public bool FailWrites { get; set; }
    public IReadOnlyCollection<string> Names { get { lock (items) return [.. items.Keys]; } }

    public byte[] Read(string name)
    {
        lock (items)
        {
            if (Broken.Contains(name)) throw new CredentialException(CredentialFault.Denied);
            return items.TryGetValue(name, out var v) ? [.. v] : throw new CredentialException(CredentialFault.NotFound);
        }
    }

    public void Write(string name, ReadOnlySpan<byte> secret)
    {
        if (FailWrites) throw new CredentialException(CredentialFault.BadPayload);
        lock (items) items[name] = secret.ToArray();
    }

    public bool Delete(string name) { lock (items) items.Remove(name); return true; }
}

/// <summary>A clock tests move by hand. Timers fire when it passes them.</summary>
public sealed class TestClock(DateTimeOffset start) : TimeProvider
{
    private readonly Lock gate = new();
    private readonly List<Timer> timers = [];
    private DateTimeOffset now = start;
    private long corrected;

    public override DateTimeOffset GetUtcNow() { lock (gate) return now; }
    public override long GetTimestamp() { lock (gate) return now.UtcTicks - corrected; }
    public override long TimestampFrequency => TimeSpan.TicksPerSecond;
    public override TimeZoneInfo LocalTimeZone => TimeZoneInfo.Utc;

    public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period)
    {
        var t = new Timer(this, () => callback(state));
        t.Change(dueTime, period);
        lock (gate) timers.Add(t);
        return t;
    }

    /// <summary>Sets the clock without firing timers, as a correction of the PC's clock does.</summary>
    public void Set(DateTimeOffset to) { lock (gate) (corrected, now) = (corrected + (to - now).Ticks, to); }

    public void Advance(TimeSpan by)
    {
        var end = GetUtcNow() + by;
        while (true)
        {
            Timer? next;
            lock (gate)
            {
                next = timers.Where(t => t.Due <= end).MinBy(t => t.Due);
                now = next?.Due is { } due && due > now ? due : next is null ? end : now;
                next?.Passed();
            }
            if (next is null) return;
            next.Fire();
        }
    }

    private sealed class Timer(TestClock clock, Action fire) : ITimer
    {
        private TimeSpan every = Timeout.InfiniteTimeSpan;
        public DateTimeOffset Due { get; private set; } = DateTimeOffset.MaxValue;
        public void Fire() => fire();
        public void Passed() => Due = every > TimeSpan.Zero ? Due + every : DateTimeOffset.MaxValue;

        public bool Change(TimeSpan dueTime, TimeSpan period)
        {
            lock (clock.gate) (Due, every) = (dueTime < TimeSpan.Zero ? DateTimeOffset.MaxValue : clock.now + dueTime, period);
            return true;
        }

        public void Dispose() { lock (clock.gate) clock.timers.Remove(this); }
        public ValueTask DisposeAsync() { Dispose(); return ValueTask.CompletedTask; }
    }
}
