using System.Reflection;
using System.Runtime.CompilerServices;
using System.Text.Json.Nodes;
using static AgentsMonitor.Tests.Vectors.Dumps;

namespace AgentsMonitor.Tests.Vectors;

// The vectors that call into the store (package 2a). Everything else in tests/Core/Vectors compiles without it.

public class StoreRuleVectorTests
{
    [Fact]
    public void History() => VectorFile.Run("history", c =>
    {
        switch (c.Operation)
        {
            case "lastKnownSnapshot":
                var latest = UsageSample.Read(Json.At(c.In, "latest"));
                var found = AppStore.LastKnownSnapshot(latest, c.Now, Cached(Json.Obj(c.In, "cache")));
                return O(("snapshot", found is null ? null : Snapshot(found)), ("fetchedAt", found?.FetchedAt));
            case "nextPollDelay":
                return V(AppStore.NextPollDelay((int)c.N("pollSeconds"), Json.Arr(c.In, "resets")!.Select(r => Json.FromEpoch(Json.Num(r)!.Value)), c.Now));
            case "backoff":
                var ladder = new BackoffLadder();
                return A(Json.Arr(c.In, "actions")!.Select(a => Json.Str(a)), a =>
                {
                    if (a == "reset") { ladder.Reset(); return new JsonObject(); }
                    return O(("delay", ladder.Advance().TotalSeconds));
                });
            default: throw new ArgumentException(c.Operation);
        }
    }, only: c => c.Operation is "lastKnownSnapshot" or "nextPollDelay" or "backoff");

    [Fact]
    public void AccountsAndTheirBackup()
    {
        using var dirs = new TestDirs();
        VectorFile.Run("stored", c =>
        {
            var home = dirs.Home();
            var path = home.File("state.json");
            Directory.CreateDirectory(home.Data);
            var blob = c.S("json");
            // The Mac keeps the accounts alone under one preference; here they are one field of state.json.
            var file = "{\"AgentsMonitor.accounts\":" + blob + "}";
            if (!c.B("missing")) File.WriteAllText(path, file);
            var loaded = new StateFile(home).Load();
            var backup = File.Exists(path + ".unreadable") && File.ReadAllText(path + ".unreadable") == file;
            // Swift backs up the accounts blob itself; here the whole file is copied.
            if (c.Out.AsObject().ContainsKey("unreadableBackup")) c.Out["unreadableBackup"] = true;
            return O(("value", loaded.Accounts is { } list ? A(list, a => a.Write()) : null), ("unreadableBackup", backup ? true : null));
        }, only: c => c.Operation == "decodeAccountsAndBackup");
    }

    [Fact]
    public void StateForError() => VectorFile.Run("credentials", c =>
    {
        WindowsWords.MapSentences(c.Out);
        var account = Account.Read(Json.At(c.In, "account"))!;
        var name = c.S("error");
        var now = DateTimeOffset.UnixEpoch;
        if (c.Operation == "usageError")
        {
            UsageException error = name.Split(':') switch
            {
                ["http", var status] => new(UsageFault.Http, int.Parse(status)),
                ["transport", var detail] => new(UsageFault.Transport, detail: detail),
                ["decode", var detail] => new(UsageFault.Decode, detail: detail),
                _ => new(name switch { "forbidden" => UsageFault.Forbidden, "rate limited" => UsageFault.RateLimited, _ => UsageFault.Unauthorized }),
            };
            return O(("message", error.Words(account.Provider.Company())), ("state", State(AppStore.StateForError(error, account, now), "<clock>")));
        }
        Exception thrown = name.Split(':') switch
        {
            ["refreshFailed", var status] => new CredentialException(CredentialFault.RefreshFailed, int.Parse(status)),
            ["notFound"] => new CredentialException(CredentialFault.NotFound),
            ["denied"] => new CredentialException(CredentialFault.Denied),
            ["badPayload"] => new CredentialException(CredentialFault.BadPayload),
            _ => new IOException("unknown"),
        };
        var state = State(AppStore.StateForError(thrown, account, now));
        // Swift shows its own library's sentence for an error it does not know; the C# app has its own.
        if (name == "unknown error" && Json.Str(state, "kind") == "failed") c.Out["error"] = state["error"]!.DeepClone();
        return state;
    }, only: c => c.Operation is "usageError" or "stateForError");

    [Fact]
    public void PreservingSnapshot() => VectorFile.Run("credentials", c =>
    {
        WindowsWords.MapSentences(c.Out);
        var now = c.Now;
        var last = Json.At(c.In, "last") is { } l ? ReadSnapshot(l, now) : null;
        var input = ReadState(Json.At(c.In, "state")!, now);
        if (input is AccountState.RateLimited) input = new AccountState.RateLimited(now.AddSeconds(120));
        // The function uses the store's clock and nothing else, so the store is not built for it.
        var store = (AppStore)RuntimeHelpers.GetUninitializedObject(typeof(AppStore));
        typeof(AppStore).GetField("clock", BindingFlags.NonPublic | BindingFlags.Instance)!.SetValue(store, new TestClock(now));
        var until = now.AddSeconds(120);
        var shown = until.ToString("t");
        var result = store.PreservingSnapshot(input, last);
        if (result is AccountState.Stale s) result = s with { Error = s.Error.Replace(shown, $"<clock:{(long)Json.Epoch(until)}>", StringComparison.Ordinal) };
        return State(result);
    }, only: c => c.Operation == "preservingSnapshot");

    // The app reads the file in `FolderUsageCache.Last`.
    private static UsageSnapshot? Cached(JsonObject? cache)
    {
        if (Json.Str(cache, "body") is not { } body || Json.Num(cache, "fetched_at") is not { } at) return null;
        try { return UsageSnapshot.DecodeClaude(System.Text.Encoding.UTF8.GetBytes(body), Json.FromEpoch(at)); }
        catch (UsageException) { return null; }
    }
}
