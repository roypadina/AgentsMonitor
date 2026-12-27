using System.Text.Json.Nodes;
using static AgentsMonitor.Tests.Vectors.Dumps;

namespace AgentsMonitor.Tests.Vectors;

/// <summary>Swift's `Decodable` types: `Read` must be null exactly where Swift throws.</summary>
public class StoredVectorTests
{
    /// <summary>Operations of `stored.json` that other test classes run: see StoreRuleVectorTests and UsageCacheVectorTests.</summary>
    private static bool Elsewhere(VectorCase c) => c.Operation is "decide" or "decodeAccountsAndBackup" || Json.Str(c.In, "type") == "Entry";

    [Fact]
    public void EveryCase() => VectorFile.Run("stored", c =>
    {
        var type = c.S("type");
        if (type == "AlertMemory")
        {
            var engine = new AlertEngine();
            engine.RestoreMemory(Json.Parse(c.S("initialJson")));
            engine.RestoreMemory(Json.Parse(c.S("json")));
            return engine.WriteMemory();
        }
        var n = Json.Parse(c.S("json"));
        JsonNode? one = n is null ? null : type switch
        {
            "Settings" => Settings.Read(n)?.Write(),
            "Look" => Look.Read(n)?.Write(),
            "Array<Account>" => All(n, x => Account.Read(x)?.Write()),
            "Array<OpenRouterKeyConfig>" => All(n, x => OpenRouterKeyConfig.Read(x)?.Write()),
            "Array<SpendRule>" => All(n, x => SpendRule.Read(x)?.Write()),
            "Array<SpendGroup>" => All(n, x => SpendGroup.Read(x)?.Write()),
            "KeyPrefs" => KeyPrefs.Read(n)?.Write(),
            "UsageSample" => UsageSample.Read(n)?.Write(),
            "OpenRouterSample" => OpenRouterSample.Read(n)?.Write(),
            _ => throw new ArgumentException(type),
        };
        return one ?? O(("error", c.Name));
    }, only: c => !Elsewhere(c));

    /// <summary>A Swift array decodes only when every entry does.</summary>
    private static JsonArray? All(JsonNode n, Func<JsonNode?, JsonNode?> entry)
    {
        if (n is not JsonArray a) return null;
        var list = a.Select(entry).ToList();
        return list.Contains(null) ? null : new JsonArray([.. list]);
    }
}
