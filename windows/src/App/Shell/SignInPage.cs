using System.Collections;
using System.Diagnostics;
using System.IO;

namespace AgentsMonitor.App;

/// <summary>
/// Claude Code starts this program with the address of its sign-in page (`BROWSER`, see <see cref="ClaudeSignIn"/>), and this passes it on to the
/// user's browser with the user's own environment. Started directly, the browser and every program opened from it would go on with the
/// throwaway profile folder of the sign-in.
/// </summary>
internal static class SignInPage
{
    /// <summary>null in tests: there the running program is not this app.</summary>
    public static string? Opener => Environment.ProcessPath is { } exe && Path.GetFileName(exe).Equals("AgentsMonitor.exe", StringComparison.OrdinalIgnoreCase) ? exe : null;

    /// <summary>The page's address when that is what the program was started with. Claude Code may hand it over with the quotation marks of a command line still on it.</summary>
    public static string? Address(string[] args) => args is [var a] && a.Trim('"') is var address && address.StartsWith("https://", StringComparison.Ordinal)
        && Uri.TryCreate(address, UriKind.Absolute, out _) ? address : null;

    public static void Open(string address)
    {
        foreach (var name in Environment.GetEnvironmentVariables().Keys.Cast<string>().Where(n => n is "CLAUDE_CONFIG_DIR" or "BROWSER").ToArray())
            Environment.SetEnvironmentVariable(name, null);
        foreach (var (name, value) in Own(Environment.GetEnvironmentVariables(EnvironmentVariableTarget.Machine), Environment.GetEnvironmentVariables(EnvironmentVariableTarget.User)))
            Environment.SetEnvironmentVariable(name, value);
        Process.Start(new ProcessStartInfo(new Uri(address).AbsoluteUri) { UseShellExecute = true })?.Dispose();
    }

    /// <summary>As Windows makes it at sign-in: the user's variables over the PC's, both PATHs joined. Without what Windows sets by itself.</summary>
    internal static Dictionary<string, string> Own(IDictionary machine, IDictionary user)
    {
        var all = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var from in new[] { machine, user })
            foreach (DictionaryEntry e in from)
            {
                var (name, value) = ((string)e.Key, (string?)e.Value ?? "");
                if (name.Equals("USERNAME", StringComparison.OrdinalIgnoreCase)) continue;  // the PC's is SYSTEM
                all[name] = name.Equals("PATH", StringComparison.OrdinalIgnoreCase) && all.TryGetValue(name, out var path) ? path.TrimEnd(';') + ";" + value : value;
            }
        return all;
    }
}
