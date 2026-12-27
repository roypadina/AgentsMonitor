namespace AgentsMonitor.Tests.Logins;

/// <summary>Port of `SignInRunQATests.swift`. SI-06 (only `security` writes the Keychain) is `SignInRulesTests` here: who may open whose files.</summary>
public sealed class SignInRunQATests : IDisposable
{
    private readonly LoginApp app = new();
    private readonly TestDirs dirs = new();
    private readonly List<Action> unblock = [];

    public void Dispose()
    {
        foreach (var undo in unblock) undo();
        app.Dispose();
        dirs.Dispose();
    }

    private static CancellationToken Stop => TestContext.Current.CancellationToken;

    private Task<SignInResult> Run(string claude, string? email = null, double seconds = 600, Action? started = null, CancellationToken? cancel = null) =>
        app.SignIn.Run(claude, email, TimeSpan.FromSeconds(seconds), started ?? (() => { }), cancel ?? Stop);

    private (string Claude, string Seen, string Bin) Fake(FakeClaude fake)
    {
        string bin = dirs.New(), seen = dirs.New();
        return (fake.Write(bin, seen), seen, bin);
    }

    /// <summary>SI-01: nothing of the parent's token, key or config dir reaches the child.</summary>
    [Fact]
    public async Task test_SI01_childGetsACleanEnvironment()
    {
        var parentProfile = dirs.New();
        (string Name, string Value)[] parent = [("CLAUDE_CODE_OAUTH_TOKEN", "qa-fake-token"), ("ANTHROPIC_API_KEY", "qa-fake-key"), ("CLAUDE_CONFIG_DIR", parentProfile)];
        var saved = parent.Select(p => (p.Name, Value: Environment.GetEnvironmentVariable(p.Name))).ToArray();
        var (claude, seen, bin) = Fake(new());
        try
        {
            foreach (var (name, value) in parent) Environment.SetEnvironmentVariable(name, value);
            await Run(claude);
        }
        finally { foreach (var (name, value) in saved) Environment.SetEnvironmentVariable(name, value); }

        string[] allowed = ["SystemRoot", "SystemDrive", "HOMEDRIVE", "HOMEPATH", "USERNAME", "APPDATA", "LOCALAPPDATA", "ProgramData", "ProgramFiles", "TEMP", "TMP",
            "ComSpec", "PATHEXT", "USERPROFILE", "PATH", "CLAUDE_CONFIG_DIR"];
        var names = File.ReadAllLines(Path.Combine(seen, "env-names")).Where(n => n != "__CF_USER_TEXT_ENCODING").ToArray();
        Assert.Empty(names.Except(allowed, StringComparer.OrdinalIgnoreCase));
        var dir = File.ReadAllText(Path.Combine(seen, "config-dir"));
        Assert.NotEqual(parentProfile, dir);
        Assert.StartsWith(app.SignInFolder + Path.DirectorySeparatorChar, dir);
        Assert.Equal(bin, File.ReadAllText(Path.Combine(seen, "path")).Split(Path.PathSeparator)[0]);
    }

    /// <summary>SI-03: eight endings, one cleanup each.</summary>
    [Fact]
    public async Task test_SI03_everyEndingDeletesFolderAndItem()
    {
        (string Label, FakeClaude Fake, string? Expected, string Want, double Timeout, bool Cancel, bool Missing)[] rows =
        [
            ("success", new(), null, "Result", 600, false, false),
            ("exit1", new() { Exit = 1, Login = null }, null, "Exited 1", 600, false, false),
            ("noItem", new() { Login = null }, null, "NoLogin", 600, false, false),
            ("blankRefresh", new() { Login = Made.Login(refresh: "") }, null, "NoLogin", 600, false, false),
            ("wrongAccount", new() { Email = "other@example.com" }, "me@example.com", "WrongAccount other@example.com", 600, false, false),
            ("timedOut", new() { Sleep = 30 }, null, "TimedOut", 0.5, false, false),
            ("cancelled", new() { Sleep = 30 }, null, "Cancelled", 600, true, false),
            ("claudeNotFound", new(), null, "ClaudeNotFound", 600, false, true),
        ];
        var bad = new List<string>();
        foreach (var row in rows)
        {
            var claude = row.Missing ? Path.Combine(dirs.New(), "no-such", "claude.exe") : Fake(row.Fake).Claude;
            using var cancel = new CancellationTokenSource();
            var got = "Result";
            try { await Run(claude, row.Expected, row.Timeout, () => { if (row.Cancel) cancel.CancelAfter(100); }, cancel.Token); }
            catch (SignInException e)
            {
                got = e.Fault switch { SignInFault.Exited => $"Exited {e.ExitCode}", SignInFault.WrongAccount => $"WrongAccount {e.Email}", _ => e.Fault.ToString() };
            }
            if (got != row.Want) bad.Add($"{row.Label}: got {got}, want {row.Want}");
            if (app.Leftovers() is { Length: > 0 } left) bad.Add($"{row.Label}: left {string.Join(", ", left)}");
        }
        Assert.Empty(bad);
    }

