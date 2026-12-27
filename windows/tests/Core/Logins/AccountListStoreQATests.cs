using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests.Logins;

// Package 2a: the saved list is one field of state.json.

/// <summary>Port of `AccountListQATests.swift`, AC-03, 05 and 06.</summary>
public sealed class AccountListStoreQATests : IDisposable
{
    private readonly TestDirs dirs = new();
    public void Dispose() => dirs.Dispose();

    private static List<JsonNode> Three() => [.. "abc".Select(n => (JsonNode)new Account { Name = n.ToString(), Kind = new AccountKind.Remote() }.Write())];

    private static string State(string accounts) => "{\"AgentsMonitor.accounts\":" + accounts + "}";
    private static string List(List<JsonNode> list) => "[" + string.Join(",", list.Select(n => n.ToJsonString())) + "]";

    private (IReadOnlyList<Account>? Accounts, string? Backup) Load(string? file)
    {
        var home = dirs.Home();
        Directory.CreateDirectory(home.Data);
        if (file is not null) File.WriteAllText(home.File("state.json"), file);
        var loaded = new StateFile(home).Load();
        var backup = home.File("state.json.unreadable");
        return (loaded.Accounts, File.Exists(backup) ? File.ReadAllText(backup) : null);
    }

    /// <summary>AC-03: one bad element must not cost the others.</summary>
    [Fact]
    public void test_AC03_oneBadEntryKeepsTheOthers()
    {
        var good = Three();
        var ids = good.Select(a => Json.Id(a["id"])).ToList();
        var badEmail = Three().Select((_, i) => good[i].DeepClone()).ToList();
        badEmail[1]["loginEmail"] = 7;
        var badKind = good.Select(n => n.DeepClone()).ToList();
        badKind[1]["kind"] = new JsonObject { ["hologram"] = new JsonObject() };
        foreach (var list in new[] { badEmail, badKind })
            Assert.Equal([ids[0], ids[2]], Load(State(List(list))).Accounts!.Select(a => (Guid?)a.Id));
        Assert.Equal(ids, Load(State(List(good))).Accounts!.Select(a => (Guid?)a.Id));
        Assert.True(Load(State("{\"a\":1}")).Accounts is null or { Count: 0 });
    }

    /// <summary>AC-05 and AC-06: unreadable saved data is backed up, and only a list that loads short is.</summary>
    [Fact]
    public void test_AC05_AC06_onlyAListThatLoadsShortIsBackedUp()
    {
        var good = State(List(Three()));
        var bad = Three();
        bad[1]["loginEmail"] = 7;
        Assert.Equal((null, null), Load(null));
        Assert.Null(Load(good).Backup);
        Assert.Equal(3, Load(good).Accounts!.Count);
        Assert.Null(Load(State("[]")).Backup);
        foreach (var broken in new[] { State(List(bad)), "not json {", State("{\"a\":1}") })
            Assert.Equal(broken, Load(broken).Backup);
        Assert.Null(Load("not json {").Accounts);  // the store then looks for sign-ins again
    }
}
