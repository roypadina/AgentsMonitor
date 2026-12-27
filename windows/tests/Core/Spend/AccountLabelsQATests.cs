namespace AgentsMonitor.Tests;

public sealed class AccountLabelsQATests : IDisposable
{
    private readonly TestDirs dirs = new();
    private readonly Account claudeCode;
    private readonly Account codex;
    private readonly Account own = new() { Name = "acct#1", Kind = new AccountKind.Remote() };

    public AccountLabelsQATests()
    {
        var home = dirs.Home();
        claudeCode = new Account { Name = "cc@example.com", Kind = new AccountKind.Local(Path.Combine(home.UserHome, ".claude")) };
        codex = new Account { Name = "codex@example.com", Kind = new AccountKind.Local(Path.Combine(home.UserHome, ".codex")), Provider = Provider.Codex };
    }

    public void Dispose() => dirs.Dispose();

    private static AccountState.Ok Ok() => new(new UsageSnapshot([], null, SpendStore.Now));

    [Fact]
    public void TestSt02LabelsAndSignInAgainLinkByKindAndState()
    {
        (string Label, Account Account)[] kinds = [("Claude Code login", claudeCode), ("Codex login", codex), ("Own login", own)];
        (string Label, AccountState State)[] states =
        [
            ("needsCredentialsRepaste", new AccountState.NeedsSignIn()), ("needsReauth", new AccountState.NeedsReauth()),
            ("keychainDenied", new AccountState.Denied()), ("notLoggedIn", new AccountState.NotLoggedIn()), ("ok", Ok())
        ];

        foreach (var (label, account) in kinds)
        {
            Assert.Equal(label, AccountChanges.LoginLabel(account));
            foreach (var (stateLabel, state) in states)
            {
                bool expected = stateLabel == "needsCredentialsRepaste" ||
                    (label == "Claude Code login" && stateLabel is "needsReauth" or "notLoggedIn") ||
                    (label == "Own login" && stateLabel is "keychainDenied" or "notLoggedIn");  // more than the Mac: PORTING.md
                Assert.True(Words.OffersSignInAgain(account, state) == expected, $"link {label} {stateLabel}");
            }
        }

        Assert.Equal("Credentials expired", Words.CompactNote(own, new AccountState.NeedsSignIn())?.Text);
        Assert.Equal("Login token expired — open Claude Code in this profile", Words.CompactNote(claudeCode, new AccountState.NeedsReauth())?.Text);
        Assert.Equal("Login token expired — run codex in this profile", Words.CompactNote(codex, new AccountState.NeedsReauth())?.Text);
        Assert.Equal("Can't open the saved login", Words.CompactNote(claudeCode, new AccountState.Denied())?.Text);
        Assert.Equal("Not logged in", Words.CompactNote(claudeCode, new AccountState.NotLoggedIn())?.Text);
    }

    [Fact]
    public void TestSt04ClaudeCodeLoginThatRanOutOffersSignIn()
    {
        Assert.True(Words.OffersSignInAgain(claudeCode, new AccountState.NeedsReauth()));
        Assert.True(Words.OffersSignInAgain(claudeCode, new AccountState.NotLoggedIn()));
        Assert.False(Words.OffersSignInAgain(codex, new AccountState.NeedsReauth()));
        (string Label, AccountState State)[] others = [("ok", Ok()), ("keychainDenied", new AccountState.Denied())];
        foreach (var (label, state) in others)
            Assert.False(Words.OffersSignInAgain(claudeCode, state), label);
    }

    [Fact]
    public void TestSt06AccountMenuOffersSignInAgainForClaudeAccountsOnly()
    {
        var accounts = new[] { own, claudeCode, codex };
        Assert.Equal(new[] { true, true, false }, accounts.Select(SignInFlow.OffersSignInAgainInMenu));
    }

    [Fact]
    public void TestSt07PastedLoginTurnsAClaudeCodeLoginIntoAnOwnLogin()
    {
        Account[] before = [own, claudeCode];
        var again = AccountChanges.SavedList(claudeCode.Id, claudeCode.Id, before);
        var add = AccountChanges.SavedList(null, Guid.NewGuid(), before);
        Assert.Equal(before.Select(account => account.Id), again.Select(account => account.Id));
        Assert.Equal(new AccountKind.Remote(), again[1].Kind);
        Assert.Equal(own, again[0]);
        Assert.Equal(3, add.Count);
        Assert.Equal(new AccountKind.Remote(), add[2].Kind);
        Assert.Equal("Claude Account (other computer)", add[2].Name);
        Assert.Equal(before, add.Take(2));
    }
}
