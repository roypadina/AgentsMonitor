using System.Reflection;
using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

public sealed class OpenRouterStoreTests
{
    private static readonly OpenRouterKeyUsage Capped = new()
    {
        Id = "hash-a", Label = "sk-or-v1-aaa...111", Limit = 20, LimitRemaining = 8, Usage = 50, UsageDaily = 3.2
    };
    private static readonly OpenRouterKeyUsage Plain = new()
    {
        Id = "hash-b", Label = "sk-or-v1-bbb...222", Usage = 9, UsageDaily = 0.41
    };

    private static async Task<AppStore> SetUp(SpendStore fixture, (string Name, int Session, int Week)[] accounts,
        OpenRouterKeyConfig[] keys, Seq<OpenRouterKeyUsage> usages, OpenRouterBalance? balance = null)
    {
        await fixture.LoadKeys(keys);
        fixture.ClaudeUsage = accounts.ToDictionary(account => account.Name, account => new UsageSnapshot(
            [new LimitInfo("session", account.Session), new LimitInfo("weekly_all", account.Week)], null, SpendStore.Now));
        var store = fixture.Store;
        if (accounts.Length > 0)
        {
            await store.SetAccounts(accounts.Select(account => new Account
            {
                Name = account.Name,
                Kind = new AccountKind.Local(Path.Combine(fixture.Home.UserHome, account.Name))
            }).ToArray(), []);
            await store.Refresh(force: true).WaitAsync(SpendStore.Timeout);
        }
        store.SetOpenRouterStateForTesting(new OpenRouterState.Ok(new OpenRouterSnapshot(usages, balance, null, SpendStore.Now)));
        return store;
    }

    private static string TrayText(SpendStore fixture) => TrayModel.MenuBarModel(
        fixture.Store.Accounts, fixture.Store.States, fixture.Store.Settings, fixture.Clock.GetUtcNow(),
        fixture.Store.OpenRouterTrayTexts).Text;

    [Fact]
    public Task TestMenuBarTextOrderWithTwoAccountsTwoKeysAndBalance() => SpendStore.Run(async fixture =>
    {
        var store = await SetUp(fixture, [("claude", 52, 10), ("claude2", 12, 5)],
            [new() { Id = "hash-a", Source = KeySource.Managed, Nickname = "prod-agent", Placement = Placement.MenuBar },
             new() { Id = "hash-b", Source = KeySource.Managed, Nickname = "research", Placement = Placement.MenuBar }],
            [Capped, Plain], new OpenRouterBalance(50, 8));
        store.Settings = store.Settings with { OpenRouter = store.Settings.OpenRouter with { BalancePlacement = Placement.MenuBar } };
        Assert.Equal("12% · o1 60% · o2 $0.41 · $42", TrayText(fixture));
    });

    [Fact]
    public Task TestOneAccountAndOneKeyKeepTags() => SpendStore.Run(async fixture =>
    {
        await SetUp(fixture, [("claude", 52, 10)],
            [new() { Id = "hash-a", Source = KeySource.Managed, Nickname = "agent1", Placement = Placement.MenuBar }], [Capped]);
        Assert.Equal("52% · o1 60%", TrayText(fixture));
    });

    [Fact]
    public Task TestSingleKeyDropsItsTag() => SpendStore.Run(async fixture =>
    {
        await SetUp(fixture, [],
            [new() { Id = "hash-a", Source = KeySource.Managed, Nickname = "agent1", Placement = Placement.MenuBar }], [Capped]);
        Assert.Equal("60%", TrayText(fixture));
    });

    [Fact]
    public Task TestKeySegments() => SpendStore.Run(async fixture =>
    {
        await SetUp(fixture, [],
            [new() { Id = "hash-a", Source = KeySource.Managed, Placement = Placement.MenuBar },
             new() { Id = "hash-b", Source = KeySource.Managed, Placement = Placement.MenuBar },
             new() { Id = "hash-c", Source = KeySource.Managed, Placement = Placement.Popover }],
            [Capped, new() { Id = "hash-b", Label = "x", UsageDaily = 3.2 },
             new() { Id = "hash-c", Label = "y", UsageDaily = 1 }]);
        Assert.Equal("o1 60% · o2 $3.20", TrayText(fixture));
    });

    [Fact]
    public Task TestNothingConfiguredLeavesMenuBarAsBefore() => SpendStore.Run(async fixture =>
    {
        var store = await SetUp(fixture, [("claude", 52, 10)], [], []);
        store.ApplyOpenRouter(null, fixture.Clock.GetUtcNow());
        Assert.Equal(new OpenRouterState.Idle(), store.OpenRouterState);
        Assert.Equal("52%", TrayText(fixture));

        var fetch = typeof(AppStore).GetMethod("FetchCurrentOpenRouter", BindingFlags.Instance | BindingFlags.NonPublic)!;
        var result = (Task<OpenRouterFetch?>)fetch.Invoke(store, [CancellationToken.None])!;
        Assert.Null(await result);
        await store.Refresh(force: true).WaitAsync(SpendStore.Timeout);
        Assert.Equal(0, fixture.OpenRouterRequests);
        Assert.Equal(new OpenRouterState.Idle(), store.OpenRouterState);
    });

