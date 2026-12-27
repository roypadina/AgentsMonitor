namespace AgentsMonitor.Tests.Logins;

/// <summary>Sign-in faults found in two reviews of the Windows app.</summary>
public sealed class SignInReviewTests : IDisposable
{
    private readonly List<IDisposable> open = [];
    public void Dispose() => open.ForEach(o => o.Dispose());

    private LoginApp App()
    {
        var app = new LoginApp();
        open.Add(app);
        return app;
    }

    private static Account Own(string name) => new() { Name = name, Kind = new AccountKind.Remote(), LoginEmail = "x@example.com" };

    [Fact]
    public async Task theSameLoginIsNotSavedForASecondAccount()
    {
        var app = App();
        var changes = app.Changes();
        Assert.Null(await changes.SavePasted(null, Made.Login()));
        var first = Assert.Single(app.List.List);

        Assert.Contains($"“{first.Name}”", await changes.SavePasted(null, Made.Login()));
        Assert.Single(app.List.List);
        Assert.Single(app.Secrets.Written);

        Assert.Null(await changes.SavePasted(first.Id, Made.Login()));
    }

    [Fact]
    public async Task theLoginOfTheChosenConfigFolderIsRefused()
    {
        var app = App();
        var folder = app.In("work profile");  // with a made-up home, only one right in it counts
        Made.File(Path.Combine(folder, ".credentials.json"), Made.Login());
        Made.File(Path.Combine(folder, ".claude.json"), Made.Profile("x@example.com"));
        var before = Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR");
        Environment.SetEnvironmentVariable("CLAUDE_CONFIG_DIR", folder);
        try { Assert.NotNull(await app.Changes().SavePasted(null, Made.Login())); }
        finally { Environment.SetEnvironmentVariable("CLAUDE_CONFIG_DIR", before); }
        Assert.Empty(app.Secrets.Written);
        Assert.Empty(app.List.List);
    }

    /// <summary>A `claude` that has ended with a login; Cancel arrives just after, while its files are read.</summary>
    private sealed class EndsThenCancel : IProcessStarter, IRunningProcess
    {
        public Action? Cancel { get; set; }
        public Task<int> Exited => Task.FromResult(0);
        public void Stop() { }
        public void Dispose() => Cancel!();
        public IRunningProcess Start(string exe, IReadOnlyList<string> arguments, IReadOnlyDictionary<string, string> environment, Action<string> output)
        {
            var dir = environment["CLAUDE_CONFIG_DIR"];
            Made.File(Path.Combine(dir, ".claude.json"), Made.Profile("x@example.com"));
            Made.File(Path.Combine(dir, ".credentials.json"), Made.Login());
            return this;
        }
    }

    [Fact]
    public async Task cancelAfterClaudeEndedStoresNothing()
    {
        var app = App();
        Made.File(app.In(".local", "bin", "claude.exe"), "");
        var account = Own("Work");
        app.List.List = [account];
        var claude = new EndsThenCancel();
        var flow = new SignInFlow(new ClaudeSignIn(app.Home, app.Files, claude, TimeProvider.System), app.Credentials, app.List, app.Questions);
        claude.Cancel = flow.Cancel;

        await flow.Start("x@example.com", account.Id);

        Assert.Empty(app.Secrets.Written);
        Assert.Null(flow.Error);
        Assert.Equal(0, app.List.Refreshes);
    }

    [Fact]
    public void anOwnLoginThatIsGoneOrDeniedOffersSignInAgain()
    {
        var own = Own("Work");
        Assert.True(Words.OffersSignInAgain(own, new AccountState.Denied()));
        Assert.True(Words.OffersSignInAgain(own, new AccountState.NotLoggedIn()));
        Assert.False(Words.OffersSignInAgain(own, new AccountState.Failed("Can't read the saved login")));
    }

    /// <summary>Takes the change and then fails to write it, with a path in the system's text.</summary>
    private sealed class FullDisk(params Account[] accounts) : IAccountList
    {
        public IReadOnlyList<Account> Accounts { get; private set; } = accounts;
        public Task SetAccounts(IReadOnlyList<Account> list, IReadOnlyCollection<Guid> changed)
        {
            Accounts = list;
            return Task.FromException(new IOException(@"Disk full: C:\Users\someone\state.json"));
        }
        public Task Refresh() => Task.CompletedTask;
        public Task<AccountState> Probe(Account account) => throw new NotSupportedException();
    }

    private static void SaidOnlyThatTheListWaits(TestQuestions questions)
    {
        var (title, text) = Assert.Single(questions.Told);
        Assert.Equal(AccountListRules.NotSaved, title);
        Assert.DoesNotContain("someone", title + text);
    }

    [Fact]
    public async Task aSignInIsKeptWhenOnlyTheListCannotBeSaved()
    {
        var app = App();
        app.Install(new FakeClaude { Email = "x@example.com" });
        var account = Own("Work");
        var flow = new SignInFlow(app.SignIn, app.Credentials, new FullDisk(account), app.Questions);
        var done = false;

        await flow.Start("x@example.com", account.Id, done: () => done = true);

        Assert.True(done);
        Assert.Null(flow.Error);
        Assert.Equal([CredentialStore.SecretName(account.Id)], app.Secrets.Inner.Names);
        SaidOnlyThatTheListWaits(app.Questions);
    }

    [Fact]
    public async Task aPastedLoginIsKeptWhenOnlyTheListCannotBeSaved()
    {
        var app = App();
        var list = new FullDisk();
        var changes = new AccountChanges(app.Home, app.Files, app.Profiles, app.Credentials, list, app.Questions, (_, _) => null);

        Assert.Null(await changes.SavePasted(null, Made.Login()));

        Assert.Equal([CredentialStore.SecretName(Assert.Single(list.Accounts).Id)], app.Secrets.Inner.Names);
        SaidOnlyThatTheListWaits(app.Questions);
    }

    [Fact]
    public void noFailureMessageHoldsTheSystemsText() =>
        Assert.DoesNotContain("someone", SignInFlow.Message(new IOException(@"C:\Users\someone\x"), null));

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void aPackageManagersLauncherComesAfterTheRealProgram(bool bun)
    {
        var app = App();
        string first = app.In("shims"), second = app.In("real");
        var launcher = Made.File(Path.Combine(first, "claude.exe"), "");
        Made.File(Path.Combine(first, bun ? "claude.bunx" : "claude.shim"), "");
        var path = first + Path.PathSeparator + second;
        Assert.Equal(launcher, app.SignIn.FindClaude(path, null));
        var real = Made.File(Path.Combine(second, "claude.exe"), "");
        Assert.Equal(real, app.SignIn.FindClaude(path, null));
    }
}
