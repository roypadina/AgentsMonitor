using System.Collections.Immutable;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace AgentsMonitor;

internal sealed class StateFile(AppHome home)
{
    private const string AccountsKey = "AgentsMonitor.accounts";
    private const string SettingsKey = "AgentsMonitor.settings";
    private const string OpenRouterKeysKey = "AgentsMonitor.openRouterKeys";
    private const string SpendRulesKey = "AgentsMonitor.spendRules";
    private const string AnthropicKeyPrefsKey = "AgentsMonitor.anthropicKeyPrefs";
    private const string SpendGroupsKey = "AgentsMonitor.spendGroups";
    private const string AnthropicPeriodKey = "AgentsMonitor.anthropicPeriod";
    private const string ScannedProvidersKey = "AgentsMonitor.scannedProviders";

    internal static readonly JsonElement EmptyApp = JsonSerializer.SerializeToElement(new JsonObject());

    internal sealed record Preferences(
        Seq<Account>? Accounts,
        Settings Settings,
        Seq<OpenRouterKeyConfig> OpenRouterKeys,
        Seq<SpendRule> SpendRules,
        ImmutableDictionary<string, KeyPrefs> AnthropicKeyPrefs,
        Seq<SpendGroup> SpendGroups,
        AnthropicPeriod AnthropicPeriod,
        Seq<string> ScannedProviders,
        JsonElement App);

    private readonly string statePath = home.File("state.json");
    private readonly string alertsPath = home.File("alerts.json");

    internal Preferences Load()
    {
        var bytes = ReadBytes(statePath);
        var root = bytes is null ? null : Json.Obj(Json.Parse(bytes));
        bool unreadable = bytes is not null && root is null;

        T? Read<T>(string key, Func<JsonNode?, T?> decode) where T : class
        {
            if (root is null || !root.TryGetPropertyValue(key, out var node)) return null;
            var decoded = decode(node);
            unreadable |= decoded is null;
            return decoded;
        }

        Seq<T>? List<T>(JsonNode? node, Func<JsonNode?, T?> decode, bool keepGoodEntries = false) where T : class
        {
            if (node is not JsonArray array) return null;
            var entries = array.Select(decode).OfType<T>().ToSeq();
            if (entries.Count == array.Count) return entries;
            unreadable = true;
            return keepGoodEntries ? entries : null;
        }

        var accounts = Read(AccountsKey, n => List(n, Account.Read, keepGoodEntries: true));
        var settings = Read(SettingsKey, Settings.Read) ?? new();
        var keys = (Read(OpenRouterKeysKey, n => List(n, OpenRouterKeyConfig.Read)) ?? []).DistinctBy(k => k.Id, StringComparer.Ordinal).ToSeq();
        var rules = Read(SpendRulesKey, n => List(n, SpendRule.Read)) ?? [];
        var prefs = Read(AnthropicKeyPrefsKey, ReadPrefs);
        if (prefs is null && root?.ContainsKey(AnthropicKeyPrefsKey) != true &&
            Json.Str(root, "anthropicSpendPinnedKeys") is { } pins)
        {
            prefs = SpendTotals.FromPins(pins).ToImmutableDictionary(StringComparer.Ordinal);
        }
        var groups = Read(SpendGroupsKey, n => List(n, SpendGroup.Read)) ?? [];
        var period = Read(AnthropicPeriodKey, n => Json.Str(n) is "calendar" or "last30Days" ? Json.Str(n) : null);
        var scanned = Read(ScannedProvidersKey, n => List(n, Json.Str)) ?? [];
        var app = Read("app", Json.Obj);

        if (unreadable) KeepCopy(bytes!);
        return new(accounts, settings, keys, rules, prefs ?? ImmutableDictionary<string, KeyPrefs>.Empty, groups,
            period == "calendar" ? AnthropicPeriod.Calendar : AnthropicPeriod.Last30Days,
            scanned, app is null ? EmptyApp : JsonSerializer.SerializeToElement(app));
    }

    /// <summary>What this version can't read, before it is written over. An earlier copy stays: it may hold accounts this one has not.</summary>
    private void KeepCopy(byte[] bytes)
    {
        var path = statePath + ".unreadable";
        for (var i = 2; File.Exists(path); i++)
        {
            if (File.ReadAllBytes(path).AsSpan().SequenceEqual(bytes)) return;
            path = $"{statePath}.unreadable-{i}";
        }
        WriteBytes(path, bytes);
    }

