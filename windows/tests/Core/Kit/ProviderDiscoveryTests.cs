namespace AgentsMonitor.Tests;

public sealed class ProviderDiscoveryTests
{
    [Fact]
    public async Task TestProfileDirsGlobsPrefixedDirectoriesOnly()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var clock = new TestClock(KitTestData.At);
        string Folder(string name) => Directory.CreateDirectory(Path.Combine(home.UserHome, name)).FullName;
        string codex = Folder(".codex");
        string work = Folder(".codex-work");
        string claude = Folder(".claude");
        foreach (string path in new[] { codex, work })
            KitTestData.WriteLoginFile(Path.Combine(path, CodexAuthFile.FileName), """{"tokens":{"access_token":"at"}}""", clock);
        KitTestData.WriteLoginFile(ClaudeProfiles.LoginFile(claude), """{"claudeAiOauth":{"accessToken":"at"}}""", clock);
        File.WriteAllText(Path.Combine(home.UserHome, ".codex.json"), "{}");

        var profiles = new ClaudeProfiles(home, new LoginFiles(home, clock), clock);
        var accounts = await profiles.DiscoverAccounts();

        Assert.Equal(new[] { codex, work }, accounts.Where(account => account.Provider == Provider.Codex).Select(account => account.LocalPath));
        Assert.Equal(new[] { claude }, accounts.Where(account => account.Provider == Provider.Claude).Select(account => account.LocalPath));
    }

    [Fact]
    public async Task TestCodexAccountRejectsDirWithoutLogin()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var clock = new TestClock(KitTestData.At);
        var profiles = new ClaudeProfiles(home, new LoginFiles(home, clock), clock);

        Assert.Null(await profiles.CodexAccount(dirs.New("empty")));
    }
}
