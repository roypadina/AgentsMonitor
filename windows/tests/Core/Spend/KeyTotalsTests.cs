using System.Globalization;
using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

public sealed class KeyTotalsTests
{
    private static readonly SpendSources BothOk = new(ProviderData.Ok, ProviderData.Ok);
    private static DateTimeOffset Utc(string text) => DateTimeOffset.Parse(text, CultureInfo.InvariantCulture);

    private static Seq<AnthropicDaySpend> Series(DateTimeOffset through, double lastEstimate = 0)
    {
        var today = OpenRouter.UtcDayStart(through);
        return Enumerable.Range(0, 31).Reverse().Select(back =>
            new AnthropicDaySpend(today.AddDays(-back), 1, back == 0 ? lastEstimate : 0)).ToSeq();
    }

    private static AnthropicKeySpend AnKey(string id, Seq<AnthropicDaySpend> daily) =>
        new(id, id, null, 30, 0, true, daily, []);

    private static KeyLine Line(KeyProvider provider, string id, double? amount = 1,
        Placement placement = Placement.More, bool counted = true, bool stale = false) =>
        new(new KeyRef(provider, id), id, placement, counted, amount, amount * 2, amount * 3, stale);

    [Fact]
    public void TestAnthropicCalendarWindows()
    {
        var now = Utc("2026-12-31T10:00:00Z");
        var key = AnKey("a", Series(now, lastEstimate: 0.5));
        var day = key.Spend(SpendWindow.UtcDay, now);
        var week = key.Spend(SpendWindow.UtcWeek, now);
        var month = key.Spend(SpendWindow.UtcMonth, now);
        Assert.NotNull(day);
        Assert.NotNull(week);
        Assert.NotNull(month);
        Assert.Equal(1.5, day.Value, tolerance: 1e-9);
        Assert.Equal(4.5, week.Value, tolerance: 1e-9);
        Assert.Equal(31.5, month.Value, tolerance: 1e-9);
    }

    [Fact]
    public void TestAnthropicMondayWeekStart()
    {
        var monday = Utc("2026-12-07T08:00:00Z");
        Assert.Equal(1, AnKey("a", Series(monday)).Spend(SpendWindow.UtcWeek, monday));
        var sunday = Utc("2026-12-06T23:00:00Z");
        Assert.Equal(7, AnKey("a", Series(sunday)).Spend(SpendWindow.UtcWeek, sunday));
        Assert.Equal(6, AnKey("a", Series(sunday)).Spend(SpendWindow.UtcMonth, sunday));
    }

    [Fact]
    public void TestAnthropicNilCases()
    {
        var now = Utc("2026-12-10T05:00:00Z");
        Assert.Null(AnKey("a", []).Spend(SpendWindow.UtcDay, now));
        Assert.Null(AnKey("a", Series(now)).Spend(SpendWindow.Last24h, now));
        Assert.Null(AnKey("a", Series(now)).Spend(SpendWindow.LastHour, now));
    }

    [Fact]
    public void TestLinesBothProviders()
    {
        OpenRouterKeyConfig[] configs =
        [
            new() { Id = "h1", Source = KeySource.Managed, Nickname = "ci", Placement = Placement.Popover },
            new() { Id = "p", Source = KeySource.Pasted, Counted = false },
            new() { Id = "new", Source = KeySource.Managed }
        ];
        var failed = new OpenRouterKeyUsage { Id = "p", Label = "sk-or-v1-ppp...999", UsageDaily = 9, Error = "Key rejected" };
        var router = new OpenRouterSnapshot(
            [new() { Id = "h1", Label = "l", UsageDaily = 1, UsageWeekly = 2, UsageMonthly = 3 }, failed],
            null, null, SpendStore.Now);
        var fetched = Utc("2025-03-12T10:00:00Z");
        var anthropic = new AnthropicSpendSnapshot([AnKey("apikey_A", Series(fetched)), AnKey("apikey_B", [])],
            fetched, null, fetched, []);
        var lines = SpendTotals.Lines(configs, new OpenRouterState.Ok(router), new AnthropicSpendState.Ok(anthropic),
            new Dictionary<string, KeyPrefs> { ["apikey_A"] = new() { Placement = Placement.Hidden, Counted = false } });

        Assert.Equal(new[] { "or:h1", "or:p", "or:new", "an:apikey_A", "an:apikey_B" }, lines.Select(line => line.Ref.ToString()));
        Assert.Equal("ci", lines[0].Name);
        Assert.Equal(Placement.Popover, lines[0].Placement);
        Assert.Equal(new double?[] { 1, 2, 3 }, new[] { lines[0].Today, lines[0].Week, lines[0].Month });
        Assert.False(lines[1].IsRead);
        Assert.False(lines[1].Counted);
        Assert.False(lines[2].IsRead);
        Assert.Equal(new double?[] { 1, 3, 12 }, new[] { lines[3].Today, lines[3].Week, lines[3].Month });
        Assert.Equal(Placement.Hidden, lines[3].Placement);
        Assert.False(lines[3].Counted);
        Assert.False(lines[4].IsRead);
        Assert.Equal(Placement.More, lines[4].Placement);
        Assert.True(lines[4].Counted);
        Assert.DoesNotContain(lines, line => line.Stale);
    }

