namespace AgentsMonitor.Tests;

public sealed class SheetRowsQATests
{
    [Fact]
    public void SH01RowOffersActionsByLoginStatus()
    {
        LoginStatus?[] statuses = [null, LoginStatus.None, LoginStatus.Stale, LoginStatus.Live];
        foreach (var status in statuses)
            Assert.Equal([RowAction.Added], AccountChanges.RowActions(status, added: true));
        Assert.Equal([RowAction.Spinner], AccountChanges.RowActions(null, added: false));
        Assert.Equal([RowAction.Add, RowAction.SignIn], AccountChanges.RowActions(LoginStatus.Stale, added: false));
        Assert.Equal([RowAction.SignIn], AccountChanges.RowActions(LoginStatus.None, added: false));
    }

    [Fact]
    public void SH02LiveFolderOffersAddOnly() =>
        Assert.Equal([RowAction.Add], AccountChanges.RowActions(LoginStatus.Live, added: false));

    [Fact]
    public void SH03FolderCountsAsAddedByPathOrEmail()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home().UserHome;
        var folder = new ClaudeProfile(Path.Combine(home, ".claude-work"), "me@example.com");
        var noEmail = folder with { Email = null };
        var local = new Account { Name = "x", Kind = new AccountKind.Local(folder.Path) };
        var otherLocal = new Account { Name = "y", Kind = new AccountKind.Local(Path.Combine(home, ".claude-other")) };
        var noPolledEmails = new Dictionary<Guid, string>();
        var polledEmails = new Dictionary<Guid, string> { [otherLocal.Id] = "me@example.com" };
        (ClaudeProfile Profile, Account[] Accounts, Dictionary<Guid, string> Emails, bool Added)[] rows = [
            (folder, [local], noPolledEmails, true),
            (folder, [Own("ME@example.com")], noPolledEmails, true),
            (folder, [Own("acct#1", "me@example.com")], noPolledEmails, true),
            (folder, [otherLocal], polledEmails, true),
            (folder, [Own("me@example.com", provider: Provider.Codex)], noPolledEmails, false),
            (folder, [Own("acct#1")], noPolledEmails, false),
            (folder, [Own("other@example.com")], noPolledEmails, false),
            (noEmail, [Own("me@example.com"), otherLocal], polledEmails, false),
            (noEmail, [local], noPolledEmails, true),
        ];
        foreach (var (profile, accounts, emails, added) in rows)
            Assert.Equal(added, AccountChanges.IsAdded(profile, accounts, emails));
    }

    [Fact]
    public void SH04AddMakesClaudeCodeLoginNamedByEmailOrFolder()
    {
        using var dirs = new TestDirs();
        var path = Path.Combine(dirs.Home().UserHome, ".claude-work");
        var withEmail = AccountChanges.NewLocalAccount(new ClaudeProfile(path, "me@example.com"));
        var without = AccountChanges.NewLocalAccount(new ClaudeProfile(path, null));
        foreach (var account in new[] { withEmail, without })
        {
            Assert.Equal(new AccountKind.Local(path), account.Kind);
            Assert.Equal(Provider.Claude, account.Provider);
            Assert.Null(account.LoginEmail);
        }
        Assert.Equal("me@example.com", withEmail.Name);
        Assert.Equal(".claude-work", without.Name);
    }

    [Fact]
    public void SH05AddDoesNotSilentlyAddASecondAccount()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home().UserHome;
        var accounts = RealShapeAccounts(home);
        var folder = new ClaudeProfile(Path.Combine(home, ".claude-p3"), "p3@example.com");
        var withEmails = accounts.Select((a, i) => IsOwnClaude(a) ? a with { LoginEmail = $"own{i}@example.com" } : a).ToArray();

        var plan = AccountChanges.PlanAdd(folder, accounts);
        var empty = AccountChanges.PlanAdd(folder, []);
        var other = AccountChanges.PlanAdd(folder, withEmails);
        var nothingToName = AccountChanges.PlanAdd(folder with { Email = null }, accounts);

        var candidates = Assert.IsType<AddPlan.AskWhich>(plan).Candidates;
        Assert.True(accounts.Where(IsOwnClaude).Select(a => a.Id).ToHashSet().SetEquals(candidates));
        foreach (var add in new[] { empty, other, nothingToName })
            Assert.Equal(new AccountKind.Local(folder.Path), Assert.IsType<AddPlan.Add>(add).Account.Kind);
    }

    [Fact]
    public void SH06AddAnswerRecordsTheEmailOnTheExistingAccountOrAddsTheFolder()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home().UserHome;
        var accounts = RealShapeAccounts(home);
        var folder = new ClaudeProfile(Path.Combine(home, ".claude-p3"), "p3@example.com");
        var plan = AccountChanges.PlanAdd(folder, accounts);
        var third = accounts.First(a => a.Name == "acct#3");

        var picked = AccountChanges.ApplyAdd(plan, new AccountChoice.Existing(third.Id), accounts, folder.Email);
        var added = AccountChanges.ApplyAdd(plan, new AccountChoice.NewAccount(), accounts, folder.Email);
        var cancel = AccountChanges.ApplyAdd(plan, new AccountChoice.Cancel(), accounts, folder.Email);

        Assert.Equal(accounts.Select(a => a.Id), picked?.Select(a => a.Id));
        var existing = picked?.First(a => a.Id == third.Id);
        Assert.Equal("p3@example.com", existing?.LoginEmail);
        Assert.Equal(new AccountKind.Remote(), existing?.Kind);
        Assert.Equal(1, picked?.Count(a => a.LoginEmail is not null));
        Assert.Equal(accounts.Length + 1, added?.Count);
        Assert.Equal(new AccountKind.Local(folder.Path), added?.Last().Kind);
        Assert.Null(cancel);
    }

    private static Account Own(string name, string? login = null, Provider provider = Provider.Claude) =>
        new() { Name = name, Kind = new AccountKind.Remote(), LoginEmail = login, Provider = provider };

    private static bool IsOwnClaude(Account account) => account.Kind is AccountKind.Remote && account.Provider == Provider.Claude;

    private static Account[] RealShapeAccounts(string home) => [
        new Account { Name = "me@example.com", Kind = new AccountKind.Local(Path.Combine(home, ".claude")) },
        .. Enumerable.Range(1, 6).Select(n => Own($"acct#{n}")),
        new Account { Name = "codex@example.com", Kind = new AccountKind.Local(Path.Combine(home, ".codex")), Provider = Provider.Codex },
    ];
}
