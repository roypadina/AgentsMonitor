namespace AgentsMonitor.App;

internal sealed class PopupQueue(TimeProvider clock)
{
    internal sealed class Entry(Alert alert, PopupStyle style, bool sound = false)
    {
        public Alert Alert { get; } = alert;
        public PopupStyle Style { get; } = style;
        public bool Sound { get; } = sound;
        public DateTimeOffset Deadline { get; set; }
    }

    internal sealed record Shown(Entry? Single)
    {
        public static readonly Shown Block = new(Single: null);
    }

    private readonly List<Entry> pending = [];
    private readonly List<Entry> items = [];
    private readonly List<Entry[]> sounds = [];

    public IReadOnlyList<Entry> Items => items;
    public Entry? Previewed { get; private set; }

    public void Enqueue(Entry entry) => pending.Add(entry);

    public bool Flush()
    {
        if (pending.Count == 0) return false;
        var now = clock.GetUtcNow();
        foreach (var item in pending) item.Deadline = now.AddSeconds(Duration(item.Alert));
        items.AddRange(pending);
        var sounded = pending.Where(item => item.Sound).ToArray();
        if (sounded.Length > 0) sounds.Add(sounded);
        pending.Clear();
        Previewed = null;
        return true;
    }

    public void Preview(Entry entry)
    {
        entry.Deadline = clock.GetUtcNow().AddSeconds(Duration(entry.Alert));
        Previewed = entry;
    }

    public Shown? Target(Shown? current, bool held) =>
        Target(Previewed is { } sample ? [sample] : items, current, held && Previewed is null);

    internal static Shown? Target(IReadOnlyList<Entry> entries, Shown? current, bool held)
    {
        if (entries.Count == 0) return null;
        if (held && current is not null && (current.Single is null || entries.Contains(current.Single))) return current;
        return entries.Count == 1 ? new Shown(entries[0]) : Shown.Block;
    }

    public static int Duration(Alert alert) => alert.Case == AlertCase.Critical ? 8 : 4;

    public int Seconds(Shown target)
    {
        var deadline = target.Single?.Deadline ?? items.Max(item => item.Deadline);
        return Math.Max(1, (int)Math.Ceiling((deadline - clock.GetUtcNow()).TotalSeconds));
    }

    // The window owns its timer. Keep deadlines for the alerts that will move to a new window.
    public void Released(Shown? showing)
    {
        var grace = clock.GetUtcNow().AddSeconds(2);
        foreach (var item in items)
            if (showing?.Single == item || item.Deadline < grace) item.Deadline = grace;
    }

    public AlertCase[] TakeSounds(Shown showing)
    {
        List<AlertCase> result = [];
        for (var i = 0; i < sounds.Count;)
        {
            var batch = sounds[i].Where(items.Contains).ToArray();
            if (batch.Length > 0 && showing.Single is { } single && !batch.Contains(single))
            {
                i++;
                continue;
            }
            sounds.RemoveAt(i);
            if (batch.Length > 0)
                result.Add(batch.Any(item => item.Alert.Case == AlertCase.Critical) ? AlertCase.Critical : AlertCase.Warning);
        }
        return [.. result];
    }

    public void Dismiss(Entry entry)
    {
        items.Remove(entry);
        if (Previewed == entry) Previewed = null;
    }

    public void DismissBlock()
    {
        items.Clear();
        sounds.Clear();
    }

    public void Clear()
    {
        DismissBlock();
        pending.Clear();
        Previewed = null;
    }
}