    [Fact]
    public void TestTagsCollide()
    {
        OpenRouterKeyConfig[] keys =
        [
            new() { Id = "a", Source = KeySource.Managed, Nickname = "prod" },
            new() { Id = "b", Source = KeySource.Managed, Nickname = "research" }
        ];
        Assert.Equal(new Dictionary<string, string> { ["a"] = "o1", ["b"] = "o2" }, AppStore.OpenRouterTags(keys));
        OpenRouterKeyConfig[] distinct = [keys[0] with { Nickname = "box2" }, keys[1]];
        Assert.Equal(new Dictionary<string, string> { ["a"] = "o2", ["b"] = "o" }, AppStore.OpenRouterTags(distinct));
    }

    [Fact]
    public Task TestOpenRouterPercent() => SpendStore.Run(async fixture =>
    {
        var store = await SetUp(fixture, [], [], [Capped, new() { Id = "hash-b", Label = "x", UsageDaily = 3 }]);
        Assert.Equal(60, store.OpenRouterPercent("hash-a"));
        Assert.Null(store.OpenRouterPercent("hash-b"));
        store.SpendRules = [new SpendRule { Kind = SpendRuleKind.Spend, Scope = new SpendScope.AllKeys(), Window = SpendWindow.UtcDay, Threshold = 1 }];
        Assert.Null(store.OpenRouterPercent("hash-b"));
        store.SpendRules = [.. store.SpendRules, new SpendRule { Kind = SpendRuleKind.Spend, Scope = new SpendScope.EachKey(), Window = SpendWindow.UtcDay, Threshold = 4 }];
        Assert.Equal(75, store.OpenRouterPercent("hash-b"));
        store.SpendRules = [.. store.SpendRules, new SpendRule { Kind = SpendRuleKind.Spend, Scope = new SpendScope.Key("hash-b"), Window = SpendWindow.UtcDay, Threshold = 2 }];
        Assert.Equal(100, store.OpenRouterPercent("hash-b"));
        store.SpendRules = store.SpendRules.Select(rule => rule with { Enabled = false }).ToSeq();
        Assert.Null(store.OpenRouterPercent("hash-b"));
    });

    [Fact]
    public Task TestPlacementLists() => SpendStore.Run(async fixture =>
    {
        var placements = Enum.GetValues<Placement>();
        await fixture.LoadKeys(placements.Select(placement =>
            new OpenRouterKeyConfig { Id = placement.Stored(), Source = KeySource.Managed, Placement = placement }).ToArray());
        var store = fixture.Store;
        await store.SetAccounts(placements.Select(placement =>
            new Account { Name = placement.Stored(), Kind = new AccountKind.Remote(), Placement = placement }).ToArray(), []);
        Assert.Equal(new[] { "menuBar", "popover" }, store.PanelAccounts.Select(account => account.Name));
        Assert.Equal(new[] { "more" }, store.MoreAccounts.Select(account => account.Name));
        Assert.Equal(new[] { "menuBar", "popover" }, store.PanelKeys.Select(key => key.Id));
        Assert.Equal(new[] { "menuBar", "popover", "more" }, store.MoreKeys.Select(key => key.Id));
        Assert.Equal(1, store.HiddenKeyCount);
        Assert.True(store.ShowsMoreEntry);

        using var dirs = new TestDirs();
        var empty = new SpendStore(dirs.Home()).Store;
        try
        {
            await empty.SetAccounts([new Account { Name = "a", Kind = new AccountKind.Remote() }], []);
            Assert.False(empty.OpenRouterConfigured);
            Assert.False(empty.ShowsMoreEntry);
        }
        finally { await empty.Stop(); }
    });

    [Fact]
    public void TestMergedConfigs()
    {
        var pasted = new OpenRouterKeyConfig { Id = OpenRouter.PastedId(Guid.NewGuid()), Source = KeySource.Pasted, Nickname = "laptop" };
        Seq<OpenRouterKeyConfig> existing =
        [
            new() { Id = "h1", Source = KeySource.Managed, Nickname = "one", Placement = Placement.MenuBar },
            new() { Id = "h2", Source = KeySource.Managed },
            pasted
        ];
        Assert.Equal(existing, AppStore.MergedConfigs(existing, listing: null));

        var merged = AppStore.MergedConfigs(existing,
            [new() { Id = "h1", Name = "renamed", Label = "sk-or-v1-aaa...111" },
             new() { Id = "h3", Name = "three", Label = "sk-or-v1-ccc...333" }]);
        Assert.Equal(new[] { "h1", pasted.Id, "h3" }, merged.Select(key => key.Id));
        Assert.Equal(Placement.MenuBar, merged[0].Placement);
        Assert.Equal("one", merged[0].Nickname);
        Assert.Equal("renamed", merged[0].LastName);
        Assert.Equal(pasted, merged[1]);
        Assert.Equal(Placement.More, merged[2].Placement);
        Assert.Equal("sk-or-v1-ccc...333", merged[2].LastLabel);
    }

