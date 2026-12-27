using System.IO;
using System.Diagnostics;
using System.Text;
using AgentsMonitor.Platform;

namespace AgentsMonitor.Tests.Secrets;

public sealed class ProcessStarterTests : IDisposable
{
    private readonly TestDirs dirs = new();
    public void Dispose() => dirs.Dispose();

    private static CancellationToken Stop => TestContext.Current.CancellationToken;

    private Dictionary<string, string> Environment_(string configDir)
    {
        Assert.SkipUnless(OperatingSystem.IsWindows(), "the job object and CreateProcess are Windows only");
        var env = new Dictionary<string, string> { ["CLAUDE_CONFIG_DIR"] = configDir, ["PATH"] = Environment.SystemDirectory };
        foreach (var name in new[] { "SystemRoot", "ProgramFiles", "TEMP", "TMP", "DOTNET_ROOT" })
            if (Environment.GetEnvironmentVariable(name) is { } value) env[name] = value;
        return env;
    }

    private (string Exe, string Seen) Fake(FakeClaude fake, string folder = "bin")
    {
        var seen = dirs.New();
        return (fake.Write(Path.Combine(dirs.New(), folder), seen), seen);
    }

    [Fact]
    public async Task givesArgumentsEnvironmentOutputAndExitCode()
    {
        var config = dirs.New();
        var env = Environment_(config);
        var (exe, seen) = Fake(new() { Exit = 3, Login = null, Email = null }, "a folder with spaces");
        string[] arguments = ["auth", "login", "--email", "a \"b\" c\\", "", @"d\\""e", "ü & | > ^ %PATH%"];
        var said = new StringBuilder();
        using var process = new ProcessStarter().Start(exe, arguments, env, s => { lock (said) said.Append(s); });
        Assert.Equal(3, await process.Exited.WaitAsync(TimeSpan.FromSeconds(30), Stop));
        Assert.Equal(arguments, File.ReadAllLines(Path.Combine(seen, "args")));
        Assert.Equal(config, File.ReadAllText(Path.Combine(seen, "config-dir")));
        var names = File.ReadAllLines(Path.Combine(seen, "env-names"));
        Assert.Empty(names.Where(n => !n.StartsWith('=')).Except(env.Keys, StringComparer.OrdinalIgnoreCase));
        for (var i = 0; i < 50 && !Said(said).Contains("/oauth/authorize"); i++) await Task.Delay(100, Stop);
        Assert.Contains("https://claude.ai/oauth/authorize?code=true", Said(said));
    }

    private static string Said(StringBuilder s) { lock (s) return s.ToString(); }

    [Theory]
    [InlineData(false), InlineData(true)]
    public async Task stopAndDisposeEndTheProgram(bool dispose)
    {
        var env = Environment_(dirs.New());
        var (exe, _) = Fake(new() { Sleep = 60 });
        var process = new ProcessStarter().Start(exe, [], env, _ => { });
        await Task.Delay(500, Stop);
        if (dispose) process.Dispose(); else process.Stop();
        await process.Exited.WaitAsync(TimeSpan.FromSeconds(10), Stop);
        process.Dispose();
        process.Stop();
    }

    [Fact]
    public void aProgramThatIsNotThereThrows()
    {
        var env = Environment_(dirs.New());
        Assert.ThrowsAny<Exception>(() => new ProcessStarter().Start(Path.Combine(dirs.New(), "claude.exe"), [], env, _ => { }));
    }

    /// <summary>The whole sign-in through the real starter.</summary>
    [Fact]
    public async Task signInRunsAndCleansUp()
    {
        Assert.SkipUnless(OperatingSystem.IsWindows(), "Windows only");
        var home = dirs.Home();
        var signIn = new ClaudeSignIn(home, new LoginFiles(home, TimeProvider.System), new ProcessStarter(), TimeProvider.System);
        var (exe, seen) = Fake(new() { Sleep = 1 });
        var started = 0;
        var result = await signIn.Run(exe, "me@example.com", TimeSpan.FromSeconds(60), () => Interlocked.Increment(ref started), Stop);
        Assert.Equal("me@example.com", result.Email);
        Assert.Equal(1, started);
        Assert.False(Directory.Exists(File.ReadAllText(Path.Combine(seen, "config-dir"))));
    }
}
