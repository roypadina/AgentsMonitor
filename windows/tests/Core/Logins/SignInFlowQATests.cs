using System.Text;
using Choice = AgentsMonitor.AccountChoice;

namespace AgentsMonitor.Tests.Logins;

/// <summary>Port of `SignInFlowQATests.swift` (render package): what a finished sign-in does to the list, and the failure texts.</summary>
public sealed class SignInFlowQATests : IDisposable
{
    private readonly List<LoginApp> apps = [];
    public void Dispose() => apps.ForEach(a => a.Dispose());

    private static Account Own(string name, string? email = null) => new() { Name = name, Kind = new AccountKind.Remote(), LoginEmail = email };
    private static Account Folder(string name, string dir = ".claude") => new() { Name = name, Kind = new AccountKind.Local(Path.Combine(Path.GetTempPath(), "qa-home", dir)) };

    private static SignInPlan Plan(Guid? id, string? expected, string? result, IReadOnlyList<Account> accounts, string fallback = "n") =>
        SignInFlow.Plan(id, expected, result, fallback, accounts);

    [Fact]
    public void test_SF01_newSignInAddsOneOwnLoginNamedByEmail()
    {
        var plan = Plan(null, null, "new@example.com", [], ".claude-work");
        var account = Assert.Single(SignInFlow.Apply(plan, []));
        Assert.IsType<SignInPlan.Append>(plan);
        Assert.IsType<AccountKind.Remote>(account.Kind);
        Assert.Equal((Provider.Claude, "new@example.com", "new@example.com"), (account.Provider, account.Name, account.LoginEmail));
        Assert.Equal(account.Id, plan.AccountId);
    }

    [Fact]
    public void test_SF02_signInAgainWithKnownEmailReplacesTheSameAccount()
    {
        var x = Own("Work", "x@example.com") with { DesktopAlerts = false, NtfyTopicOverride = "qa-topic", Placement = Placement.Popover };
        Account[] before = [Folder("a@example.com"), x, Own("acct#2")];
        var plan = Plan(x.Id, "x@example.com", "X@Example.com", before);
        var after = SignInFlow.Apply(plan, before);
        Assert.Equal(new SignInPlan.Replace(x.Id, "X@Example.com"), plan);
        Assert.Equal([before[0], x with { LoginEmail = "X@Example.com" }, before[2]], after);
    }

    [Fact]
    public void test_SF03_expectedEmailIsRememberedThenNameThenNobody()
    {
        Assert.Equal("a@example.com", SignInFlow.ExpectedEmail(Own("b@example.com", "a@example.com")));
        Assert.Equal("b@example.com", SignInFlow.ExpectedEmail(Own("b@example.com")));
        Assert.Null(SignInFlow.ExpectedEmail(Own("acct#1")));
    }

    [Fact]
    public void test_SF04_signInAgainWithoutKnownEmailAsksFirst()
    {
        var list = Made.RealShape("qa-home");
        var acct2 = list[2];
        Assert.Equal("acct#2", acct2.Name);
        Assert.Equal(new SignInPlan.ConfirmThenReplace(acct2.Id, "p2@example.com", "acct#2"), Plan(acct2.Id, null, "p2@example.com", list));
        Assert.Equal(new SignInPlan.Replace(acct2.Id, "p2@example.com"), Plan(acct2.Id, "p2@example.com", "p2@example.com", list));
    }

    [Fact]
    public void test_SF08_eachFailureHasItsOwnMessageAndCancelHasNone()
    {
        Exception[] errors =
        [
            new SignInException(SignInFault.Cancelled), new SignInException(SignInFault.ClaudeNotFound), new SignInException(SignInFault.TimedOut),
            new SignInException(SignInFault.Exited, 1), new SignInException(SignInFault.NoLogin), new SignInException(SignInFault.WrongAccount, email: "b@example.com"),
            new IOException("disk full"), new SignInException(SignInFault.UnknownAccount),
        ];
        var texts = errors.Select(e => SignInFlow.Message(e, "a@example.com")).ToArray();
        Assert.Null(texts[0]);
        Assert.Contains("Couldn't start Claude Code", texts[1]);
        Assert.Contains("10 minutes", texts[2]);
        Assert.Contains("nothing was saved", texts[3]);
        Assert.Contains("nothing was saved", texts[4]);
        foreach (var want in new[] { "b@example.com", "a@example.com", "Nothing was saved" }) Assert.Contains(want, texts[5]);
        Assert.StartsWith("Couldn't save the login", texts[6]);
        Assert.Contains("nothing was saved", texts[7]);
        Assert.Equal(6, texts.OfType<string>().Distinct().Count());
    }