    [Fact]
    public void TestLinesStaleAndNoSnapshot()
    {
        OpenRouterKeyConfig[] configs = [new() { Id = "h1", Source = KeySource.Managed }];
        var router = new OpenRouterSnapshot([new() { Id = "h1", Label = "l", UsageDaily = 1 }], null, null, SpendStore.Now);
        var now = Utc("2026-12-10T05:00:00Z");
        var anthropic = new AnthropicSpendSnapshot([AnKey("a", Series(now))], now, null, now, []);
        var prefs = new Dictionary<string, KeyPrefs>();
        var stale = SpendTotals.Lines(configs, new OpenRouterState.Stale(router, "offline"),
            new AnthropicSpendState.Failed("offline", anthropic), prefs);

        Assert.Equal(new[] { true, true }, stale.Select(line => line.Stale));
        Assert.Empty(SpendTotals.Lines(configs, new OpenRouterState.Idle(), new AnthropicSpendState.Loading(), prefs));
        Assert.Empty(SpendTotals.Lines(configs, new OpenRouterState.Failed("x"), new AnthropicSpendState.Failed("x", null), prefs));
        Assert.Empty(SpendTotals.Lines([], new OpenRouterState.Ok(router), new AnthropicSpendState.Off(), prefs));
    }

    [Fact]
    public void TestSources()
    {
        var now = SpendStore.Now;
        var router = new OpenRouterSnapshot([], null, null, now);
        var anthropic = new AnthropicSpendSnapshot([], now, null, now, []);
        static SpendSources Sources(OpenRouterState router, bool configured = true, AnthropicSpendState? anthropic = null) =>
            SpendTotals.Sources(router, configured, anthropic ?? new AnthropicSpendState.Off());

        Assert.Equal(ProviderData.Off, Sources(new OpenRouterState.Ok(router), false).OpenRouter);
        Assert.Equal(ProviderData.NotLoaded, Sources(new OpenRouterState.Idle()).OpenRouter);
        Assert.Equal(ProviderData.NotLoaded, Sources(new OpenRouterState.Failed("x")).OpenRouter);
        Assert.Equal(ProviderData.Ok, Sources(new OpenRouterState.Ok(router)).OpenRouter);
        Assert.Equal(ProviderData.OkStale, Sources(new OpenRouterState.Stale(router, "x")).OpenRouter);
        Assert.Equal(ProviderData.Off, Sources(new OpenRouterState.Idle(), true, new AnthropicSpendState.Off()).Anthropic);
        Assert.Equal(ProviderData.NotLoaded, Sources(new OpenRouterState.Idle(), true, new AnthropicSpendState.Loading()).Anthropic);
        Assert.Equal(ProviderData.NotLoaded, Sources(new OpenRouterState.Idle(), true, new AnthropicSpendState.Failed("x", null)).Anthropic);
        Assert.Equal(ProviderData.Ok, Sources(new OpenRouterState.Idle(), true, new AnthropicSpendState.Ok(anthropic)).Anthropic);
        Assert.Equal(ProviderData.OkStale, Sources(new OpenRouterState.Idle(), true, new AnthropicSpendState.Failed("x", anthropic)).Anthropic);
    }

    [Fact]
    public void TestMainCountsCountedKeysOnly()
    {
        KeyLine[] lines =
        [
            Line(KeyProvider.OpenRouter, "a", 1), Line(KeyProvider.OpenRouter, "b", 100, counted: false),
            Line(KeyProvider.Anthropic, "c", 2, Placement.Hidden), Line(KeyProvider.Anthropic, "d", null)
        ];
        var total = SpendTotals.Main(lines, BothOk);
        Assert.Equal(new double[] { 3, 6, 9 }, new[] { total.Today, total.Week, total.Month });
        Assert.Equal(2, total.Keys);
        Assert.Equal(1, total.Hidden);
        Assert.Equal(1, total.Unread);
        Assert.True(total.IsPartial);
        Assert.False(total.IsWaiting);
    }