    [Fact]
    public void TestMergedConfigsKeepsCounted()
    {
        var merged = AppStore.MergedConfigs([new() { Id = "h1", Source = KeySource.Managed, Counted = false }],
            [new() { Id = "h1", Name = "n", Label = "l" }, new() { Id = "h2", Label = "l2" }]);
        Assert.Equal(new[] { false, true }, merged.Select(key => key.Counted));
    }

    [Fact]
    public void TestConfigDecodeCounted()
    {
        var old = OpenRouterKeyConfig.Read(JsonNode.Parse("""{"id":"h1","source":"managed","placement":"popover"}"""));
        Assert.NotNull(old);
        Assert.True(old.Counted);
        Assert.Equal(Placement.Popover, old.Placement);
        var config = old with { Counted = false };
        Assert.False(OpenRouterKeyConfig.Read(Json.Parse(Json.Bytes(config.Write())))!.Counted);
        var junk = OpenRouterKeyConfig.Read(JsonNode.Parse("""{"id":"h1","source":"pasted","counted":"yes"}"""));
        Assert.NotNull(junk);
        Assert.True(junk.Counted);
    }

    [Fact]
    public void TestShouldSample()
    {
        var last = new OpenRouterSample(1000, "k", 5);
        var at = DateTimeOffset.FromUnixTimeSeconds(1000);
        Assert.True(AppStore.ShouldSample(null, 5, at));
        Assert.False(AppStore.ShouldSample(last, 6, at + OpenRouterHistory.MinGap - TimeSpan.FromSeconds(1)));
        Assert.True(AppStore.ShouldSample(last, 6, at + OpenRouterHistory.MinGap));
        Assert.False(AppStore.ShouldSample(last, 5, at + OpenRouterHistory.FlatGap - TimeSpan.FromSeconds(1)));
        Assert.True(AppStore.ShouldSample(last, 5, at + OpenRouterHistory.FlatGap));
    }

    [Fact]
    public void TestSummary()
    {
        var snapshot = new OpenRouterSnapshot([Capped, Plain], new OpenRouterBalance(100, 57.83), null, SpendStore.Now);
        Assert.Equal("balance $42.17 · 14 keys", AppStore.OpenRouterSummary(new OpenRouterState.Ok(snapshot), 14));
        Assert.Equal("1 key", AppStore.OpenRouterSummary(new OpenRouterState.Ok(snapshot), 1, showBalance: false));
        Assert.Equal("checking…", AppStore.OpenRouterSummary(new OpenRouterState.Idle(), 3));
        Assert.Equal("management key expired", AppStore.OpenRouterSummary(
            new OpenRouterState.Failed("Management key expired — paste a new one in Settings"), 3));
        var pastedOnly = new OpenRouterSnapshot([Plain], null, "That's not a management key — paste a management key in Settings", SpendStore.Now);
        Assert.Equal("that's not a management key", AppStore.OpenRouterSummary(new OpenRouterState.Stale(pastedOnly, "x"), 1));
        Assert.Equal("", AppStore.OpenRouterSummary(new OpenRouterState.Ok(new OpenRouterSnapshot([], null, null, SpendStore.Now)), 0));
    }

    [Fact]
    public void TestFailedPollKeepsLastNumbers()
    {
        var last = new OpenRouterSnapshot([Plain], null, null, SpendStore.Now);
        var failure = new OpenRouterState.Failed("down");
        Assert.Equal(new OpenRouterState.Stale(last, "down"), AppStore.PreservingOpenRouter(failure, last));
        Assert.Equal(failure, AppStore.PreservingOpenRouter(failure, last: null));
    }

    [Fact]
    public Task TestForcedRefreshDuringPollRunsAgain() => SpendStore.Run(async fixture =>
    {
        var store = fixture.Store;
        // Swift exposes these flags to its tests. Set the busy flag without adding a request to the empty poll.
        var busy = typeof(AppStore).GetProperty(nameof(AppStore.IsRefreshing))!;
        var pending = typeof(AppStore).GetField("refreshPending", BindingFlags.Instance | BindingFlags.NonPublic)!;
        busy.SetValue(store, true);
        await store.Refresh();
        Assert.False((bool)pending.GetValue(store)!);
        await store.Refresh(force: true);
        Assert.True((bool)pending.GetValue(store)!);
        Assert.Null(store.LastRefresh);

        busy.SetValue(store, false);
        await store.Refresh().WaitAsync(SpendStore.Timeout);
        Assert.False((bool)pending.GetValue(store)!);
        Assert.False(store.IsRefreshing);
        Assert.NotNull(store.LastRefresh);
        Assert.Equal(0, fixture.OpenRouterRequests);
    });
}