    [Fact]
    public void test_ST03_signInForClaudeCodeLoginTurnsAccountIntoOwnLogin()
    {
        var l = Folder("l@example.com", ".claude-l") with { DesktopAlerts = false, Placement = Placement.Popover };
        Account[] before = [Own("first@example.com"), l, Own("acct#9")];
        var after = SignInFlow.Apply(Plan(l.Id, "l@example.com", "l@example.com", before), before);
        Assert.Equal(before.Select(a => a.Id), after.Select(a => a.Id));
        Assert.Equal(l with { LoginEmail = "l@example.com", Kind = new AccountKind.Remote() }, after[1]);
    }

    [Fact]
    public void test_SF19_signInAgainForAClaudeCodeLoginExpectsTheFoldersEmail()
    {
        var l = Folder("Work", ".claude-l");
        Account blank = Own("acct#4"), own = Own("Own", "own@example.com");
        var emails = new Dictionary<Guid, string> { [l.Id] = "l@example.com", [own.Id] = "own@example.com" };
        Assert.Equal("l@example.com", SignInFlow.SignInAgainExpectedEmail(l, emails));
        Assert.Null(SignInFlow.SignInAgainExpectedEmail(blank, emails));
        Assert.Equal("own@example.com", SignInFlow.SignInAgainExpectedEmail(own, new Dictionary<Guid, string>()));
    }

    [Fact]
    public void test_SF06_folderRowSignInDoesNotSilentlyAddASecondAccount()
    {
        var real = Made.RealShape("qa-home");
        var asked = Assert.IsType<SignInPlan.AskWhich>(Plan(null, "p3@example.com", "p3@example.com", real));
        Assert.Equal(real.Where(a => a.Provider == Provider.Claude && !a.IsLocal).Select(a => a.Id).ToHashSet(), asked.Candidates.ToHashSet());
        var named = real.Select((a, i) => a.Provider == Provider.Claude && !a.IsLocal ? a with { LoginEmail = $"own{i}@example.com" } : a).ToList();
        foreach (var list in new[] { [], named })
            Assert.Equal("p3@example.com", Assert.IsType<SignInPlan.Append>(Plan(null, "p3@example.com", "p3@example.com", list)).Account.LoginEmail);
    }

    [Fact]
    public void test_SF07_newSignInAsKnownEmailUpdatesThatAccount()
    {
        var x = Own("Work", "x@example.com");
        Account[] before = [Folder("y@example.com"), x];
        var asked = Assert.IsType<SignInPlan.AskWhich>(Plan(null, null, "X@Example.com", before));
        var plan = SignInFlow.Resolve(asked, new Choice.Existing(x.Id), "X@Example.com")!;
        Assert.Equal(before.Select(a => a.Id), SignInFlow.Apply(plan, before).Select(a => a.Id));
        Assert.Equal(x.Id, plan.AccountId);
        Assert.Equal("other@example.com", Assert.IsType<SignInPlan.Append>(Plan(null, null, "other@example.com", before)).Account.LoginEmail);
    }

    [Fact]
    public void test_SF14_signInAsAClaudeCodeLoginsEmailStillAddsAnOwnLogin()
    {
        var added = Assert.IsType<SignInPlan.Append>(Plan(null, null, "y@example.com", [Folder("y@example.com", ".claude-y")])).Account;
        Assert.IsType<AccountKind.Remote>(added.Kind);
        Assert.Equal("y@example.com", added.LoginEmail);
    }

    // The run against the fake claude

    private LoginApp App(FakeClaude fake, params Account[] accounts)
    {
        var app = new LoginApp();
        apps.Add(app);
        app.Install(fake);
        app.List.List = [.. accounts];
        return app;
    }