    [Fact]
    public void TestMainNotLoadedProviderAndStale()
    {
        var notLoaded = SpendTotals.Main([Line(KeyProvider.OpenRouter, "a")], new SpendSources(ProviderData.Ok, ProviderData.NotLoaded));
        Assert.Equal(1, notLoaded.Unread);
        Assert.Equal(1, notLoaded.Keys);
        var off = SpendTotals.Main([Line(KeyProvider.OpenRouter, "a")], new SpendSources(ProviderData.Ok, ProviderData.Off));
        Assert.False(off.IsPartial);
        var stale = SpendTotals.Main([Line(KeyProvider.OpenRouter, "a", stale: true)], BothOk);
        Assert.True(stale.Stale);
        Assert.True(stale.IsPartial);
        var waiting = SpendTotals.Main([], new SpendSources(ProviderData.NotLoaded, ProviderData.NotLoaded));
        Assert.True(waiting.IsWaiting);
        Assert.Equal(2, waiting.Unread);
    }

    [Fact]
    public void TestGroupIgnoresCountedAndResolvesRefs()
    {
        KeyLine[] lines = [Line(KeyProvider.OpenRouter, "a", 1, counted: false), Line(KeyProvider.Anthropic, "b", 2, Placement.Hidden)];
        var group = new SpendGroup
        {
            Name = "Devs",
            Members = [new(KeyProvider.OpenRouter, "a"), new(KeyProvider.Anthropic, "b"),
                new(KeyProvider.Anthropic, "gone"), new(KeyProvider.OpenRouter, "gone")]
        };
        var total = SpendTotals.Group(group, lines, BothOk);
        Assert.Equal(new double[] { 3, 6, 9 }, new[] { total.Today, total.Week, total.Month });
        Assert.Equal(2, total.Keys);
        Assert.Equal(1, total.Hidden);
        Assert.Equal(2, total.Missing);
        Assert.False(total.IsPartial);

        var off = SpendTotals.Group(group, [Line(KeyProvider.OpenRouter, "a")], new SpendSources(ProviderData.Ok, ProviderData.Off));
        Assert.Equal(2, off.Off);
        Assert.Equal(1, off.Missing);
        Assert.False(off.IsPartial);

        var unread = SpendTotals.Group(group, [Line(KeyProvider.OpenRouter, "a")], new SpendSources(ProviderData.Ok, ProviderData.NotLoaded));
        Assert.Equal(2, unread.Unread);
        Assert.True(unread.IsPartial);
        Assert.False(unread.IsWaiting);
    }

    [Fact]
    public void TestGroupEdgeCases()
    {
        Assert.Equal(new SpendTotal(), SpendTotals.Group(new SpendGroup { Name = "Empty" }, [Line(KeyProvider.OpenRouter, "a")], BothOk));
        var shared = new KeyRef(KeyProvider.OpenRouter, "a");
        KeyLine[] lines = [Line(KeyProvider.OpenRouter, "a", 1)];
        var g1 = SpendTotals.Group(new SpendGroup { Name = "1", Members = [shared] }, lines, BothOk);
        var g2 = SpendTotals.Group(new SpendGroup { Name = "2", Members = [shared] }, lines, BothOk);
        Assert.Equal(3, g1.Month);
        Assert.Equal(3, g2.Month);
        Assert.Equal(3, SpendTotals.Main(lines, BothOk).Month);
        var waiting = SpendTotals.Group(new SpendGroup { Name = "w", Members = [new(KeyProvider.Anthropic, "x")] },
            [], new SpendSources(ProviderData.Off, ProviderData.NotLoaded));
        Assert.True(waiting.IsWaiting);
        var broken = new KeyRef(KeyProvider.OpenRouter, "revoked");
        var failed = SpendTotals.Group(new SpendGroup { Name = "f", Members = [broken] },
            [Line(KeyProvider.OpenRouter, "revoked", null)], BothOk);
        Assert.False(failed.IsWaiting);
        Assert.True(failed.IsPartial);
        Assert.False(SpendTotals.Main([Line(KeyProvider.OpenRouter, "revoked", null)], BothOk).IsWaiting);
    }

