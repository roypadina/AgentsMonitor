using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests.Logins;

/// <summary>Port of `ClaudeSignInTests.swift`. The Keychain item of the Mac is the `.credentials.json` in the throwaway folder here.</summary>
public sealed class ClaudeSignInTests : IDisposable
{
    private readonly LoginApp app = new();
    public void Dispose() => app.Dispose();

    private static CancellationToken Stop => TestContext.Current.CancellationToken;
    private Task<SignInResult> Run(string claude, string? email, Action? started = null, double seconds = 600, CancellationToken? cancel = null) =>
        app.SignIn.Run(claude, email, TimeSpan.FromSeconds(seconds), started ?? (() => { }), cancel ?? Stop);

    private string Claude(FakeClaude fake, out string seen)
    {
        seen = app.Install(fake);
        return app.In(".local", "bin", "claude.exe");
    }

    private static LocalLogin? Login(string json) => LocalLogin.Claude((JsonObject)Json.Parse(json)!);

    [Fact]
    public void testLoginStatus()
    {
        var now = Json.FromEpoch(1_000_000);
        LoginStatus Status(string? json) => ClaudeProfiles.StatusOf(json is null ? null : Login(json), now);
        Assert.Equal(LoginStatus.None, Status(null));
        Assert.Equal(LoginStatus.None, Status(Made.McpOnly()));
        Assert.Equal(LoginStatus.None, Status(Made.Login(access: "", refresh: "", expiresAt: 0)));
        Assert.Equal(LoginStatus.Live, Status(Made.Login(expiresAt: 2_000_000_000)));
        Assert.Equal(LoginStatus.Stale, Status(Made.Login(expiresAt: 999_000)));
        Assert.Equal(LoginStatus.Live, Status(Made.Login(expiresAt: null)));
        // The Mac's "freshest of two Keychain items" has no Windows counterpart: there is one file.
    }

    [Fact]
    public async Task testDiscoverFindsUsedProfilesOnly()
    {
        Directory.CreateDirectory(app.In(".claude"));
        Made.File(app.In(".claude-work", ".claude.json"), Made.Profile("me@example.com"));
        Directory.CreateDirectory(app.In(".claude-store"));  // no .claude.json
        Made.File(app.In(".claude-notadir"), "{}");
        var found = await app.Profiles.Discover();
        Assert.Equal([app.In(".claude"), app.In(".claude-work")], found.Select(p => p.Path));
        Assert.Equal("me@example.com", found[^1].Email);
        Assert.Null(found[0].Email);
    }

    [Fact]
    public void testFindClaudePrefersUserInstall()
    {
        var claude = Made.File(app.In(".local", "bin", "claude.exe"), "");
        Assert.Equal(claude, app.SignIn.FindClaude());
    }

    [Fact]
    public void testSignInURLAndLoginOnly()
    {
        var text = "Opening browser to sign in…\nIf the browser didn't open, visit:\nhttps://claude.ai/oauth/authorize?code=true&login_hint=a%40b.c\nPaste code here if prompted > ";
        Assert.Equal("claude.ai", new Uri(ClaudeSignIn.SignInUrl(text)!).Host);
        Assert.Null(ClaudeSignIn.SignInUrl("Opening browser"));
        var kept = CredentialStore.LoginOnly((JsonObject)Json.Parse(Made.Login(mcp: true))!)!;
        Assert.Equal(["claudeAiOauth"], kept.Select(p => p.Key));
        Assert.Null(CredentialStore.LoginOnly((JsonObject)Json.Parse(Made.Login(refresh: ""))!));
    }