    private static async Task<SignInFlow> Run(LoginApp app, string? expected, Guid? id, int viewers = 0, double? cancelAfter = null)
    {
        var flow = app.Flow();
        flow.Viewers = viewers;
        var task = flow.Start(expected, id, "n");
        if (cancelAfter is { } s)
        {
            await Task.Delay(TimeSpan.FromSeconds(s), TestContext.Current.CancellationToken);
            flow.Cancel();
        }
        await task.WaitAsync(TimeSpan.FromSeconds(30), TestContext.Current.CancellationToken);
        return flow;
    }

    private static string Secret(Guid id) => CredentialStore.SecretName(id);

    [Theory]
    [InlineData(null, true), InlineData(null, false), InlineData("{}", true), InlineData("{}", false)]
    public async Task test_SF05_unreadableEmailIsNeverSavedSilentlyWhenOneWasExpected(string? profile, bool withAccount)
    {
        var x = Own("acct#1");
        var app = App(new() { Email = null, RawProfile = profile }, x);
        var flow = await Run(app, "me@example.com", withAccount ? x.Id : null);
        Assert.Empty(app.Secrets.Written);
        Assert.Equal([x], app.List.List);
        Assert.NotNull(flow.Error);
    }

    [Fact]
    public async Task test_SF05_control_readableEmailIsSaved()
    {
        var x = Own("acct#1");
        var app = App(new(), x);
        await Run(app, "me@example.com", x.Id);
        Assert.Equal([Secret(x.Id)], app.Secrets.Written.Select(w => w.Name));
        var asking = App(new(), x);
        asking.Questions.Pick = _ => null;
        await Run(asking, "me@example.com", null);
        Assert.Single(asking.Questions.Choices);
    }

    [Fact]
    public async Task test_SF13_noExpectedEmailStillReturnsTheLoginWhenItsEmailIsUnreadable()
    {
        var app = App(new() { Email = null });
        await Run(app, null, null);
        Assert.Single(app.Secrets.Written);
        Assert.Null(Assert.Single(app.List.List).LoginEmail);
    }

    [Fact]
    public async Task test_SF18_anotherAccountSignInAsKnownEmailAsksBeforeReplacing()
    {
        var x = Own("Work", "x@example.com");
        Account[] before = [Folder("y@example.com"), x];
        var plan = Assert.IsType<SignInPlan.AskWhich>(Plan(null, null, "X@Example.com", before));
        Assert.Equal([x.Id], plan.Candidates);
        Assert.Equal(new SignInPlan.Replace(x.Id, "x@example.com"), Plan(null, "x@example.com", "x@example.com", before));
        Assert.Null(SignInFlow.Resolve(plan, new Choice.Cancel(), "X@Example.com"));
        Assert.Equal(new SignInPlan.Append(plan.Account), SignInFlow.Resolve(plan, new Choice.NewAccount(), "X@Example.com"));

        foreach (int? pick in new int?[] { null, 0, 1 })
        {
            var app = App(new() { Email = "X@Example.com" }, before);
            app.Questions.Pick = _ => pick;
            await Run(app, null, null);
            var choice = Assert.Single(app.Questions.Choices);
            Assert.Contains("X@Example.com", choice.Title);
            Assert.Equal(["A new account", "Work"], choice.Options);
            if (pick is null)
            {
                Assert.Empty(app.Secrets.Written);
                Assert.Equal(before, app.List.List);
            }
            else if (pick == 0)
            {
                Assert.Equal(3, app.List.List.Count);
                Assert.Equal(Secret(app.List.List[^1].Id), Assert.Single(app.Secrets.Written).Name);
                Assert.Equal("X@Example.com", app.List.List[^1].LoginEmail);
                Assert.Equal(x, app.List.List[1]);
            }
            else
            {
                Assert.Equal(before.Select(a => a.Id), app.List.List.Select(a => a.Id));
                Assert.Equal(Secret(x.Id), Assert.Single(app.Secrets.Written).Name);
            }
        }
    }