    [Fact]
    public void TestBreakdown()
    {
        KeyLine[] lines =
        [
            Line(KeyProvider.OpenRouter, "small", 1), Line(KeyProvider.Anthropic, "big", 5), Line(KeyProvider.Anthropic, "unread", null),
            Line(KeyProvider.Anthropic, "h1", 2, Placement.Hidden), Line(KeyProvider.OpenRouter, "h2", 1, Placement.Hidden),
            Line(KeyProvider.Anthropic, "other", 50)
        ];
        var members = new[] { "small", "big", "unread", "h1", "h2" }.Select(id =>
            new KeyRef(id is "small" or "h2" ? KeyProvider.OpenRouter : KeyProvider.Anthropic, id)).ToSeq();
        var breakdown = SpendTotals.Breakdown(new SpendGroup { Name = "g", Members = members }, lines);
        Assert.Equal(new[] { "big", "small", "unread" }, breakdown.Rows.Select(line => line.Name));
        Assert.Equal(2, breakdown.HiddenCount);
        Assert.Equal(9, breakdown.HiddenMonth);
    }

    [Fact]
    public void TestVisibilityRows()
    {
        var lines = Enum.GetValues<Placement>().Select(placement => Line(KeyProvider.OpenRouter, placement.Stored(), placement: placement)).ToArray();
        var collapsed = SpendTotals.Visible(lines, collapsed: true);
        Assert.Equal(new[] { "menuBar", "popover" }, collapsed.Shown.Select(line => line.Name));
        Assert.Equal(1, collapsed.More);
        Assert.Equal(1, collapsed.Hidden);
        var expanded = SpendTotals.Visible(lines, collapsed: false);
        Assert.Equal(new[] { "menuBar", "popover", "more" }, expanded.Shown.Select(line => line.Name));
        Assert.Equal(0, expanded.More);
        Assert.Equal(1, expanded.Hidden);
    }

    [Fact]
    public void TestCountedDaily()
    {
        var now = Utc("2026-12-10T05:00:00Z");
        AnthropicKeySpend[] keys = [AnKey("a", Series(now, lastEstimate: 0.5)), AnKey("b", Series(now)), AnKey("off", Series(now))];
        var daily = SpendTotals.CountedDaily(keys, new Dictionary<string, KeyPrefs> { ["off"] = new() { Counted = false } });
        Assert.Equal(31, daily.Count);
        Assert.Equal(2, daily.LastOrDefault()?.ActualUsd);
        Assert.Equal(0.5, daily.LastOrDefault()?.EstimatedUsd);
        Assert.Equal(Utc("2026-11-10T00:00:00Z"), daily.FirstOrDefault()?.Day);
        Assert.Empty(SpendTotals.CountedDaily([.. keys, AnKey("empty", [])], new Dictionary<string, KeyPrefs>()));
        Assert.NotEmpty(SpendTotals.CountedDaily([.. keys, AnKey("empty", [])],
            new Dictionary<string, KeyPrefs> { ["empty"] = new() { Counted = false } }));
    }

    [Fact]
    public void TestFromPins()
    {
        Assert.Empty(SpendTotals.FromPins(""));
        Assert.Equal(new Dictionary<string, KeyPrefs>
        {
            ["apikey_1"] = new() { Placement = Placement.Popover },
            ["apikey_2"] = new() { Placement = Placement.Popover }
        }, SpendTotals.FromPins("apikey_1 apikey_2"));
    }

    [Fact]
    public Task TestMigrationRunsOnce() => SpendStore.Run(async fixture =>
    {
        const string legacy = "anthropicSpendPinnedKeys";
        fixture.WriteState(new JsonObject { [legacy] = "apikey_1 apikey_2" });
        await fixture.StartAndWaitForPoll();
        var store = fixture.Store;
        Assert.Equal(2, store.AnthropicKeyPrefs.Count);
        await store.SetPlacement(Placement.More, [new(KeyProvider.Anthropic, "apikey_1"), new(KeyProvider.Anthropic, "apikey_2")]);
        await store.Save();

        var root = fixture.ReadState();
        root[legacy] = "apikey_3";
        fixture.WriteState(root);
        Assert.Empty(new StateFile(fixture.Home).Load().AnthropicKeyPrefs);
        Assert.Equal("apikey_3", Json.Str(fixture.ReadState(), legacy));
    });

