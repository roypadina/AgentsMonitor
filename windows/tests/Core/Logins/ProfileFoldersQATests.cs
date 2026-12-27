using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests.Logins;

/// <summary>Port of `ProfileFoldersQATests.swift`. PF-05 (two Keychain items for one folder) has no Windows counterpart: there is one file.</summary>
public sealed class ProfileFoldersQATests : IDisposable
{
    private readonly LoginApp app = new();
    public void Dispose() => app.Dispose();

    /// <summary>PF-02: a real-size epoch (a value counts as milliseconds only above 1e12).</summary>
    [Fact]
    public void test_PF02_loginStatusReadsNoneLiveOrStaleToTheSecond()
    {
        const double sec = 1_800_000_000;
        var now = Json.FromEpoch(sec);
        LoginStatus Status(string json) => ClaudeProfiles.StatusOf(LocalLogin.Claude((JsonObject)Json.Parse(json)!), now);
        LoginStatus One(double expiry) => Status(Made.Login(expiresAt: expiry));
        Assert.Equal(LoginStatus.Live, One(sec + 1));
        Assert.Equal(LoginStatus.Stale, One(sec));
        Assert.Equal(LoginStatus.Stale, One(sec - 1));
        Assert.Equal(LoginStatus.Live, One((sec + 1) * 1000));
        Assert.Equal(LoginStatus.Stale, One(sec * 1000));
        Assert.Equal(LoginStatus.Stale, One((sec - 1) * 1000));
        Assert.Equal(LoginStatus.None, Status(Made.Login(access: "", refresh: "", expiresAt: 0)));
        // A setup-token profile's rewritten sign-in looks like a live login.
        Assert.Equal(LoginStatus.Live, Status(Made.Login(access: "qa-fake-setup", refresh: "", expiresAt: (sec + 3600) * 1000)));
    }

    private void Profile(string name, string? email)
    {
        Directory.CreateDirectory(app.In(name));
        if (email is not null) Made.File(app.In(name, ".claude.json"), Made.Profile(email));
    }

    /// <summary>PF-01: ~\.claude first, then used ~\.claude-* by name, each with its email.</summary>
    [Fact]
    public async Task test_PF01_listIsDefaultFirstThenUsedFoldersByName()
    {
        Profile(".claude-zeta", "z@example.com");
        Profile(".claude-alpha", "a@example.com");
        Profile(".claude", null);
        Made.File(app.In(".claude.json"), Made.Profile("main@example.com"));
        var all = await app.Profiles.Discover();
        Assert.Equal([".claude", ".claude-alpha", ".claude-zeta"], all.Select(p => Path.GetFileName(p.Path)));
        Assert.Equal(["main@example.com", "a@example.com", "z@example.com"], all.Select(p => p.Email));
        Directory.Delete(app.In(".claude"), true);
        Assert.Equal([".claude-alpha", ".claude-zeta"], (await app.Profiles.Discover()).Select(p => Path.GetFileName(p.Path)));
    }

    /// <summary>PF-03: a denied read is not "no login".</summary>
    [Fact]
    public async Task test_PF03_deniedKeychainReadIsNotNoLogin()
    {
        var dir = app.In(".claude-x");
        using var refused = Refused.File(Made.File(Path.Combine(dir, ".credentials.json"), Made.Login()));
        Assert.NotEqual(LoginStatus.None, await app.Profiles.Status(dir));
        Assert.Equal(LoginStatus.None, await app.Profiles.Status(app.In(".claude-none")));
    }

    /// <summary>PF-04: install places before PATH.</summary>
    [Fact]
    public void test_PF04_claudeIsFoundInInstallPlacesBeforePath()
    {
        var path = app.In("pathdir");
        string a = Made.File(app.In(".local", "bin", "claude.exe"), ""), b = Made.File(app.In(".claude", "local", "claude.exe"), ""),
            c = Made.File(Path.Combine(path, "claude.exe"), "");
        Assert.Equal(a, app.SignIn.FindClaude(path, null));
        File.Delete(a);
        Assert.Equal(b, app.SignIn.FindClaude(path, null));
        File.Delete(b);
        Assert.Equal(c, app.SignIn.FindClaude(path, null));
        File.Delete(c);
        // Never a .cmd, never a name that only begins the same way.
        Made.File(Path.Combine(path, "claude.cmd"), "");
        Made.File(Path.Combine(path, "claude"), "");
        Assert.Null(app.SignIn.FindClaude(path, null));
        // The desktop app's alias of the same name.
        var apps = app.In("WindowsApps");
        Made.File(Path.Combine(apps, "claude.exe"), "");
        Assert.Null(app.SignIn.FindClaude(apps, null));
        // Beside an npm install.
        var npm = Made.File(Path.Combine(path, "node_modules", "@anthropic-ai", "claude-code", "bin", "claude.exe"), "");
        Assert.Equal(npm, app.SignIn.FindClaude(path, null));
    }
}

/// <summary>A file that cannot be opened for reading until disposed.</summary>
internal sealed class Refused : IDisposable
{
    private readonly Action undo;
    private Refused(Action undo) => this.undo = undo;
    public void Dispose() => undo();

    public static Refused File(string path)
    {
        if (OperatingSystem.IsWindows()) return new(new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None).Dispose);
        System.IO.File.SetUnixFileMode(path, UnixFileMode.None);
        return new(() => { if (!OperatingSystem.IsWindows()) System.IO.File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite); });
    }
}
