namespace AgentsMonitor;

public sealed record StandingCount(string Role, int Count, string Words);

public sealed class Standing
{
    public int Fix { get; private set; }
    public int Full { get; private set; }
    public int Near { get; private set; }
    public int Room { get; private set; }
    public int Waiting { get; private set; }
    public int Total => Fix + Full + Near + Room + Waiting;
    public Standing(IEnumerable<AccountState> states, Look look)
    {
        foreach (var state in states) {
            if (state.Numbers is { } s) {
                var percent = s.BlockingPercent ?? s.Limits.Select(l => (int?)l.Percent).Max();
                if (percent is null) { if (s.RoomOutsideLimits == true) Room++; else if (s.RoomOutsideLimits == false) Full++; continue; }
                switch (look.Level(percent.Value)) { case 2: Full++; break; case 1: Near++; break; default: Room++; break; }
            } else if (state is AccountState.Idle or AccountState.RateLimited) Waiting++;
            else Fix++;
        }
    }
    public string Sentence => Total == 0 ? "Agents Monitor" : Total == Waiting ? "Getting your usage" : Total == 1 ? Room == 1 ? "Room to work" : Near == 1 ? "Nearly full" : Full == 1 ? "Limit reached" : "Needs a fix from you" : Room == Total ? $"All {Total} have room" : Room > 0 ? $"{Room} of {Total} {(Room == 1 ? "has" : "have")} room" : Near > 0 ? Near == 1 ? $"1 of {Total} is nearly full, none has room" : $"{Near} of {Total} are nearly full" : Full > 0 ? "No account has room" : "Nothing to show yet";
    public IReadOnlyList<StandingCount> Counts(bool narrow = false) => new StandingCount[] { new("fix", Full, "full"), new("turn", Near, narrow ? "nearly" : "nearly full"), new("ready", Room, narrow ? "free" : "with room"), new("fix", Fix, "to fix"), new("quiet", Waiting, "waiting") };
    public string Tip => string.Join(" · ", Counts().Where(c => c.Count > 0).Select(c => $"{c.Count} {c.Words}"));
}
