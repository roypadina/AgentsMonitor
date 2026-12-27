namespace AgentsMonitor;

internal struct BackoffLadder
{
    private static readonly int[] Steps = [3, 6, 12, 15];
    internal static readonly TimeSpan Longest = TimeSpan.FromMinutes(15);
    private int rung;

    internal TimeSpan Advance()
    {
        int minutes = Steps[rung];
        rung = Math.Min(rung + 1, Steps.Length - 1);
        return TimeSpan.FromMinutes(minutes);
    }

    internal void Reset() => rung = 0;
}