    [Fact]
    public async Task testRunCopiesLoginAndCleansUp()
    {
        var claude = Claude(new() { Email = "Me@Example.com", Login = Made.Login(mcp: true) }, out var seen);
        var started = 0;
        var result = await Run(claude, "me@example.com", () => Interlocked.Increment(ref started));

        Assert.Equal("Me@Example.com", result.Email);
        Assert.Equal(["claudeAiOauth"], result.Login.Select(p => p.Key));
        Assert.Equal(1, started);
        var dir = File.ReadAllText(Path.Combine(seen, "config-dir"));
        Assert.StartsWith(app.SignInFolder + Path.DirectorySeparatorChar, dir);
        Assert.False(Directory.Exists(dir));
        Assert.Equal(["auth", "login", "--claudeai", "--email", "me@example.com"], File.ReadAllLines(Path.Combine(seen, "args")));
        var names = File.ReadAllLines(Path.Combine(seen, "env-names"));
        Assert.DoesNotContain("CLAUDE_CODE_OAUTH_TOKEN", names);
        Assert.DoesNotContain("ANTHROPIC_API_KEY", names);
    }

    [Fact]
    public async Task testWrongAccountIsRefusedAndCleanedUp()
    {
        var claude = Claude(new() { Email = "other@example.com" }, out _);
        var e = await Assert.ThrowsAsync<SignInException>(() => Run(claude, "me@example.com"));
        Assert.Equal(SignInFault.WrongAccount, e.Fault);
        Assert.Equal("other@example.com", e.Email);
        Assert.Empty(app.Leftovers());
    }

    [Fact]
    public async Task testFailedOrEmptyLoginThrows()
    {
        var exited = await Assert.ThrowsAsync<SignInException>(() => Run(Claude(new() { Email = "a@b.c", Exit = 1, Login = null }, out _), null));
        Assert.Equal((SignInFault.Exited, 1), (exited.Fault, exited.ExitCode));
        var empty = await Assert.ThrowsAsync<SignInException>(() => Run(Claude(new() { Email = "a@b.c", Login = null }, out _), null));
        Assert.Equal(SignInFault.NoLogin, empty.Fault);
    }

    [Fact]
    public async Task testCancelStopsTheRunAndSweepsLeftovers()
    {
        var leftover = Directory.CreateDirectory(Path.Combine(app.SignInFolder, Json.Id(Guid.NewGuid()))).FullName;
        Directory.SetCreationTimeUtc(leftover, DateTime.UtcNow - ClaudeSignIn.LeftoverAge - TimeSpan.FromSeconds(60));
        var running = Directory.CreateDirectory(Path.Combine(app.SignInFolder, Json.Id(Guid.NewGuid()))).FullName;  // another sheet's sign-in
        var claude = Claude(new() { Email = "a@b.c", Sleep = 30 }, out _);
        using var cancel = new CancellationTokenSource();
        var task = Run(claude, null, () => cancel.CancelAfter(100), cancel: cancel.Token);
        var e = await Assert.ThrowsAsync<SignInException>(() => task);
        Assert.Equal(SignInFault.Cancelled, e.Fault);
        Assert.False(Directory.Exists(leftover));
        Assert.Equal([Path.GetFileName(running)], app.Leftovers());
    }

    /// <summary>Today's saved accounts have no `loginEmail`: they must still decode.</summary>
    [Fact]
    public void testAccountLoginEmailRoundTrip()
    {
        var account = Account.Read(Json.Parse("""{"id":"1C5FEF4A-2C34-4C1E-98AC-393CAE9BD057","name":"side","kind":{"remote":{}},"provider":"claude"}"""))!;
        Assert.IsType<AccountKind.Remote>(account.Kind);
        Assert.Null(account.LoginEmail);
        var again = Account.Read((account with { LoginEmail = "me@example.com" }).Write())!;
        Assert.Equal("me@example.com", again.LoginEmail);
        Assert.Equal(account.Id, again.Id);
    }

    [Fact]
    public async Task testTimeout()
    {
        var claude = Claude(new() { Email = "a@b.c", Sleep = 30 }, out _);
        var e = await Assert.ThrowsAsync<SignInException>(() => Run(claude, null, seconds: 0.5));
        Assert.Equal(SignInFault.TimedOut, e.Fault);
    }
}
