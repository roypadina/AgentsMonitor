using System.Text;

namespace AgentsMonitor.Tests;

public sealed class CodexAuthFileTests : IDisposable
{
    private readonly TestDirs dirs = new();
    private readonly TestClock clock = new(KitTestData.At);
    private readonly string dir;
    private readonly ClaudeProfiles profiles;
    private readonly CredentialStore credentials;
    private readonly Account account;

    public CodexAuthFileTests()
    {
        var home = dirs.Home();
        dir = Directory.CreateDirectory(Path.Combine(home.UserHome, ".codex")).FullName;
        profiles = new ClaudeProfiles(home, new LoginFiles(home, clock), clock);
        credentials = new CredentialStore(profiles, new MemorySecrets(), Endpoints.Test(home, new Uri("http://127.0.0.1:9090/")), clock);
        account = new Account { Name = "codex", Kind = new AccountKind.Local(dir), Provider = Provider.Codex };
    }

    public void Dispose() => dirs.Dispose();

    private void Write(string json) => KitTestData.WriteLoginFile(Path.Combine(dir, CodexAuthFile.FileName), json, clock);

    private Task<Credential> Access() => credentials.For(account, after401: false, TestContext.Current.CancellationToken);

    private static string AuthJson(string email)
    {
        string claims = Convert.ToBase64String(Encoding.UTF8.GetBytes($$"""{"email":"{{email}}","name":"Someone"}"""))
            .Replace('+', '-').Replace('/', '_').TrimEnd('=');
        return $$"""
            {"auth_mode":"chatgpt","OPENAI_API_KEY":null,
             "tokens":{"id_token":"header.{{claims}}.signature","access_token":"at-123",
                       "refresh_token":"rt-123","account_id":"acct-1"},
             "last_refresh":"2026-09-03T15:03:40.463592Z"}
            """;
    }

    [Fact]
    public async Task TestReadsTokenAccountIdAndEmail()
    {
        Write(AuthJson("someone@example.com"));

        var credential = await Access();
        Assert.Equal("at-123", credential.Token);
        Assert.Equal("acct-1", credential.AccountId);
        var login = await profiles.CodexLogin(dir, fresh: false, TestContext.Current.CancellationToken);
        Assert.Equal("someone@example.com", login?.Email);
    }

    [Fact]
    public async Task TestMissingFileIsNotFound()
    {
        Assert.Null(await profiles.CodexLogin(dir, fresh: false, TestContext.Current.CancellationToken));
        var error = await Assert.ThrowsAsync<CredentialException>(Access);
        Assert.Equal(CredentialFault.NotFound, error.Fault);
    }

    [Fact]
    public async Task TestApiKeyOnlyLoginIsNotFound()
    {
        Write("""{"auth_mode":"apikey","OPENAI_API_KEY":"sk-test"}""");

        var error = await Assert.ThrowsAsync<CredentialException>(Access);
        Assert.Equal(CredentialFault.NotFound, error.Fault);
    }

    [Fact]
    public async Task TestTokensWithoutAccessTokenIsBadPayload()
    {
        Write("""{"auth_mode":"chatgpt","tokens":{"refresh_token":"rt-1"}}""");

        var error = await Assert.ThrowsAsync<CredentialException>(Access);
        Assert.Equal(CredentialFault.BadPayload, error.Fault);
    }

    [Fact]
    public async Task TestUnparseableFileIsBadPayload()
    {
        Write("not json");

        var error = await Assert.ThrowsAsync<CredentialException>(async () =>
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(TestContext.Current.CancellationToken);
            timeout.CancelAfter(TimeSpan.FromSeconds(5));
            var read = credentials.For(account, after401: false, timeout.Token);
            // The reader gives the file's writer time to finish between attempts.
            while (!read.IsCompleted)
            {
                clock.Advance(TimeSpan.FromSeconds(2));
                await Task.WhenAny(read, Task.Delay(1, timeout.Token));
                timeout.Token.ThrowIfCancellationRequested();
            }
            await read;
        });
        Assert.Equal(CredentialFault.BadPayload, error.Fault);
    }

    [Fact]
    public async Task TestGarbageJWTYieldsNoEmail()
    {
        Write("""{"tokens":{"access_token":"at","id_token":"nonsense"}}""");

        var login = await profiles.CodexLogin(dir, fresh: false, TestContext.Current.CancellationToken);
        Assert.NotNull(login);
        Assert.Null(login.Email);
    }
}
