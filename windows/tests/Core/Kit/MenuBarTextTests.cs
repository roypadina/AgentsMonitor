namespace AgentsMonitor.Tests;

public sealed class MenuBarTextTests
{
    private static readonly string[] TwoNames = ["claude", "claude2"];

    private static Task WithStore(string[] names, int[]?[] limits, Func<AppStore, Task> test,
        int?[]? spendMinor = null, Provider[]? providers = null) => OneThread.Run(async () =>
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var accounts = names.Select((name, index) => KitTestData.Local(home, name, providers?[index] ?? Provider.Claude)).ToArray();
        var snapshots = accounts.Select((account, index) => (account.Id, Snapshot: Snapshot(limits[index], spendMinor?[index])))
            .ToDictionary(pair => pair.Id, pair => pair.Snapshot);
        var store = KitStore.Create(home, new TestClock(KitTestData.At), snapshots);
        try
        {
            await store.SetAccounts(accounts, []);
            await store.Refresh();
            await test(store);
        }
        finally { await store.Stop(); }
    });

    private static Task WithStore(string[] names, int[]?[] limits, Action<AppStore> test,
        int?[]? spendMinor = null, Provider[]? providers = null) =>
        WithStore(names, limits, store =>
        {
            test(store);
            return Task.CompletedTask;
        }, spendMinor, providers);

    private static UsageSnapshot? Snapshot(int[]? percents, int? spendMinor)
    {
        if (percents is null) return null;
        string[] kinds = ["session", "weekly_all", "weekly_scoped"];
        var limits = kinds.Zip(percents, (kind, percent) =>
            new LimitInfo(kind, percent, model: kind == "weekly_scoped" ? "Fable" : null));
        var spend = spendMinor is { } used ? new SpendInfo(used, 80_000, 2, "USD", used * 100 / 80_000, Severity.Normal, true) : null;
        return new UsageSnapshot(limits, spend, KitTestData.At);
    }

    private static TrayModel Tray(AppStore store) =>
        TrayModel.MenuBarModel(store.Accounts, store.States, store.Settings, KitTestData.At);

    [Fact]
    public Task TestDefaultNumberFollowsTheAccountWithTheMostRoom() =>
        WithStore(TwoNames, [[37, 85, 100], [10, 28, 12]], store =>
        {
            var tray = Tray(store);
            Assert.Equal("28%", tray.Text);
            Assert.Equal("claude2", tray.NumberAccount);
            Assert.Equal(new[] { 85, 28 }, tray.Marks.Select(mark => mark.Percent));
            Assert.Equal(new[] { false, true }, tray.Marks.Select(mark => mark.Followed));
        });

    [Fact]
    public Task TestNumberFollowsWorstLocalOrAChosenAccount() =>
        WithStore(TwoNames, [[37, 85, 100], [10, 28, 12]], store =>
        {
            store.Settings = store.Settings with { Look = store.Settings.Look with { NumberFollows = NumberFollow.Worst } };
            Assert.Equal("85%", Tray(store).Text);
            store.Settings = store.Settings with { Look = store.Settings.Look with { NumberFollows = NumberFollow.Local } };
            Assert.Equal("85%", Tray(store).Text);
            store.Settings = store.Settings with { Look = store.Settings.Look with { NumberFollows = Json.Id(store.Accounts[1].Id) } };
            Assert.Equal("28%", Tray(store).Text);
            store.Settings = store.Settings with { Look = store.Settings.Look with { NumberFollows = Json.Id(Guid.NewGuid()) } };
            Assert.Equal("28%", Tray(store).Text);
        });

    [Fact]
    public Task TestNumberSourceSelectsTheRequestedLimit() =>
        WithStore(["claude"], [[37, 85, 100]], store =>
        {
            store.Settings = store.Settings with { Look = store.Settings.Look with { NumberSource = LimitSource.Session } };
            Assert.Equal("37%", Tray(store).Text);
            store.Settings = store.Settings with { Look = store.Settings.Look with { NumberSource = LimitSource.Week } };
            Assert.Equal("85%", Tray(store).Text);
            store.Settings = store.Settings with { Look = store.Settings.Look with { NumberSource = LimitSource.All } };
            Assert.Equal("100%", Tray(store).Text);
            store.Settings = store.Settings with { Look = store.Settings.Look with { NumberSource = LimitSource.Higher } };
            Assert.Equal("85%", Tray(store).Text);
        });

    [Fact]
    public Task TestNumberVisibility() =>
        WithStore(["claude"], [[37, 60, 10]], store =>
        {
            store.Settings = store.Settings with { Look = store.Settings.Look with { NumberVisible = NumberVisible.FromWarn } };
            Assert.Empty(Tray(store).Text);
            store.Settings = store.Settings with { Look = store.Settings.Look with { WarnFrom = 60 } };
            Assert.Equal("60%", Tray(store).Text);
            store.Settings = store.Settings with { Look = store.Settings.Look with { NumberVisible = NumberVisible.Never } };
            Assert.Empty(Tray(store).Text);
            Assert.Single(Tray(store).Marks);
        });

    [Fact]
    public Task TestExtraUsageTotalAppendedWhenEnabled() =>
        WithStore(TwoNames, [[37, 85, 100], [10, 28, 12]], store =>
        {
            store.Settings = store.Settings with { MenuBarShowSpend = true };
            Assert.Equal("28% · $739", Tray(store).Text);
        }, spendMinor: [73_859, 0]);

    [Fact]
    public Task TestOnlyMenuBarAccountsCount() =>
        WithStore(TwoNames, [[37, 85, 100], [10, 28, 12]], async store =>
        {
            var hidden = store.Accounts[1];
            await store.SetAccounts([store.Accounts[0], hidden with { Placement = hidden.Placement.WithMenuBar(false) }], []);

            Assert.Equal("85%", Tray(store).Text);
            Assert.Single(Tray(store).Marks);
        });

    [Fact]
    public Task TestMarkScopeAndSource() =>
        WithStore(TwoNames, [[37, 85, 100], [100, 28, 12]], store =>
        {
            Assert.False(store.IsBlocked(store.Accounts[0].Id));
            Assert.True(store.IsBlocked(store.Accounts[1].Id));
            store.Settings = store.Settings with { Look = store.Settings.Look with { MarkSource = LimitSource.Session } };
            Assert.Equal(new[] { 37, 100 }, Tray(store).Marks.Select(mark => mark.Percent));
            store.Settings = store.Settings with { Look = store.Settings.Look with { MarkScope = MarkScope.None } };
            Assert.Empty(Tray(store).Marks);
            Assert.Equal("85%", Tray(store).Text);
        });

    [Fact]
    public Task TestClaudeOnlyMarksSkipCodex() =>
        WithStore(["claude", "codex"], [[10, 20, 0], [5, 5, 0]], store =>
        {
            store.Settings = store.Settings with { Look = store.Settings.Look with { MarkScope = MarkScope.Claude } };
            Assert.Equal(new[] { "claude" }, Tray(store).Marks.Select(mark => mark.Name));
        }, providers: [Provider.Claude, Provider.Codex]);

    [Fact]
    public async Task TestAccountsWithoutDataAreSkipped()
    {
        await WithStore(TwoNames, [null, [10, 28, 12]], store =>
        {
            Assert.Equal("28%", Tray(store).Text);
            Assert.Single(Tray(store).Marks);
        });
        await WithStore(["claude"], [null], store => Assert.Empty(Tray(store).Text));
    }

    [Fact]
    public void TestLevelUsesTheDisplayThresholdsAndServerWarnings()
    {
        var look = new Look();

        Assert.Equal(0, look.Level(74));
        Assert.Equal(1, look.Level(75));
        Assert.Equal(1, look.Level(99));
        Assert.Equal(2, look.Level(100));
        Assert.Equal(1, look.Level(10, Severity.Warning));
    }
}