    [Fact]
    public Task TestKeyTotalsPersistence() => SpendStore.Run(async fixture =>
    {
        const string period = "AgentsMonitor.anthropicPeriod";
        var file = new StateFile(fixture.Home);
        Assert.Equal(AnthropicPeriod.Last30Days, file.Load().AnthropicPeriod);
        Assert.Empty(file.Load().SpendGroups);

        var store = fixture.Store;
        store.AnthropicPeriod = AnthropicPeriod.Calendar;
        await store.AddSpendGroup("Devs", [new(KeyProvider.OpenRouter, "pasted:X")]);
        await store.SetAnthropicCounted(false, "apikey_1");
        await store.Save();

        var root = fixture.ReadState();
        Assert.Equal("calendar", Json.Str(root, period));
        var loaded = file.Load();
        Assert.Equal(AnthropicPeriod.Calendar, loaded.AnthropicPeriod);
        Assert.Equal(store.SpendGroups, loaded.SpendGroups);
        Assert.Equal(store.AnthropicKeyPrefs, loaded.AnthropicKeyPrefs);
        root[period] = "weekly";
        fixture.WriteState(root);
        Assert.Equal(AnthropicPeriod.Last30Days, file.Load().AnthropicPeriod);
    });

    [Fact]
    public void TestKeyRefCoding()
    {
        KeyRef[] refs = [new(KeyProvider.OpenRouter, "pasted:6F1C-AB"), new(KeyProvider.Anthropic, "apikey_01"), new(KeyProvider.OpenRouter, "abc123")];
        var array = new JsonArray(refs.Select(reference => (JsonNode?)JsonValue.Create(reference.ToString())).ToArray());
        var data = array.ToJsonString();
        Assert.Equal("""["or:pasted:6F1C-AB","an:apikey_01","or:abc123"]""", data);
        Assert.Equal(refs.Select(reference => (KeyRef?)reference),
            JsonNode.Parse(data)!.AsArray().Select(node => KeyRef.Parse(Json.Str(node))));
        Assert.Null(KeyRef.Parse("xx:id"));
        Assert.Null(KeyRef.Parse("or:"));
        Assert.Null(KeyRef.Parse("noColon"));
        Assert.Null(KeyRef.Parse(Json.Str(JsonNode.Parse(@"""zz:1"""))));
    }

    [Fact]
    public void TestKeyPrefsCoding()
    {
        static KeyPrefs Decode(string json) => KeyPrefs.Read(JsonNode.Parse(json))!;
        var prefs = new KeyPrefs { Placement = Placement.Hidden, Counted = false };
        Assert.Equal(prefs, Decode(prefs.Write().ToJsonString()));
        Assert.Equal(new KeyPrefs(), Decode("{}"));
        Assert.Equal(new KeyPrefs { Placement = Placement.Popover }, Decode("""{"placement":"popover","future":1}"""));
        Assert.Equal(Placement.Popover, Decode("""{"placement":"menuBar"}""").Placement);
        Assert.Equal(new KeyPrefs { Counted = false }, Decode("""{"placement":"sideways","counted":false}"""));
        Assert.Equal(Placement.Popover, new KeyPrefs { Placement = Placement.MenuBar }.Placement);
    }

    [Fact]
    public void TestSpendGroupCoding()
    {
        var group = new SpendGroup
        {
            Name = "Devs", Members = [new(KeyProvider.Anthropic, "apikey_1"), new(KeyProvider.OpenRouter, "pasted:U")],
            ShowsWhenCollapsed = false
        };
        Assert.Equal(group, SpendGroup.Read(Json.Parse(Json.Bytes(group.Write()))));
        var lenient = SpendGroup.Read(JsonNode.Parse("""{"name":"X","members":["an:k","zz:k",7]}"""));
        Assert.NotNull(lenient);
        Assert.Equal("X", lenient.Name);
        Assert.Empty(lenient.Members);
        var partly = SpendGroup.Read(JsonNode.Parse("""{"name":"X","members":["an:k","zz:k"]}"""));
        Assert.NotNull(partly);
        Assert.Equal(new[] { new KeyRef(KeyProvider.Anthropic, "k") }, partly.Members);
        Assert.True(partly.ShowsWhenCollapsed);
    }

