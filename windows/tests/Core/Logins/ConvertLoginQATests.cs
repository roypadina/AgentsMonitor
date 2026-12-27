namespace AgentsMonitor.Tests.Logins;

/// <summary>Port of `ConvertLoginQATests.swift` and `AccountRemovalQATests.swift`.</summary>
public sealed class ConvertLoginQATests : IDisposable
{
    private readonly LoginApp app = new();
    public void Dispose() => app.Dispose();

    [Fact]
    public void test_CV01_switchIsRefusedWarnedOrPlainlyConfirmedByStatus()
    {
        Assert.Equal(new ConvertPlan.Refuse(), AccountChanges.PlanConvert(LoginStatus.None));
        Assert.Equal(new ConvertPlan.Confirm(true), AccountChanges.PlanConvert(LoginStatus.Stale));
        Assert.Equal(new ConvertPlan.Confirm(false), AccountChanges.PlanConvert(LoginStatus.Live));
    }

    [Fact]
    public void test_CV02_switchKeepsIdAndSettingsAndDeletesNothing()
    {
        var x = new Account { Name = "Work", Kind = new AccountKind.Remote(), DesktopAlerts = false, NtfyTopicOverride = "qa-topic", Placement = Placement.Popover, LoginEmail = "x@example.com" };
        var moved = AccountChanges.Converted(x, app.In(".claude-work"));
        Assert.Equal(x with { Kind = new AccountKind.Local(app.In(".claude-work")) }, moved);
    }

    /// <summary>CV-03: a folder of another email still gets the plain confirm.</summary>
    [Fact]
    public async Task test_CV03_switchIsOfferedForAFolderOfAnotherEmail()
    {
        var (x, folder) = Own(email: "b@example.com");
        app.List.ProbeAnswer = new AccountState.Ok(new([], null, DateTimeOffset.UtcNow));
        await app.Changes().UseClaudeCodeLogin(x, folder);
        var asked = Assert.Single(app.Questions.Asked);
        Assert.Contains("b@example.com", asked.Text);
        Assert.DoesNotContain("hasn't refreshed", asked.Text);
    }

    [Fact]
    public void test_CV04_switchHappensOnlyAfterOneGoodRead()
    {
        AccountState[] failing = [new AccountState.NeedsReauth(), new AccountState.Denied(), new AccountState.NotLoggedIn(),
            new AccountState.RateLimited(DateTimeOffset.UtcNow.AddSeconds(60)), new AccountState.Failed("HTTP 500")];
        Assert.All(failing, s => Assert.False(AccountChanges.ConvertAfterProbe(s)));
        Assert.True(AccountChanges.ConvertAfterProbe(new AccountState.Ok(new([], null, DateTimeOffset.UtcNow))));
    }

    [Fact]
    public void test_CV05_onlyAGoodReadSwitches() =>
        Assert.False(AccountChanges.ConvertAfterProbe(new AccountState.Stale(new([], null, DateTimeOffset.UtcNow), "HTTP 500")));

    private (Account Account, string Folder) Own(string email = "x@example.com")
    {
        var folder = app.In(".claude-work");
        Made.File(Path.Combine(folder, ".credentials.json"), Made.Login(expiresAt: 4_000_000_000));
        Made.File(Path.Combine(folder, ".claude.json"), Made.Profile(email));
        var x = new Account { Name = "Work", Kind = new AccountKind.Remote(), LoginEmail = "x@example.com" };
        app.List.List = [x];
        app.Secrets.Inner.Write(CredentialStore.SecretName(x.Id), System.Text.Encoding.UTF8.GetBytes(Made.Login()));
        return (x, folder);
    }

    /// <summary>A cached answer of the folder is no proof: only the probe's read from the server is.</summary>
    [Fact]
    public async Task conversionNeverTrustsTheSharedCache()
    {
        var (x, folder) = Own();
        SharedUsageCache.Write(new(Json.Epoch(DateTimeOffset.UtcNow), "{\"limits\":[]}"), SharedUsageCache.File(folder, app.Home));
        app.List.ProbeAnswer = new AccountState.NeedsReauth();
        await app.Changes().UseClaudeCodeLogin(x, folder);
        Assert.Single(app.List.Probed);
        Assert.Equal([x], app.List.List);
        Assert.Single(app.Questions.Told);
        Assert.Empty(app.Secrets.Deleted);
    }

    [Fact]
    public async Task goodProbeSwitchesAndKeepsTheOwnLogin()
    {
        var (x, folder) = Own();
        app.List.ProbeAnswer = new AccountState.Ok(new([], null, DateTimeOffset.UtcNow));
        await app.Changes().UseClaudeCodeLogin(x, folder);
        Assert.Equal(new AccountKind.Local(folder), Assert.Single(app.List.List).Kind);
        Assert.Empty(app.Secrets.Deleted);
    }

    [Fact]
    public async Task anotherSignInDuringTheCheckKeepsTheOwnLogin()
    {
        var (x, folder) = Own();
        app.List.ProbeAnswer = new AccountState.Ok(new([], null, DateTimeOffset.UtcNow));
        app.List.OnProbe = () => Made.File(Path.Combine(folder, ".claude.json"), Made.Profile("someone-else@example.com"));
        await app.Changes().UseClaudeCodeLogin(x, folder);
        Assert.Equal([x], app.List.List);
    }

    [Fact]
    public async Task RemovingAsksFirstAndCancelChangesNothing()
    {
        var own = new Account { Name = "acct#1", Kind = new AccountKind.Remote() };
        app.List.List = [own];
        app.Questions.Answer = false;
        await app.Changes().Remove(own);
        Assert.Equal([own], app.List.List);
        Assert.Empty(app.Secrets.Deleted);
        Assert.Contains("deletes the login", Assert.Single(app.Questions.Asked).Text);
    }

    /// <summary>AC-04: removing a Claude account deletes the login the app stored for it; a Codex account has none.</summary>
    [Fact]
    public async Task test_AC04_removingAnOwnLoginAlsoRemovesItsKeychainItem()
    {
        var own = new Account { Name = "acct#1", Kind = new AccountKind.Remote() };
        var local = new Account { Name = "me@example.com", Kind = new AccountKind.Local(app.In(".claude")) };
        var codex = new Account { Name = "codex", Kind = new AccountKind.Local(app.In(".codex")), Provider = Provider.Codex };
        app.List.List = [own, local, codex];
        foreach (var account in app.List.List.ToArray()) await app.Changes().Remove(account);
        Assert.Empty(app.List.List);
        Assert.Equal([CredentialStore.SecretName(own.Id), CredentialStore.SecretName(local.Id)], app.Secrets.Deleted);
    }
}