    /// <summary>SI-02: --email only when one is expected; the address is reported once.</summary>
    [Fact]
    public async Task test_SI02_emailArgumentOnlyWhenExpectedAndAddressOnce()
    {
        var (claude, seen, _) = Fake(new() { Sleep = 1, Addresses = 2 });
        foreach (var (expected, want) in new[] { ((string?)"me@example.com", "auth login --claudeai --email me@example.com"), (null, "auth login --claudeai") })
        {
            var reports = 0;
            await Run(claude, expected, started: () => Interlocked.Increment(ref reports));
            Assert.Equal(want, string.Join(' ', File.ReadAllLines(Path.Combine(seen, "args"))));
            Assert.Equal(1, reports);
        }
    }

    private string Leftover(string name, double minutes)
    {
        var dir = Directory.CreateDirectory(Path.Combine(app.SignInFolder, name)).FullName;
        Made.File(Path.Combine(dir, ".credentials.json"), Made.Login());
        Directory.SetCreationTimeUtc(dir, DateTime.UtcNow.AddMinutes(-minutes));
        return dir;
    }

    /// <summary>SI-04: the sweep takes folders older than 20 min (id names only).</summary>
    [Fact]
    public async Task test_SI04_sweepRemovesOnlyOldLeftoversAndTheirItems()
    {
        string a = Leftover(Json.Id(Guid.NewGuid()), 21), b = Leftover(Json.Id(Guid.NewGuid()), 19), notes = Leftover("notes", 60);
        var e = await Assert.ThrowsAsync<SignInException>(() => Run(Fake(new() { Exit = 1 }).Claude));
        Assert.Equal((SignInFault.Exited, 1), (e.Fault, e.ExitCode));
        Assert.False(Directory.Exists(a));
        Assert.True(File.Exists(Path.Combine(b, ".credentials.json")));
        Assert.True(Directory.Exists(notes));
    }

    /// <summary>Makes a folder impossible to delete until the returned action runs.</summary>
    private Action Block(string dir)
    {
        var kept = Directory.CreateDirectory(Path.Combine(dir, "kept")).FullName;
        var file = Path.Combine(kept, "held");
        File.WriteAllText(file, "x");
        Action undo;
        if (OperatingSystem.IsWindows())
        {
            var held = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.None);
            undo = held.Dispose;
        }
        else
        {
            File.SetUnixFileMode(kept, UnixFileMode.UserRead | UnixFileMode.UserExecute);
            undo = () => { if (!OperatingSystem.IsWindows() && Directory.Exists(kept)) File.SetUnixFileMode(kept, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute); };
        }
        unblock.Add(undo);
        return undo;
    }

    /// <summary>SI-05 and SI-08: a refused delete keeps the sign-in folder only until a later sweep can take it.</summary>
    [Fact]
    public async Task test_SI05_SI08_refusedDeleteIsRetriedLater()
    {
        var (claude, seen, _) = Fake(new() { Sleep = 1 });
        await Run(claude);
        Assert.Empty(app.Leftovers());

        Action? undo = null;
        await Run(claude, started: () => undo = Block(File.ReadAllText(Path.Combine(seen, "config-dir"))));
        var dir = Assert.Single(Directory.GetDirectories(app.SignInFolder));
        undo!();
        Directory.SetCreationTimeUtc(dir, DateTime.UtcNow.AddMinutes(-21));
        app.SignIn.SweepLeftovers();
        Assert.Empty(app.Leftovers());
    }
}
