using System.Text.Json;

namespace AgentsMonitor.Tests;

internal static class KitTestData
{
    public static readonly DateTimeOffset At = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);

    public static byte[] Fixture(string name) =>
        File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "fixtures", name + ".json"));

    public static Account Local(AppHome home, string name, Provider provider = Provider.Claude) =>
        new() { Name = name, Provider = provider, Kind = new AccountKind.Local(Path.Combine(home.UserHome, name)) };

    public static string OldAccountBlob(AppHome home)
    {
        var path = JsonSerializer.Serialize(Path.Combine(home.UserHome, ".claude"));
        return $$$"""
            [{"id":"F9C7F579-8D7E-4636-9066-89392CFB45DC","name":"claude",
              "kind":{"local":{"configDirPath":{{{path}}}}},"desktopAlerts":true,"ntfyEnabled":true}]
            """;
    }

    public static void WriteLoginFile(string path, string content, TestClock clock)
    {
        File.WriteAllText(path, content);
        File.SetLastWriteTimeUtc(path, clock.GetUtcNow().UtcDateTime.AddSeconds(-3));
    }
}