    [Theory]
    [InlineData("cancel"), InlineData("new"), InlineData("acct3"), InlineData("removed")]
    public async Task test_SF20_chooserAnswersDecideWhereTheLoginGoes(string answer)
    {
        var real = Made.RealShape(Path.Combine(Path.GetTempPath(), "qa-home"));
        var third = real.Single(a => a.Name == "acct#3");
        var app = App(new() { Email = "p3@example.com" }, [.. real]);
        app.Questions.Pick = options =>
        {
            if (answer == "removed") app.List.List.RemoveAll(a => a.Id == third.Id);
            return answer switch { "cancel" => null, "new" => 0, _ => options.ToList().IndexOf("acct#3") };
        };
        await Run(app, "p3@example.com", null);
        Assert.Single(app.Questions.Choices);
        switch (answer)
        {
            case "cancel":
                Assert.Empty(app.Secrets.Written);
                Assert.Equal(real, app.List.List);
                break;
            case "new":
                Assert.Equal(real.Count + 1, app.List.List.Count);
                Assert.Equal(Secret(app.List.List[^1].Id), Assert.Single(app.Secrets.Written).Name);
                Assert.Single(app.List.List, a => a.LoginEmail is not null);
                break;
            case "acct3":
                Assert.Equal(real.Select(a => a.Id), app.List.List.Select(a => a.Id));
                Assert.Equal(Secret(third.Id), Assert.Single(app.Secrets.Written).Name);
                Assert.Equal("p3@example.com", app.List.List.Single(a => a.Id == third.Id).LoginEmail);
                break;
            default:
                Assert.Empty(app.Secrets.Written);
                break;
        }
    }

    [Fact]
    public async Task test_SF21_chooserMapsEachPickToItsOwnAccountWhenNamesRepeat()
    {
        Account[] list = [Own("Work"), Own("Work"), Own("Home"), Own("A new account")];
        var questions = new TestQuestions();
        for (var i = 0; i <= list.Length; i++)
        {
            var place = i;
            questions.Pick = _ => place;
            var got = await SignInFlow.ChooseAccount(questions, "p@example.com", list, adding: false);
            Assert.Equal(i == 0 ? new Choice.NewAccount() : (Choice)new Choice.Existing(list[i - 1].Id), got);
        }
        Assert.Equal(["A new account", "Work", "Work", "Home", "A new account"], questions.Choices[0].Options);
    }

    [Fact]
    public async Task test_SF09_flowStoresAfterItsSheetIsGone()
    {
        var list = Made.RealShape(Path.Combine(Path.GetTempPath(), "qa-home")).ToArray();

        var added = App(new() { Email = "new@example.com", Sleep = 1, Login = Made.Login(mcp: true) }, list);
        await Run(added, null, null);
        var (name, secret) = Assert.Single(added.Secrets.Written);
        Assert.Equal(["claudeAiOauth"], ((System.Text.Json.Nodes.JsonObject)Json.Parse(secret)!).Select(p => p.Key));
        Assert.Equal(list.Length + 1, added.List.List.Count);
        Assert.Equal(Secret(added.List.List[^1].Id), name);
        Assert.Equal("new@example.com", added.List.List[^1].Name);
        Assert.Empty(added.Leftovers());
        Assert.Equal(1, added.List.Refreshes);

        foreach (var answer in new[] { false, true })
        {
            var again = App(new() { Email = "p2@example.com" }, list);
            again.Questions.Answer = answer;
            await Run(again, null, list[2].Id);
            var asked = Assert.Single(again.Questions.Asked);
            Assert.Contains("p2@example.com", asked.Title);
            Assert.Contains("acct#2", asked.Text);
            Assert.Equal(answer ? 1 : 0, again.Secrets.Written.Count);
            if (answer) Assert.Equal("p2@example.com", again.List.List[2].LoginEmail);
            else
            {
                Assert.Equal(list, again.List.List);
                Assert.Equal(0, again.List.Refreshes);
            }
        }

        var wrong = App(new() { Email = "other@example.com" }, list);
        var x = list[3] with { LoginEmail = "p3@example.com" };
        wrong.List.List[3] = x;
        var flow = await Run(wrong, "p3@example.com", x.Id);
        Assert.Empty(wrong.Secrets.Written);
        Assert.Contains("other@example.com", flow.Error);
    }

