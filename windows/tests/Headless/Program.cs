using AgentsMonitor.Headless;
using AgentsMonitor.Tests;

var failed = 0;
foreach (var (name, run) in Cases.All)
{
    if (args.Length > 0 && !args.Any(name.Contains)) continue;
    var note = "";
    try
    {
        await OneThread.Run(async () =>
        {
            await using var rig = new Rig();
            note = await run(rig);
        });
        Console.WriteLine($"PASS {name}{(note == "" ? "" : " - " + note)}");
    }
    catch (Exception e)
    {
        failed++;
        // Made-up data only, so the message is safe to print.
        Console.WriteLine($"FAIL {name} - {(e is Failed ? e.Message : e.ToString())}");
    }
}
return failed == 0 ? 0 : 1;
