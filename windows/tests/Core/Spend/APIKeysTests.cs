namespace AgentsMonitor.Tests;

public sealed class APIKeysTests
{
    [Fact]
    public Task TestListedFollowsProviderAndFilter() => SpendStore.Run(async fixture =>
    {
        var now = fixture.Clock.GetUtcNow();
        fixture.AnthropicSnapshot = new AnthropicSpendSnapshot(
            [new AnthropicKeySpend("apikey_d", "dev-d", null, 1, 0, true, [], [])], now, null, now, []);
        fixture.Secrets.Write(AnthropicSpend.AdminSecret, "fixture"u8);
        await fixture.LoadKeys(
            new() { Id = "a", Source = KeySource.Pasted, Placement = Placement.More, LastName = "dev-a" },
            new() { Id = "b", Source = KeySource.Pasted, Placement = Placement.Hidden, LastName = "dev-b" },
            new() { Id = "c", Source = KeySource.Pasted, Placement = Placement.MenuBar, LastName = "prod-c" });

        var store = fixture.Store;
        var anthropic = Assert.IsType<AnthropicSpendState.Ok>(store.AnthropicSpend).Snapshot;
        var all = store.OpenRouterKeys.Select(key => new ApiKeyRow(new KeyRef(KeyProvider.OpenRouter, key.Id),
            key.DisplayName, KeyWords.KeyTail(key.LastLabel), key.Placement, key.Counted)).Concat(anthropic.Keys.Select(key =>
        {
            var prefs = store.AnthropicPrefs(key.Id);
            return new ApiKeyRow(new KeyRef(KeyProvider.Anthropic, key.Id), key.Name, KeyWords.KeyTail(key.Hint), prefs.Placement, prefs.Counted);
        })).ToArray();

        Assert.Equal(new[] { "dev-a", "dev-b", "dev-d" }, KeyWords.Listed(all, null, " DEV ").Select(row => row.Name));
        Assert.Equal(new[] { "dev-a", "dev-b" }, KeyWords.Listed(all, KeyProvider.OpenRouter, "dev").Select(row => row.Name));
        Assert.Equal(new[] { "dev-d" }, KeyWords.Listed(all, KeyProvider.Anthropic, "").Select(row => row.Name));
    });
}