    [Fact]
    public async Task test_SF11_signInFinishingAfterRemovalStoresNothing()
    {
        var x = Own("Work", "x@example.com");
        Account a = Folder("a@example.com"), b = Own("acct#2");
        var app = App(new() { Email = "x@example.com", Sleep = 1 }, a, x, b);
        var task = app.Flow().Start(SignInFlow.ExpectedEmail(x), x.Id);
        app.List.List.RemoveAll(y => y.Id == x.Id);
        await task.WaitAsync(TimeSpan.FromSeconds(30), TestContext.Current.CancellationToken);
        Assert.Equal([a, b], app.List.List);
        Assert.Empty(app.Secrets.Written);
    }

    [Fact]
    public async Task test_SF15_newAccountSignInStoresEvenWhenAnotherAccountIsRemoved()
    {
        Account a = Folder("a@example.com"), b = Own("acct#2");
        var app = App(new() { Email = "new@example.com", Sleep = 1 }, a, b);
        app.Questions.Pick = _ => 0;
        var task = app.Flow().Start(null, null);
        app.List.List.RemoveAll(y => y.Id == b.Id);
        await task.WaitAsync(TimeSpan.FromSeconds(30), TestContext.Current.CancellationToken);
        Assert.Single(app.Secrets.Written);
        Assert.Equal(["a@example.com", "new@example.com"], app.List.List.Select(y => y.Name));
    }

    [Fact]
    public async Task test_SF16_accountRemovedDuringStoreLosesTheLoginAgain()
    {
        var x = Own("Work", "x@example.com");
        var a = Folder("a@example.com");
        var app = App(new() { Email = "x@example.com" }, a, x);
        app.Secrets.OnWrite = () => app.List.List.RemoveAll(y => y.Id == x.Id);
        await Run(app, SignInFlow.ExpectedEmail(x), x.Id);
        Assert.Contains(Secret(x.Id), app.Secrets.Deleted);
        Assert.Empty(app.Secrets.Inner.Names);
        Assert.Equal([a], app.List.List);
        Assert.Equal(0, app.List.Refreshes);
    }

    [Fact]
    public async Task test_SF12_failureAfterSheetClosedIsReported()
    {
        var x = Own("Work", "a@example.com");
        Account[] list = [Folder("me@example.com"), x];
        var wrong = App(new() { Email = "b@example.com", Sleep = 1 }, list);
        await Run(wrong, "a@example.com", x.Id);
        var good = App(new() { Email = "a@example.com", Sleep = 1 }, list);
        await Run(good, "a@example.com", x.Id);
        var cancelled = App(new() { Email = "a@example.com", Sleep = 1 }, list);
        await Run(cancelled, "a@example.com", x.Id, cancelAfter: 0.3);
        Assert.Empty(wrong.Secrets.Written);
        Assert.Equal(list, wrong.List.List);
        Assert.Empty(good.Questions.Told);
        Assert.Empty(cancelled.Questions.Told);
        Assert.Equal(SignInFlow.Message(new SignInException(SignInFault.WrongAccount, email: "b@example.com"), "a@example.com"), Assert.Single(wrong.Questions.Told).Text);
    }

    [Theory]
    [InlineData(1, true, 0), InlineData(1, false, 1), InlineData(0, true, 1)]
    public async Task test_SF17_reportOnlyWhenNoSheetIsInFront(int viewers, bool inFront, int reports)
    {
        var x = Own("Work", "a@example.com");
        var app = App(new() { Email = "b@example.com" }, x);
        app.Questions.InFront = inFront;
        var flow = await Run(app, "a@example.com", x.Id, viewers);
        Assert.Equal(reports, app.Questions.Told.Count);
        Assert.NotNull(flow.Error);
    }

    [Fact]
    public async Task test_SF22_sheetCancelStopsARunningSignIn()
    {
        var x = Own("Work", "a@example.com");
        var app = App(new() { Email = "b@example.com", Sleep = 30 }, x);
        var flow = await Run(app, "a@example.com", x.Id, cancelAfter: 1);
        Assert.False(flow.Running);
        Assert.Null(flow.Error);
        Assert.Empty(app.Questions.Told);
        Assert.Empty(app.Secrets.Written);
    }
}
