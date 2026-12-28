using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

public sealed class PlacementTests
{
    private const string Base = "\"id\":\"11111111-1111-1111-1111-111111111111\",\"name\":\"a\",\"kind\":{\"remote\":{}}";
    private static Account Decode(string json) => Assert.IsType<Account>(Account.Read(JsonNode.Parse(json)));

    [Fact] public void LegacyDecode()
    {
        Assert.Equal(Placement.Popover, Decode("{" + Base + ",\"showInMenuBar\":false}").Placement);
        Assert.Equal(Placement.MenuBar, Decode("{" + Base + ",\"showInMenuBar\":true}").Placement);
        Assert.Equal(Placement.MenuBar, Decode("{" + Base + "}").Placement);
        Assert.Equal(Placement.Hidden, Decode("{" + Base + ",\"placement\":\"hidden\",\"showInMenuBar\":true}").Placement);
    }
    [Fact] public void EncodeWritesPlacementAndLegacyKey()
    {
        var json = (Decode("{" + Base + "}") with { Placement = Placement.More }).Write().ToJsonString();
        Assert.Contains("\"placement\":\"more\"", json);
        Assert.Contains("\"showInMenuBar\":false", json);
        Assert.Equal(Placement.More, Decode(json).Placement);
    }
    [Fact] public void CheckboxesToLadder()
    {
        (bool show, bool collapsed, bool tray, Placement expected)[] cases = [
            (false, false, false, Placement.Hidden), (false, true, false, Placement.Hidden), (false, false, true, Placement.Hidden), (false, true, true, Placement.Hidden),
            (true, false, false, Placement.More), (true, true, false, Placement.Popover), (true, true, true, Placement.MenuBar), (true, false, true, Placement.More)];
        foreach (var (show, collapsed, tray, expected) in cases) Assert.Equal(expected, Placements.From(show, collapsed, tray));
        foreach (var p in Enum.GetValues<Placement>())
        {
            Assert.Equal(p, Placements.From(p.ShowsOnMore(), p.ShowsInPopover(), p.ShowsInMenuBar()));
            Assert.True(!p.ShowsInMenuBar() || p.ShowsInPopover());
            Assert.True(!p.ShowsInPopover() || p.ShowsOnMore());
        }
    }
    [Fact] public void CheckboxSetters()
    {
        Assert.Equal(Placement.MenuBar, Placement.More.WithMenuBar(true));
        Assert.Equal(Placement.Popover, Placement.MenuBar.WithMenuBar(false));
        Assert.Equal(Placement.More, Placement.MenuBar.WithPopover(false));
        Assert.Equal(Placement.Popover, Placement.More.WithPopover(true));
        Assert.Equal(Placement.Hidden, Placement.MenuBar.WithMore(false));
        Assert.Equal(Placement.More, Placement.Hidden.WithMore(true));
        Assert.Equal(Placement.Hidden, Placement.Hidden.WithPopover(true));
        Assert.Equal(Placement.Hidden, Placement.Hidden.WithMenuBar(true));
    }

    [Fact]
    public void ProviderOpenRouter()
    {
        Assert.Equal(4, Enum.GetValues<Provider>().Length);
        Assert.Null(Provider.OpenRouter.ConfigDirPrefix());
    }

    [Fact] public void CompactLimitsAndTags()
    {
        static LimitInfo Limit(string kind, int percent, string? model = null) => new(kind, percent, model: model);
        var now = DateTimeOffset.FromUnixTimeSeconds(1000000);
        var snap = new UsageSnapshot([Limit("code_review", 5), Limit("weekly_scoped", 10, "Opus"), Limit("weekly_scoped", 49, "Fable"), Limit("weekly_all", 12), Limit("session", 52)], null, now);
        Assert.Equal(new[] { "session", "weekly_all", "weekly_scoped" }, snap.CompactLimits.Select(x => x.Kind));
        Assert.Equal(new[] { "5h", "7d", "F" }, snap.CompactLimits.Select(x => x.ShortTag));
        var codex = new UsageSnapshot([Limit("session", 1), Limit("weekly_all", 2), Limit("code_review", 3)], null, now);
        Assert.Equal(new[] { "5h", "7d", "CR" }, codex.CompactLimits.Select(x => x.ShortTag));
        Assert.Equal("FB", Limit("foo_bar", 1).ShortTag);
    }

    [Fact]
    public void ShortCountdown()
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(1_000_000);
        Assert.Equal("0m", Words.ShortCountdown(now, now));
        Assert.Equal("0m", Words.ShortCountdown(now.AddSeconds(59), now));
        Assert.Equal("3h 5m", Words.ShortCountdown(now.AddSeconds(3 * 3600 + 5 * 60), now));
    }

    [Fact]
    public Task MoveAccounts() => OneThread.Run(async () =>
    {
        await using var test = new LimitStore(DateTimeOffset.FromUnixTimeSeconds(1_000_000));
        var store = test.Store;
        await store.SetAccounts(new[] { "a", "b", "c" }.Select(name => new Account
        {
            Name = name, Kind = new AccountKind.Remote(),
        }).ToArray(), []);
        store.MoveAccounts([0], 3);
        Assert.Equal(["b", "c", "a"], store.Accounts.Select(a => a.Name));
        store.MoveAccounts([2], 0);
        Assert.Equal(["a", "b", "c"], store.Accounts.Select(a => a.Name));
        store.MoveAccounts([1], 3);
        Assert.Equal(["a", "c", "b"], store.Accounts.Select(a => a.Name));
        store.MoveAccounts([1], 0);
        Assert.Equal(["c", "a", "b"], store.Accounts.Select(a => a.Name));
    });

    [Fact]
    public Task RenameAccount() => OneThread.Run(async () =>
    {
        await using var test = new LimitStore(DateTimeOffset.FromUnixTimeSeconds(1_000_000));
        var store = test.Store;
        var old = new Account { Name = "old", Kind = new AccountKind.Remote() };
        await store.SetAccounts([old], []);
        var changes = new AccountChanges(test.Home, test.LoginFiles, test.Profiles, test.Credentials, store, new NoQuestions(),
            (_, _) => throw new InvalidOperationException());

        await changes.Rename(old.Id, "  Work \n");
        Assert.Equal("Work", store.Accounts[0].Name);
        await changes.Rename(old.Id, "   ");
        Assert.Equal("Work", store.Accounts[0].Name);
        await changes.Rename(Guid.NewGuid(), "Other");
        Assert.Equal("Work", store.Accounts[0].Name);
    });

    private sealed class NoQuestions : IQuestions
    {
        public bool InFront => throw new InvalidOperationException();
        public Task<int?> Choose(string title, string text, IReadOnlyList<string> options) => throw new InvalidOperationException();
        public Task<bool> Ask(string title, string text, string yes, bool danger) => throw new InvalidOperationException();
        public Task Tell(string title, string text) => throw new InvalidOperationException();
    }
}
