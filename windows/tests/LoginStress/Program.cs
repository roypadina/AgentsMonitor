// LoginStress [seconds per round, default 20]
// Writers are processes of their own, as Claude Code and Codex are. Everything happens in a new temp folder with made-up content.
using System.Diagnostics;
using System.Text;
using System.Text.Json.Nodes;
using AgentsMonitor;

if (args is ["write", var how, var target, var until])
    return Write(how, target, new DateTime(long.Parse(until), DateTimeKind.Utc));

var seconds = args.Length > 0 ? int.Parse(args[0]) : 20;
var folder = Path.Combine(Path.GetTempPath(), "amon-stress-" + Guid.NewGuid().ToString("N")[..10]);
var home = AppHome.Test(folder);
var claude = Path.Combine(home.UserHome, ".claude", ".credentials.json");
var codex = Path.Combine(home.UserHome, ".codex", "auth.json");
var profile = Path.Combine(home.UserHome, ".claude", ".claude.json");
Directory.CreateDirectory(Path.GetDirectoryName(claude)!);
Directory.CreateDirectory(Path.GetDirectoryName(codex)!);

var bad = false;
try
{
    bad |= await Round("as the app reads", TimeProvider.System, fresh: false, pause: 100, ("claude", claude), ("codex", codex));
    // A clock an hour ahead: every file looks settled, so LoginFiles opens it at once, over and over.
    bad |= await Round("without pause", new Ahead(), fresh: true, pause: 0, ("claude", claude), ("codex", codex));
    bad |= await Round(".claude.json without pause", new Ahead(), fresh: true, pause: 0, ("claude", profile));
}
finally { Directory.Delete(folder, true); }
Console.WriteLine(bad ? "FAILED" : "OK");
return bad ? 1 : 0;

async Task<bool> Round(string name, TimeProvider clock, bool fresh, int pause, params (string How, string Path)[] targets)
{
    var files = new LoginFiles(home, clock);
    var until = DateTime.UtcNow.AddSeconds(seconds);
    var writers = targets.Select(t =>
    {
        File.WriteAllBytes(t.Path, Content(0));
        var info = new ProcessStartInfo(Environment.ProcessPath!) { RedirectStandardOutput = true, UseShellExecute = false };
        // Started as `dotnet LoginStress.dll`, the process is dotnet itself.
        if (Path.GetFileNameWithoutExtension(info.FileName) == "dotnet") info.ArgumentList.Add(Environment.GetCommandLineArgs()[0]);
        foreach (var a in new[] { "write", t.How, t.Path, until.Ticks.ToString() }) info.ArgumentList.Add(a);
        return (t.How, Process: Process.Start(info)!);
    }).ToArray();

    int reads = 0, refused = 0, missing = 0, accepted = 0;
    var readers = targets.Select(t => Task.Run(async () =>
    {
        long last = -1;
        while (DateTime.UtcNow < until)
        {
            try
            {
                var got = await files.Read(t.Path, Pick, fresh, CancellationToken.None);
                if (got is null) Interlocked.Increment(ref missing);
                else
                {
                    Interlocked.Increment(ref reads);
                    // Half or damaged: the two ends disagree, or an older content than one already seen.
                    if (!got.Whole || got.Number < last) Interlocked.Increment(ref accepted);
                    last = got.Number;
                }
            }
            catch (CredentialException) { Interlocked.Increment(ref refused); }  // said so, instead of accepting it
            if (pause > 0) await Task.Delay(pause);
        }
    })).ToArray();
    await Task.WhenAll(readers);

    var failed = false;
    Console.WriteLine($"-- {name}, {seconds} s");
    foreach (var (how, process) in writers)
    {
        var said = await process.StandardOutput.ReadToEndAsync();
        await process.WaitForExitAsync();
        Console.WriteLine($"{how} writer: {said.Trim()}");
        failed |= process.ExitCode != 0;
    }
    Console.WriteLine($"reads {reads}, refused as unreadable {refused}, reported missing {missing}, half or damaged accepted {accepted}");
    // A round that read or saved nothing proves nothing.
    return failed || accepted > 0 || reads == 0;
}

static int Write(string how, string path, DateTime until)
{
    long saves = 0, failed = 0, lost = 0, inPlace = 0;
    var clock = Stopwatch.StartNew();
    while (DateTime.UtcNow < until)
    {
        var bytes = Content(++saves);
        try
        {
            if (how == "codex") InPlace(path, bytes);
            else
            {
                var tmp = $"{path}.tmp.{Random.Shared.Next():x8}";
                File.WriteAllBytes(tmp, bytes);
                try { File.Move(tmp, path, true); }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException)
                {
                    inPlace++;
                    InPlace(path, bytes);
                    File.Delete(tmp);
                }
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { failed++; }
        if (!There(path, bytes)) lost++;
        // A few hundred saves a second. Spun, because a sleep on Windows lasts 15 ms.
        var next = clock.Elapsed + TimeSpan.FromMilliseconds(3);
        while (clock.Elapsed < next) Thread.SpinWait(100);
    }
    Console.WriteLine($"saves {saves} ({saves / clock.Elapsed.TotalSeconds:F0}/s), renames refused and written in place {inPlace}, failed {failed}, lost {lost}");
    return saves == 0 || lost > 0 ? 1 : 0;
}

static void InPlace(string path, byte[] bytes)
{
    using var file = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete);
    file.Write(bytes);
}

static bool There(string path, byte[] want)
{
    try
    {
        using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var all = new MemoryStream();
        file.CopyTo(all);
        return all.ToArray().AsSpan().SequenceEqual(want);
    }
    catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
}

// The number stands at both ends, with a length that changes, so that any mix of two contents shows.
static byte[] Content(long n) => Encoding.UTF8.GetBytes($"{{\"head\":{n},\"fill\":\"{new string('x', 200 + (int)(n * 37 % 4000))}\",\"tail\":{n}}}");

static Seen Pick(JsonObject root)
{
    double head = Json.Num(root, "head") ?? -1, tail = Json.Num(root, "tail") ?? -2;
    var fill = Json.Str(root, "fill");
    return new((long)head, head == tail && fill?.Length == 200 + (int)((long)head * 37 % 4000));
}

internal sealed record Seen(long Number, bool Whole);

internal sealed class Ahead : TimeProvider
{
    public override DateTimeOffset GetUtcNow() => DateTimeOffset.UtcNow.AddHours(1);
}
