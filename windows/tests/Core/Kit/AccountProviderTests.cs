using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

public sealed class AccountProviderTests
{
    [Fact]
    public void TestBlobWithoutProviderDecodesAsClaude()
    {
        using var dirs = new TestDirs();
        var blob = Assert.IsType<JsonArray>(Json.Parse(KitTestData.OldAccountBlob(dirs.Home())));
        Assert.Equal(Provider.Claude, Account.Read(blob[0])?.Provider);
    }

    [Fact]
    public void TestProviderRoundTrips()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var account = new Account { Name = "codex", Kind = new AccountKind.Local(Path.Combine(home.UserHome, ".codex")), Provider = Provider.Codex };
        var blob = new JsonArray(account.Write());
        var decoded = Assert.IsType<JsonArray>(Json.Parse(Json.Bytes(blob)));

        Assert.Equal(Provider.Codex, Account.Read(decoded[0])?.Provider);
    }
}
