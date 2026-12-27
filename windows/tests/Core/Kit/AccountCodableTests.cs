using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

public sealed class AccountCodableTests
{
    [Fact]
    public void TestOldAccountBlobDecodesWithDefaults()
    {
        using var dirs = new TestDirs();
        var blob = Assert.IsType<JsonArray>(Json.Parse(KitTestData.OldAccountBlob(dirs.Home())));
        var account = Account.Read(Assert.Single(blob));

        Assert.NotNull(account);
        Assert.Equal("claude", account.Name);
        Assert.True(account.NtfyEnabled);
        Assert.True(account.Placement.ShowsInMenuBar());
    }
}