    [Fact]
    public Task TestAnthropicPeriod() => SpendStore.Run(async fixture =>
    {
        const string period = "AgentsMonitor.anthropicPeriod";
        var store = fixture.Store;
        Assert.Equal(AnthropicPeriod.Last30Days, store.AnthropicPeriod);
        Assert.Equal(new[] { AnthropicPeriod.Last30Days, AnthropicPeriod.Calendar }, Enum.GetValues<AnthropicPeriod>());
        store.AnthropicPeriod = AnthropicPeriod.Calendar;
        await store.Save();
        Assert.Equal(@"""calendar""", fixture.ReadState()[period]?.ToJsonString());
        fixture.WriteState(new JsonObject { [period] = JsonNode.Parse(@"""last30Days""") });
        Assert.Equal(AnthropicPeriod.Last30Days, new StateFile(fixture.Home).Load().AnthropicPeriod);
    });

    [Fact]
    public Task TestStoreSetters() => SpendStore.Run(async fixture =>
    {
        await fixture.LoadKeys(new OpenRouterKeyConfig { Id = "h1", Source = KeySource.Managed });
        var store = fixture.Store;
        await store.SetCounted(false, "h1");
        Assert.False(store.OpenRouterKeys[0].Counted);
        await store.SetAnthropicPlacement(Placement.MenuBar, "a");
        Assert.Equal(Placement.Popover, store.AnthropicPrefs("a").Placement);
        await store.SetAnthropicCounted(false, "a");
        Assert.Equal(new KeyPrefs { Placement = Placement.Popover, Counted = false }, store.AnthropicKeyPrefs["a"]);
        KeyRef[] keys = [new(KeyProvider.Anthropic, "a"), new(KeyProvider.OpenRouter, "h1")];
        await store.SetPlacement(Placement.More, keys);
        await store.SetCounted(true, keys);
        Assert.False(store.AnthropicKeyPrefs.ContainsKey("a"));
        Assert.True(store.OpenRouterKeys[0].Counted);
        Assert.Equal(Placement.More, store.OpenRouterKeys[0].Placement);
    });

    [Fact]
    public Task TestStoreGroups() => SpendStore.Run(async fixture =>
    {
        var store = fixture.Store;
        var id = await store.AddSpendGroup();
        Assert.Equal(new[] { "New Total" }, store.SpendGroups.Select(group => group.Name));
        await store.RenameSpendGroup(id, "  Devs ");
        await store.RenameSpendGroup(id, "  ");
        Assert.Equal("Devs", store.SpendGroups[0].Name);
        var a = new KeyRef(KeyProvider.Anthropic, "a");
        await store.SetSpendGroupMembers(id, [a, new(KeyProvider.OpenRouter, "h"), a]);
        Assert.Equal(new[] { a, new KeyRef(KeyProvider.OpenRouter, "h") }, store.SpendGroups[0].Members);
        await store.SetShowsWhenCollapsed(false, id);
        Assert.False(store.SpendGroups[0].ShowsWhenCollapsed);
        var second = await store.AddSpendGroup("Second");
        var devs = store.SpendGroups[0];
        await store.RemoveSpendGroup(id);
        await store.RestoreSpendGroup(devs, 0);
        await store.RestoreSpendGroup(devs, 0);
        Assert.Equal(new[] { id, second }, store.SpendGroups.Select(group => group.Id));
        Assert.Equal(devs, store.SpendGroups[0]);
        await store.RemoveSpendGroup(id);
        await store.RemoveSpendGroup(second);
        Assert.Empty(store.SpendGroups);
    });

    [Fact]
    public Task TestStoreTotals() => SpendStore.Run(async fixture =>
    {
        await fixture.LoadKeys(new OpenRouterKeyConfig { Id = "h1", Source = KeySource.Managed },
            new OpenRouterKeyConfig { Id = "h2", Source = KeySource.Managed, Counted = false });
        var store = fixture.Store;
        store.SetOpenRouterStateForTesting(new OpenRouterState.Ok(new OpenRouterSnapshot(
            [new() { Id = "h1", Label = "l", UsageDaily = 1, UsageWeekly = 2, UsageMonthly = 3 },
             new() { Id = "h2", Label = "l", UsageDaily = 10, UsageWeekly = 20, UsageMonthly = 30 }],
            null, null, SpendStore.Now)));
        await store.AddSpendGroup("g", [new(KeyProvider.OpenRouter, "h2"), new(KeyProvider.Anthropic, "x")]);
        Assert.Equal(new SpendSources(ProviderData.Ok, ProviderData.Off), store.SpendSources);
        Assert.Equal(2, store.KeyLines.Count);
        Assert.Equal(3, store.MainSpendTotal.Month);
        var group = store.SpendGroupTotals.Select(entry => entry.Total).FirstOrDefault();
        Assert.Equal(30, group?.Month);
        Assert.Equal(1, group?.Off);
    });
}
