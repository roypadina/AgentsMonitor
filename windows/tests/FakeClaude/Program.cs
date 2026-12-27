using System.Text.Json.Nodes;

// What it does is in fake.json beside the program, because the app hands its child a cleaned environment.
var plan = JsonNode.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "fake.json")))!;
var dir = Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR")!;
var outDir = (string)plan["out"]!;
Directory.CreateDirectory(outDir);
File.WriteAllLines(Path.Combine(outDir, "args"), args);
File.WriteAllLines(Path.Combine(outDir, "env-names"), Environment.GetEnvironmentVariables().Keys.Cast<string>().Order(StringComparer.Ordinal));
File.WriteAllText(Path.Combine(outDir, "config-dir"), dir);
File.WriteAllText(Path.Combine(outDir, "path"), Environment.GetEnvironmentVariable("PATH") ?? "");
Console.WriteLine("Opening browser to sign in…");
Console.WriteLine("https://claude.ai/oauth/authorize?code=true");
Console.Out.Flush();
if ((int?)plan["addresses"] > 1)
{
    Thread.Sleep(300);
    Console.WriteLine("https://claude.ai/oauth/authorize?code=true&second=1");
    Console.Out.Flush();
}
Thread.Sleep((int)(1000 * ((double?)plan["sleep"] ?? 0)));
// The login first and the profile second: both are there when the program ends with 0.
if ((string?)plan["login"] is { } login) File.WriteAllText(Path.Combine(dir, ".credentials.json"), login);
if ((string?)plan["profile"] is { } profile) File.WriteAllText(Path.Combine(dir, ".claude.json"), profile);
return (int?)plan["exit"] ?? 0;
