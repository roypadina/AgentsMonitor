using AgentsMonitor.StandIn;

string? Option(string name) => Array.IndexOf(args, name) is var i && i >= 0 && i + 1 < args.Length ? args[i + 1] : null;
if (Option("--home") is not { } home || !int.TryParse(Option("--port") ?? "0", out var port))
{
    Console.Error.WriteLine("StandIn --port 0 --scene <name> --home <dir in the temp folder>");
    return 2;
}
using var server = new Server(port);
MadeUpHome.Scene(Path.GetFullPath(home), Option("--scene") ?? "main", server, DateTimeOffset.UtcNow);
Console.WriteLine(server.Url);
await Task.Delay(Timeout.Infinite);
return 0;
