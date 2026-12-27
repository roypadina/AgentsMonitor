namespace AgentsMonitor.Tests;

internal sealed class GeminiToolFixture : IDisposable
{
    public const string Good = """echo '{"groups":[{"name":"Gemini Models","buckets":[{"window":"5h","remaining_fraction":0.5}]}]}'""";
    public static bool IsWindows => OperatingSystem.IsWindows();

    private readonly TestDirs dirs = new();
    private readonly DateTimeOffset now = DateTimeOffset.FromUnixTimeSeconds(1_798_300_000);
    private static readonly TimeSpan Wait = TimeSpan.FromSeconds(10);
    private static CancellationToken Stop => TestContext.Current.CancellationToken;

    public AppHome Home() => dirs.Home();
    public static string Tool(AppHome home, params string[] parts)
    {
        var file = Path.Combine([home.UserHome, .. parts]);
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        return file;
    }

    public static string FirstTool(AppHome home) => Tool(home, "AppData", "Local", "agy", "bin", "agy.exe");

    public Task<GeminiResult> Run(string script)
    {
        var (home, clock) = StandIn(script);
        return new GeminiRunner(home, clock).Usage(false, Stop).WaitAsync(Wait, Stop);
    }

    public Task<GeminiResult> Missing() => new GeminiRunner(Home(), new TestClock(now)).Usage(false, Stop);

    public async Task<GeminiResult> TimeOut(string script)
    {
        var (home, clock) = StandIn(script);
        var pending = new GeminiRunner(home, clock).Usage(false, Stop);
        await ReachDeadline(home, clock);
        return await pending.WaitAsync(Wait, Stop);
    }

    public async Task<(GeminiResult Result, string[] Names, string Folder, int Pid)> Record(string script, bool hangs = false)
    {
        const string record = """
            /usr/bin/env | /usr/bin/sed -nE 's/^([A-Za-z_][A-Za-z0-9_]*)=.*/\1/p' > "$USERPROFILE/env"
            /bin/pwd > "$USERPROFILE/pwd"
            echo $$ > "$USERPROFILE/pid"
            """;
        var (home, clock) = StandIn(record + "\n" + script);
        var pending = new GeminiRunner(home, clock).Usage(false, Stop);
        var pidFile = Path.Combine(home.UserHome, "pid");
        if (hangs) await ReachDeadline(home, clock);
        var result = await pending.WaitAsync(Wait, Stop);
        var names = File.ReadAllLines(Path.Combine(home.UserHome, "env"));
        var folder = File.ReadAllText(Path.Combine(home.UserHome, "pwd")).Trim();
        var pid = int.Parse(File.ReadAllText(pidFile), System.Globalization.CultureInfo.InvariantCulture);
        return (result, names, folder, pid);
    }

    private static async Task ReachDeadline(AppHome home, TestClock clock)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(Stop);
        limit.CancelAfter(Wait);
        while (!File.Exists(Path.Combine(home.UserHome, "ready"))) await Task.Delay(10, limit.Token);
        clock.Advance(TimeSpan.FromSeconds(30));
    }

    private (AppHome Home, TestClock Clock) StandIn(string script)
    {
        var home = Home();
        var path = FirstTool(home);
        File.WriteAllText(path, "#!/bin/sh\n" + script + "\n");
        if (!OperatingSystem.IsWindows())
            File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        return (home, new TestClock(now));
    }

    public void Dispose() => dirs.Dispose();
}
