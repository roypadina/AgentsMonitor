using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace AgentsMonitor.Tests.Logins;

/// <summary>The rules of windows/PORTING.md and plan section 4 as tests.</summary>
public sealed class SignInRulesTests : IDisposable
{
    private readonly List<IDisposable> open = [];
    public void Dispose() => open.ForEach(o => o.Dispose());

    private static CancellationToken Stop => TestContext.Current.CancellationToken;

    private LoginApp App(TokenServer? server = null)
    {
        var app = new LoginApp(server?.Address);
        open.Add(app);
        return app;
    }

    private static string Source()
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir is not null; dir = dir.Parent)
            if (File.Exists(Path.Combine(dir.FullName, "AgentsMonitor.slnx"))) return Path.Combine(dir.FullName, "src");
        throw new InvalidOperationException("HARNESS: windows/src not found");
    }

    private static (string Name, string Text)[] Sources()
    {
        var sep = Path.DirectorySeparatorChar;
        var files = Directory.GetFiles(Source(), "*.cs", SearchOption.AllDirectories)
            .Where(f => !f.Contains($"{sep}obj{sep}") && !f.Contains($"{sep}bin{sep}"))
            // Comments name the files; only code can open them.
            .Select(f => (Path.GetFileName(f), Regex.Replace(File.ReadAllText(f), @"^\s*//.*$", "", RegexOptions.Multiline))).ToArray();
        Assert.True(files.Length > 10, "HARNESS: too few sources");
        return files;
    }

    [Fact]
    public void onlyLoginFilesOpensFilesOfOtherPrograms()
    {
        // Who may name such a file at all: LoginFiles reads; the others build the path they hand to it.
        string[] mayName = ["LoginFiles.cs", "ClaudeProfiles.cs", "CodexAuthFile.cs", "ClaudeSignIn.cs", "AccountChanges.cs"];
        var named = new Regex(@"\.credentials\.json|auth\.json|\.claude\.json|LoginFile\(|CodexAuthFile\.FileName");
        var opens = new Regex(@"new FileStream|\bFile\.(Open|Read|Write|Append|Create|Delete|Move|Copy|Replace|Set)\w*\(|new Stream(Reader|Writer)\(");
        var bad = new List<string>();
        foreach (var (name, text) in Sources())
        {
            var code = text.Replace("sharedFolder", "");
            // A message to the user may name auth.json.
            var naming = named.IsMatch(Regex.Replace(code, "\"[^\"\n]* [^\"\n]*\"", "\"\""));
            if (naming && !mayName.Contains(name)) bad.Add($"{name} names a file of another program");
            if (naming && name != "LoginFiles.cs")
                foreach (Match m in opens.Matches(code))
                    bad.Add($"{name}: {m.Value}");
        }
        Assert.Empty(bad);

        var login = Sources().Single(f => f.Name == "LoginFiles.cs").Text;
        var opened = Regex.Matches(login, @"new FileStream\(([^;]*)\)");
        Assert.Contains("FileShare.ReadWrite | FileShare.Delete", Assert.Single(opened).Value);
        Assert.Contains("FileAccess.Read,", opened[0].Value);
        Assert.DoesNotMatch(@"\bFile\.\w+\(|FileAccess\.(Write|ReadWrite)|StreamWriter|Directory\.(Delete|Create|Move)", login);
    }

    private static readonly AccountState Good = new AccountState.Ok(new([], null, DateTimeOffset.UnixEpoch));

    [Fact]
    public async Task everyFlowLeavesTheProfileFoldersAsTheyWere()
    {
        var app = App();
        string claude = app.In(".claude"), work = app.In(".claude-work"), codex = app.In(".codex");
        Made.File(Path.Combine(claude, ".credentials.json"), Made.Login(expiresAt: 4_000_000_000, mcp: true));
        Made.File(app.In(".claude.json"), Made.Profile("main@example.com"));
        Made.File(Path.Combine(work, ".credentials.json"), Made.Login(expiresAt: 1));  // expired: waited for, never renewed
        Made.File(Path.Combine(work, ".claude.json"), Made.Profile("work@example.com"));
        Made.File(Path.Combine(codex, "auth.json"), "{\"tokens\":{\"access_token\":\"qa-fake-codex\",\"refresh_token\":\"qa-fake-refresh\",\"account_id\":\"a\"}}");
        app.Install(new() { Email = "new@example.com" });
        var before = Made.Picture(app.Home.UserHome);

        var changes = app.Changes();
        var found = await app.Profiles.DiscoverAccounts();
        app.List.List = [.. found];
        await app.Profiles.Emails(found);
        foreach (var account in found)
        {
            try { await app.Credentials.For(account, after401: false, Stop); }
            catch (UsageException e) when (e.Fault == UsageFault.Unauthorized) { }
        }
        await app.Credentials.For(found[0], after401: true, Stop);
        app.List.List.Clear();
        await changes.AddLocal(await app.Profiles.Profile(work));
        await changes.AddCodex(codex);
        await changes.OtherFolder(claude);
        app.List.ProbeAnswer = Good;
        Assert.NotNull(await changes.SavePasted(null, Made.Login(expiresAt: 4_000_000_000), Stop));  // the login of `claude`: never shared
        Assert.Null(await changes.SavePasted(null, Made.Login("access-other", "refresh-other", 4_000_000_000), Stop));
        var own = app.List.List[^1];
        await changes.UseClaudeCodeLogin(own, claude);
        await changes.Rename(own.Id, "Renamed");
        foreach (var account in app.List.List.ToArray()) await changes.Remove(account);
        await app.Flow().Start(null, null);
        Assert.Single(app.List.List);

        Assert.Equal(before, Made.Picture(app.Home.UserHome));
    }

    public static TheoryData<string> Damaged => ["", "{\"claudeAiOauth\":{\"accessTo", "not json", "[]", "refused"];

    [Theory, MemberData(nameof(Damaged))]
    public async Task damagedOrRefusedFileNeverReadsAsNotSignedIn(string content)
    {
        var app = App();
        var dir = app.In(".claude");
        var path = Made.File(Path.Combine(dir, ".credentials.json"), content == "refused" ? Made.Login() : content);
        using var refused = content == "refused" ? Refused.File(path) : null;
        var account = new Account { Name = "Work", Kind = new AccountKind.Local(dir) };
        var e = await Assert.ThrowsAsync<CredentialException>(() => app.Credentials.For(account, after401: false, Stop));
        Assert.Equal(content == "refused" ? CredentialFault.Denied : CredentialFault.BadPayload, e.Fault);
        Assert.NotEqual(LoginStatus.None, await app.Profiles.Status(dir));
    }

    // Own logins

    private static readonly string Renewed = "{\"access_token\":\"access-2\",\"refresh_token\":\"refresh-2\",\"expires_in\":3600}";

    private (LoginApp App, Account Account, string Name) Expired(TokenServer server)
    {
        var app = App(server);
        var account = new Account { Name = "Work", Kind = new AccountKind.Remote() };
        var name = CredentialStore.SecretName(account.Id);
        app.Secrets.Inner.Write(name, Encoding.UTF8.GetBytes(Made.Login("access-1", "refresh-1", 1)));
        return (app, account, name);
    }

    private TokenServer Server(params (int, string)[] answers)
    {
        var server = new TokenServer();
        foreach (var a in answers) server.Answers.Enqueue(a);
        open.Add(server);
        return server;
    }

    private static string Stored(LoginApp app, string name) => Encoding.UTF8.GetString(app.Secrets.Inner.Read(name));
    private static CredentialStore Restarted(LoginApp app, TokenServer server) =>
        new(app.Profiles, app.Secrets, Endpoints.Test(app.Home, server.Address), TimeProvider.System);

    [Theory]
    [InlineData(0), InlineData(500), InlineData(429), InlineData(200)]
    public async Task renewalThatDidNotComeThroughKeepsTheSavedLogin(int status)
    {
        var server = Server((status, "<html>"), (200, Renewed));
        var (app, account, name) = Expired(server);
        var before = Stored(app, name);
        await Assert.ThrowsAsync<UsageException>(() => app.Credentials.For(account, false, Stop));
        Assert.Equal(before, Stored(app, name));
        Assert.Equal("access-2", (await Restarted(app, server).For(account, false, Stop)).Token);
        Assert.Contains("refresh-1", server.Requests[^1]);
    }

    [Fact]
    public async Task renewedLoginIsSavedBeforeItIsUsedAndReadAgainAfterARestart()
    {
        var server = Server((200, Renewed));
        var (app, account, name) = Expired(server);
        Assert.Equal("access-2", (await app.Credentials.For(account, false, Stop)).Token);
        Assert.Contains("refresh-2", Stored(app, name));
        Assert.Equal("access-2", (await Restarted(app, server).For(account, false, Stop)).Token);
        Assert.Single(server.Requests);
    }

    [Fact]
    public async Task failedSaveKeepsTheNewLoginInMemoryAndSavesItLater()
    {
        var server = Server((200, Renewed));
        var (app, account, name) = Expired(server);
        app.Secrets.Refuses = "refresh-2";
        Assert.Equal("access-2", (await app.Credentials.For(account, false, Stop)).Token);
        Assert.Equal("access-2", (await app.Credentials.For(account, false, Stop)).Token);
        app.Secrets.Refuses = null;
        await app.Credentials.Finish();
        Assert.Contains("refresh-2", Stored(app, name));
        Assert.Single(server.Requests);
    }

    /// <summary>The program ended between the server's answer and the save: the old token is used up.</summary>
    [Fact]
    public async Task crashBeforeTheSaveEndsInSignInAgain()
    {
        var server = Server((200, Renewed), (400, "{\"error\":\"invalid_grant\"}"));
        var (app, account, _) = Expired(server);
        app.Secrets.Refuses = "refresh-2";
        await app.Credentials.For(account, false, Stop);
        app.Secrets.Refuses = null;
        var e = await Assert.ThrowsAsync<CredentialException>(() => Restarted(app, server).For(account, false, Stop));
        Assert.Equal((CredentialFault.RefreshFailed, 400), (e.Fault, e.Status));
    }

    [Fact]
    public async Task nothingIsRenewedWhenTheDiskTakesNothing()
    {
        var server = Server((200, Renewed));
        var (app, account, name) = Expired(server);
        var before = Stored(app, name);
        app.Secrets.Inner.FailWrites = true;
        await Assert.ThrowsAsync<CredentialException>(() => app.Credentials.For(account, false, Stop));
        Assert.Empty(server.Requests);
        app.Secrets.Inner.FailWrites = false;
        Assert.Equal(before, Stored(app, name));
        Assert.Equal("access-2", (await app.Credentials.For(account, false, Stop)).Token);
    }

    [Theory]
    [InlineData(403), InlineData(404), InlineData(408)]
    public async Task aFirewallsAnswerIsNotARefusal(int status)
    {
        var server = Server((status, "<html>"), (200, Renewed));
        var (app, account, _) = Expired(server);
        await Assert.ThrowsAsync<UsageException>(() => app.Credentials.For(account, false, Stop));
        Assert.Equal("access-2", (await app.Credentials.For(account, false, Stop)).Token);
    }

    [Theory]
    [InlineData(400, "<html>"), InlineData(401, "<html>"), InlineData(400, "{\"message\":\"blocked\"}")]
    public async Task aBadRequestWithoutTheServersErrorIsAskedAgain(int status, string body)
    {
        var server = Server((status, body), (200, Renewed));
        var (app, account, _) = Expired(server);
        await Assert.ThrowsAsync<UsageException>(() => app.Credentials.For(account, false, Stop));
        Assert.Equal("access-2", (await app.Credentials.For(account, false, Stop)).Token);
    }

    [Fact]
    public async Task aCallerThatGaveUpStartsNoRenewal()
    {
        var server = Server((200, Renewed));
        var (app, account, _) = Expired(server);
        using var stop = new CancellationTokenSource();
        await stop.CancelAsync();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => app.Credentials.For(account, false, stop.Token));
        await app.Credentials.Finish();
        Assert.Empty(server.Requests);
    }

    [Fact]
    public async Task swappedLoginGetsItsEmailWhenThatIsWrittenLater()
    {
        var app = App();
        var dir = app.In(".claude-swap");
        Made.File(Path.Combine(dir, ".claude.json"), Made.Profile("a@example.com"));
        Made.File(Path.Combine(dir, ".credentials.json"), Made.Login("access-a"));
        Assert.Equal("a@example.com", await app.Profiles.Email(dir, stop: Stop));
        Made.File(Path.Combine(dir, ".credentials.json"), Made.Login("access-b-longer"));
        Assert.Equal("a@example.com", await app.Profiles.Email(dir, stop: Stop));
        Made.File(Path.Combine(dir, ".claude.json"), Made.Profile("other@example.com"));
        Assert.Equal("other@example.com", await app.Profiles.Email(dir, stop: Stop));
    }

    [Theory]
    [InlineData(""), InlineData(",\"expires_in\":0"), InlineData(",\"expires_in\":\"x\"")]
    public async Task anAnswerWithoutAnEndTimeIsNotRenewedAtEveryCheck(string end)
    {
        var server = Server((200, "{\"access_token\":\"access-2\",\"refresh_token\":\"refresh-2\"" + end + "}"), (400, "{\"error\":\"invalid_grant\"}"));
        var (app, account, _) = Expired(server);
        for (var i = 0; i < 2; i++) Assert.Equal("access-2", (await app.Credentials.For(account, false, Stop)).Token);
        Assert.Equal("access-2", (await Restarted(app, server).For(account, false, Stop)).Token);
        Assert.Single(server.Requests);
    }

    /// <summary>Renewed while the clock ran ahead, a login claims to last longer than it does.</summary>
    [Fact]
    public async Task aLoginRefusedBeforeItsTimeIsRenewedOnce()
    {
        var server = Server((200, Renewed), (400, "{\"error\":\"invalid_grant\"}"));
        var (app, account, name) = Expired(server);
        app.Secrets.Inner.Write(name, Encoding.UTF8.GetBytes(Made.Login("access-1", "refresh-1", 4_000_000_000)));
        Assert.Equal("access-1", (await app.Credentials.For(account, after401: false, Stop)).Token);
        Assert.Equal("access-2", (await app.Credentials.For(account, after401: true, Stop)).Token);
        Assert.Contains("refresh-2", Stored(app, name));
        // Refused again although it is new: something else is wrong, renewing at every check won't help.
        Assert.Equal("access-2", (await app.Credentials.For(account, after401: true, Stop)).Token);
        Assert.Single(server.Requests);
    }

    /// <summary>The PC's clock runs three days ahead: what is saved is right once it is set right.</summary>
    [Fact]
    public async Task theEndTimeComesFromTheServersClock()
    {
        var server = Server((200, Renewed), (400, "{\"error\":\"invalid_grant\"}"));
        var (app, account, name) = Expired(server);
        server.Dated = true;
        var clock = new TestClock(DateTimeOffset.UtcNow.AddDays(3));
        var store = new CredentialStore(app.Profiles, app.Secrets, Endpoints.Test(app.Home, server.Address), clock);
        Assert.Equal("access-2", (await store.For(account, after401: false, Stop)).Token);
        var ends = Json.Num(Json.At(Json.Parse(app.Secrets.Inner.Read(name)), "claudeAiOauth"), "expiresAt")!.Value / 1000;
        Assert.InRange(ends - Json.Epoch(DateTimeOffset.UtcNow), 3500, 3700);
        // While the clock is still wrong the login looks run out. It is not renewed at every check.
        for (var i = 0; i < 3; i++) Assert.Equal("access-2", (await store.For(account, after401: false, Stop)).Token);
        Assert.Single(server.Requests);
        // An hour later it has run out, whatever the clock says.
        clock.Set(DateTimeOffset.UtcNow.AddDays(-3));
        clock.Advance(TimeSpan.FromMinutes(61));
        await Assert.ThrowsAsync<CredentialException>(() => store.For(account, after401: false, Stop));
        Assert.Equal(2, server.Requests.Count);
    }

    [Fact]
    public async Task aNewLoginIsTriedBeforeItIsRenewed()
    {
        var server = Server((200, Renewed));
        var (app, account, name) = Expired(server);
        app.Secrets.Inner.Write(name, Encoding.UTF8.GetBytes(Made.Login("access-1", "refresh-1", 4_000_000_000)));
        await app.Credentials.For(account, after401: false, Stop);
        await app.Credentials.Store((JsonObject)Json.Parse(Made.Login("access-9", "refresh-9", 4_000_000_000))!, account.Id, replacing: true);
        Assert.Equal("access-9", (await app.Credentials.For(account, after401: true, Stop)).Token);
        Assert.Empty(server.Requests);
    }

    [Fact]
    public void leftoversOfACrashGoAtTheStart()
    {
        var app = App();
        var left = Path.Combine(app.Home.File("sign-in"), Json.Id(Guid.NewGuid()));
        Made.File(Path.Combine(left, ".credentials.json"), Made.Login());
        app.SignIn.SweepLeftovers(ClaudeSignIn.LeftoverAge);
        Assert.True(Directory.Exists(left));
        app.SignIn.SweepLeftovers();
        Assert.False(Directory.Exists(left));
    }

    [Fact]
    public async Task refusedRefreshTokenIsNotSentAgain()
    {
        var server = Server((400, "{\"error\":\"invalid_grant\"}"), (200, Renewed));
        var (app, account, _) = Expired(server);
        for (var i = 0; i < 3; i++)
        {
            var e = await Assert.ThrowsAsync<CredentialException>(() => app.Credentials.For(account, after401: i > 0, Stop));
            Assert.Equal(CredentialFault.RefreshFailed, e.Fault);
        }
        Assert.Single(server.Requests);
    }

    [Fact]
    public async Task twoPollsAtOnceRenewOnce()
    {
        var server = Server((200, Renewed));
        var (app, account, _) = Expired(server);
        var both = await Task.WhenAll(app.Credentials.For(account, false, Stop), app.Credentials.For(account, false, Stop));
        Assert.All(both, c => Assert.Equal("access-2", c.Token));
        Assert.Single(server.Requests);
    }

    [Fact]
    public void onlyOneRunningCopyHoldsTheLock()
    {
        var app = App();
        using (var first = InstanceLock.TryTake(app.Home))
        {
            Assert.NotNull(first);
            Assert.Null(InstanceLock.TryTake(app.Home));
        }
        using var again = InstanceLock.TryTake(app.Home);
        Assert.NotNull(again);
    }
}
