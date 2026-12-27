namespace AgentsMonitor.Tests;

public sealed class AccountStatesQATests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1_798_300_000);

    [Fact]
    public void ST01ExpiredLoginStateDependsOnKind()
    {
        using var dirs = new TestDirs();
        var local = new Account { Name = "L", Kind = new AccountKind.Local(Path.Combine(dirs.Home().UserHome, ".claude")) };
        var own = new Account { Name = "X", Kind = new AccountKind.Remote() };
        (Exception Error, AccountState Local, AccountState Own)[] rows = [
            (new UsageException(UsageFault.Unauthorized), new AccountState.NeedsReauth(), new AccountState.NeedsSignIn()),
            (new CredentialException(CredentialFault.NotFound), new AccountState.NotLoggedIn(), new AccountState.NotLoggedIn()),
            (new CredentialException(CredentialFault.Denied), new AccountState.Denied(), new AccountState.Denied()),
            (new CredentialException(CredentialFault.RefreshFailed, 401), new AccountState.NeedsSignIn(), new AccountState.NeedsSignIn()),
            (new CredentialException(CredentialFault.BadPayload), new AccountState.Failed("Can't read the saved login"), new AccountState.Failed("Can't read the saved login")),
        ];
        foreach (var (error, localState, ownState) in rows)
        {
            Assert.Equal(localState, AppStore.StateForError(error, local, Now));
            Assert.Equal(ownState, AppStore.StateForError(error, own, Now));
        }
    }

    [Fact]
    public async Task ST08McpOnlyItemIsNotALogin()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var clock = new TestClock(Now);
        var profiles = new ClaudeProfiles(home, new LoginFiles(home, clock), clock);
        var stop = TestContext.Current.CancellationToken;
        const string mcp = """{"mcpOAuth":{"srv":{"accessToken":"qa-fake-mcp"}}}""";
        const string live = """{"claudeAiOauth":{"accessToken":"qa-fake-access","refreshToken":"qa-fake-refresh","expiresAt":2000000000000}}""";
        const string blank = """{"claudeAiOauth":{"accessToken":"","refreshToken":"","expiresAt":0}}""";
        var mcpOnly = Folder(".claude-mcp", mcp);
        var missing = Folder(".claude-missing", null);
        var mcpAndLive = Folder(".claude-live", mcp[..^1] + "," + live[1..]);
        var expired = Folder(".claude-blank", blank);

        Assert.Equal(CredentialFault.NotFound, (await profiles.Login(mcpOnly, false, stop))?.Fault);
        Assert.Null(await profiles.Login(missing, false, stop));
        Assert.Equal(new LocalLogin("qa-fake-access", 2_000_000_000_000), await profiles.Login(mcpAndLive, false, stop));
        var kept = await profiles.Login(expired, false, stop);
        Assert.Equal(new LocalLogin("", 0), kept);
        Assert.True(kept?.Expired(Now));

        string Folder(string name, string? json)
        {
            var folder = Path.Combine(home.UserHome, name);
            Directory.CreateDirectory(folder);
            if (json is null) return folder;
            var path = ClaudeProfiles.LoginFile(folder);
            File.WriteAllText(path, json);
            File.SetLastWriteTimeUtc(path, Now.AddMinutes(-1).UtcDateTime);
            return folder;
        }
    }

    [Fact]
    public void ST05ServerSideRefreshFailureDoesNotAskToSignInAgain()
    {
        var own = new Account { Name = "X", Kind = new AccountKind.Remote() };
        int[] codes = [503, 429, 400, 401];
        // What `CredentialStore` throws for each answer of the renewal.
        var states = codes.Select(code => AppStore.StateForError(code is 400 or 401
            ? new CredentialException(CredentialFault.RefreshFailed, code)
            : new UsageException(code == 429 ? UsageFault.RateLimited : UsageFault.Http, code), own, Now)).ToArray();

        Assert.Multiple(
            () => Assert.NotEqual(new AccountState.NeedsSignIn(), states[0]),
            () => Assert.NotEqual(new AccountState.NeedsSignIn(), states[1]),
            () => Assert.Equal(new AccountState.NeedsSignIn(), states[2]),
            () => Assert.Equal(new AccountState.NeedsSignIn(), states[3]));
    }
}
