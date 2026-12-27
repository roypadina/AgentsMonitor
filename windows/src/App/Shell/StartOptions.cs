using System.Security.Cryptography;
using System.Text;
using AgentsMonitor.Platform;
using Microsoft.Win32;

namespace AgentsMonitor.App;

/// <summary>What the program's arguments say. <see cref="Read"/> throws when they do not fit together, in words for the person who typed them.</summary>
internal sealed record StartOptions(AppHome Home, Endpoints Endpoints, bool AtSignIn)
{
    /// <param name="debugBuild">Such a build works on the user's real sign-ins only when told so.</param>
    public static StartOptions Read(IReadOnlyList<string> args, bool debugBuild)
    {
        string? home = null, server = null;
        bool atSignIn = false, realHome = false;
        for (var i = 0; i < args.Count; i++)
        {
            string Next() => ++i < args.Count ? args[i] : throw new ArgumentException($"{args[i - 1]} needs a value.");
            switch (args[i])
            {
                case StartWithWindows.Argument: atSignIn = true; break;
                case "--home": home = Next(); break;
                case "--server": server = Next(); break;
                case "--real-home": realHome = true; break;
                default: throw new ArgumentException($"Unknown argument: {args[i]}");
            }
        }
        if (home is null)
        {
            if (server is not null) throw new ArgumentException("--server works only together with --home.");
            if (debugBuild && !realHome) throw new ArgumentException("This is a debug build. Give it --home <folder in the temp folder>, or --real-home for your real accounts.");
            return new(AppHome.Real(), Endpoints.Real, atSignIn);
        }
        if (realHome) throw new ArgumentException("--home and --real-home exclude each other.");
        var madeUp = AppHome.Test(home);
        if (server is null) return new(madeUp, Endpoints.Real, atSignIn);
        return Uri.TryCreate(server, UriKind.Absolute, out var address)
            ? new(madeUp, Endpoints.Test(madeUp, address), atSignIn)
            : throw new ArgumentException("--server needs an address like http://127.0.0.1:8080/.");
    }

    /// <summary>The names the app uses in Windows. A copy on a made-up home has its own, so it neither answers for the real one nor changes its notifications.</summary>
    public static ShellKeys Names(AppHome home) => !home.MadeUp ? ShellKeys.Real : ShellKeys.Real with
    {
        AppName = "Agents Monitor (test)", AppId = "RoyPadina.AgentsMonitor.Test", ClickClass = new("7B0B5C0C-6E0B-4C57-9B8E-7B8C0B8D5F11"),
        SecondStart = "AgentsMonitor-started-again-" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(home.Data.ToUpperInvariant())))[..16],
    };

    /// <summary>The event `install.ps1` and `uninstall.ps1` set to end a running copy.</summary>
    public static ShellKeys QuitNames(ShellKeys names) => names with { SecondStart = names.SecondStart.Replace("started-again", "quit", StringComparison.Ordinal), AllSessions = true };

    /// <summary>Where "Start with Windows" is kept. An entry from a made-up home would start the app on the real one at the next sign-in, so it goes where Windows never looks.</summary>
    public static ShellKeys SignInNames(AppHome home, ShellKeys names) => !home.MadeUp ? names : names with { Root = Registry.CurrentUser.CreateSubKey(@"Software\AgentsMonitor-test") };
}