    private static ImmutableDictionary<string, KeyPrefs>? ReadPrefs(JsonNode? node)
    {
        if (node is not JsonObject fields) return null;
        var prefs = ImmutableDictionary.CreateBuilder<string, KeyPrefs>(StringComparer.Ordinal);
        foreach (var (id, field) in fields)
        {
            if (KeyPrefs.Read(field) is not { } value) return null;
            prefs.Add(id, value);
        }
        return prefs.ToImmutable();
    }

    internal void Write(Preferences values)
    {
        var prefs = new JsonObject();
        foreach (var (id, value) in values.AnthropicKeyPrefs) prefs.Add(id, value.Write());
        var root = new JsonObject
        {
            [AccountsKey] = new JsonArray(values.Accounts!.Select(a => (JsonNode)a.Write()).ToArray()),
            [SettingsKey] = values.Settings.Write(),
            [OpenRouterKeysKey] = new JsonArray(values.OpenRouterKeys.Select(k => (JsonNode)k.Write()).ToArray()),
            [SpendRulesKey] = new JsonArray(values.SpendRules.Select(r => (JsonNode)r.Write()).ToArray()),
            [AnthropicKeyPrefsKey] = prefs,
            [SpendGroupsKey] = new JsonArray(values.SpendGroups.Select(g => (JsonNode)g.Write()).ToArray()),
            [AnthropicPeriodKey] = values.AnthropicPeriod == AnthropicPeriod.Calendar ? "calendar" : "last30Days",
            [ScannedProvidersKey] = new JsonArray(values.ScannedProviders.Select(p => (JsonNode?)JsonValue.Create(p)).ToArray()),
            ["app"] = JsonNode.Parse(values.App.GetRawText()),
        };
        WriteBytes(statePath, Json.Bytes(root));
    }

    /// <summary>Throws while the file is locked: without its memory every alert would come again.</summary>
    internal JsonNode? LoadAlerts() => ReadBytes(alertsPath) is { } bytes ? Json.Parse(bytes) : null;

    internal void WriteAlerts(JsonObject memory) => WriteBytes(alertsPath, Json.Bytes(memory));

    private const int Tries = 10;

    internal static byte[]? ReadBytes(string path)
    {
        for (var tries = 1; ; tries++)
        {
            try
            {
                using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                using var all = new MemoryStream();
                file.CopyTo(all);
                return all.ToArray();
            }
            catch (FileNotFoundException) { return null; }
            catch (DirectoryNotFoundException) { return null; }
            catch (Exception ex) when (tries < Tries && ex is IOException or UnauthorizedAccessException) { Thread.Sleep(50); }  // a virus scanner, a backup
        }
    }

    private static void WriteBytes(string path, byte[] bytes)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                stream.Write(bytes);
                stream.Flush(flushToDisk: true);
            }

            for (var tries = 1; ; tries++)
            {
                try
                {
                    File.Move(temporary, path, overwrite: true);
                    return;
                }
                catch (Exception ex) when (tries < Tries && ex is IOException or UnauthorizedAccessException)
                {
                    Thread.Sleep(50);
                }
            }
        }
        finally
        {
            try { File.Delete(temporary); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    private sealed record WriteJob(Action Write, TaskCompletionSource Done);
    private readonly LinkedList<WriteJob> writes = [];
    private LinkedListNode<WriteJob>? pendingState;
    private bool writing;
    internal Task Drain { get; private set; } = Task.CompletedTask;

    internal async Task<T> LoadOnWorker<T>(Func<T> load)
    {
        T loaded = default!;
        await Enqueue(() => loaded = load());
        return loaded;
    }

    // The window thread owns the queue. Only the active job goes to the worker.
    internal Task Enqueue(Action write, bool state = false)
    {
        var done = pendingState is not null && state
            ? pendingState.Value.Done
            : new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        if (state)
        {
            if (pendingState is not null) writes.Remove(pendingState);
            pendingState = writes.AddLast(new WriteJob(write, done));
        }
        else
        {
            writes.AddLast(new WriteJob(write, done));
        }
        if (!writing) Drain = RunWrites();
        return done.Task;
    }

    private async Task RunWrites()
    {
        writing = true;
        while (writes.First is { } next)
        {
            if (next == pendingState) pendingState = null;
            writes.RemoveFirst();
            try
            {
                await Task.Run(next.Value.Write);
                next.Value.Done.SetResult();
            }
            catch (Exception ex)
            {
                next.Value.Done.SetException(ex);
            }
        }
        writing = false;
    }
}
