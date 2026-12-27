namespace AgentsMonitor.Tests.Logins;

/// <summary>Port of `AccountListQATests.swift`, AC-01 and AC-02. AC-03, 05 and 06 are the store's (AccountListStoreQATests).</summary>
public sealed class AccountListQATests : IDisposable
{
    private readonly LoginApp app = new();
    public void Dispose() => app.Dispose();

    /// <summary>AC-01: loginEmail absent, null and set; ids and kinds survive; the key is written only when set.</summary>
    [Fact]
    public void test_AC01_listDecodesWithAbsentNullAndSetLoginEmail()
    {
        var accounts = Made.RealShape(app.Home.UserHome);
        foreach (var (label, index, value, want) in new[] { ("absent", 2, "none", (string?)null), ("null", 2, "null", null), ("set", 3, "set", "p1@example.com") })
        {
            var old = accounts.Select(a => a.Write()).ToList();
            if (value == "null") old[index]["loginEmail"] = null;
            if (value == "set") old[index]["loginEmail"] = want;
            var first = old.Select(o => Account.Read(Json.Parse(o.ToJsonString()))!).ToList();
            var written = first.Select(a => a.Write()).ToList();
            var again = written.Select(o => Account.Read(o)!).ToList();
            foreach (var list in new[] { first, again })
            {
                Assert.Equal(accounts.Select(a => a.Id), list.Select(a => a.Id));
                Assert.Equal(accounts.Select(a => a.Kind), list.Select(a => a.Kind));
                Assert.Equal(want, list[index].LoginEmail);
            }
            for (var i = 0; i < written.Count; i++)
                Assert.True(written[i].ContainsKey("loginEmail") == (i == index && want is not null), $"{label} [{i}] loginEmail key");
        }
    }

    /// <summary>AC-02: own login -> its loginEmail; Claude Code login -> its folder's email; none for the rest.</summary>
    [Fact]
    public async Task test_AC02_emailPerLoginKind()
    {
        var folder = app.In(".claude-w");
        Made.File(Path.Combine(folder, ".claude.json"), Made.Profile("folder@example.com"));
        var own = new Account { Name = "acct#1", Kind = new AccountKind.Remote(), LoginEmail = "own@example.com" };
        var noEmail = new Account { Name = "acct#2", Kind = new AccountKind.Remote() };
        var converted = new Account { Name = "folder", Kind = new AccountKind.Local(folder), LoginEmail = "old@example.com" };
        var codex = new Account { Name = "codex", Kind = new AccountKind.Remote(), Provider = Provider.Codex, LoginEmail = "codex@example.com" };
        var map = await app.Profiles.Emails([own, noEmail, converted, codex]);
        Assert.Equal("own@example.com", map[own.Id]);
        Assert.False(map.ContainsKey(noEmail.Id));
        Assert.Equal("folder@example.com", map[converted.Id]);
        Assert.False(map.ContainsKey(codex.Id));
    }
}
