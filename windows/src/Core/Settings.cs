using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace AgentsMonitor;

public sealed record AlertThresholds(int Warning = 80, int Critical = 95);

public sealed record Settings
{
    public int PollSeconds { get; init; } = 300;
    public AlertThresholds Thresholds { get; init; } = new();
    public string NtfyServer { get; init; } = "https://ntfy.sh";
    public string NtfyDefaultTopic { get; init; } = "";
    public bool MenuBarShowSpend { get; init; }
    public Look Look { get; init; } = new();
    public bool ToastEnabled { get; init; } = true;
    public bool SoundEnabled { get; init; } = true;
    public bool ExtraUsageAlerts { get; init; } = true;
    public bool AlertsEnabled { get; init; } = true;
    public bool WarningAlerts { get; init; } = true;
    public bool CriticalAlerts { get; init; } = true;
    public ProviderBadgeStyle ProviderBadge { get; init; } = ProviderBadgeStyle.IconAndName;
    public bool ProviderColors { get; init; } = true;
    public OpenRouterSettings OpenRouter { get; init; } = new();
    /// <summary>"warning" / "critical" to a pop-up style's stored name; only the user's choices.</summary>
    public IReadOnlyDictionary<string, string> AlertStyles { get; init; } = new Dictionary<string, string>();
    public bool GroupAlwaysExpanded { get; init; }

    /// <summary>Whether a fired alert may go out (`Settings.allows`).</summary>
    public bool Allows(Alert alert) => AlertsEnabled && (alert.Key == "spendBurst" || alert.Level switch
    {
        AlertLevel.Critical => CriticalAlerts,
        AlertLevel.Warning => WarningAlerts,
        _ => true,
    });
    public JsonObject Write() => new()
    {
        ["pollSeconds"] = PollSeconds,
        ["thresholds"] = new JsonObject { ["warning"] = Thresholds.Warning, ["critical"] = Thresholds.Critical },
        ["ntfyServer"] = NtfyServer,
        ["ntfyDefaultTopic"] = NtfyDefaultTopic,
        ["menuBarShowSpend"] = MenuBarShowSpend,
        ["look"] = Look.Write(),
        ["toastEnabled"] = ToastEnabled,
        ["soundEnabled"] = SoundEnabled,
        ["extraUsageAlerts"] = ExtraUsageAlerts,
        ["alertsEnabled"] = AlertsEnabled,
        ["warningAlerts"] = WarningAlerts,
        ["criticalAlerts"] = CriticalAlerts,
        ["providerBadge"] = Names.Of(ProviderBadge),
        ["providerColors"] = ProviderColors,
        ["openRouter"] = OpenRouter.Write(),
        ["alertStyles"] = new JsonObject(AlertStyles.Select(pair =>
            new KeyValuePair<string, JsonNode?>(pair.Key, JsonValue.Create(pair.Value)))),
        ["groupAlwaysExpanded"] = GroupAlwaysExpanded,
    };
    /// <summary>null when Swift's decoder would throw (a known field of a wrong type): the caller keeps a copy and starts from the defaults.</summary>
    public static Settings? Read(JsonNode? n)
    {
        if (n is not JsonObject obj) return null;
        var d = new Settings();
        try
        {
            var thresholds = StoredJson.Optional(obj, "thresholds", node =>
                node is JsonObject ? new AlertThresholds(
                    StoredJson.WholeInt(Json.At(node, "warning")) ?? throw new JsonException(),
                    StoredJson.WholeInt(Json.At(node, "critical")) ?? throw new JsonException()) : null);
            return new Settings
            {
                PollSeconds = StoredJson.Optional(obj, "pollSeconds", StoredJson.WholeInt) ?? d.PollSeconds,
                Thresholds = thresholds ?? d.Thresholds,
                NtfyServer = StoredJson.Text(obj, "ntfyServer") ?? d.NtfyServer,
                NtfyDefaultTopic = StoredJson.Text(obj, "ntfyDefaultTopic") ?? d.NtfyDefaultTopic,
                MenuBarShowSpend = StoredJson.Bool(obj, "menuBarShowSpend") ?? d.MenuBarShowSpend,
                ToastEnabled = StoredJson.Bool(obj, "toastEnabled") ?? d.ToastEnabled,
                SoundEnabled = StoredJson.Bool(obj, "soundEnabled") ?? d.SoundEnabled,
                ExtraUsageAlerts = StoredJson.Bool(obj, "extraUsageAlerts") ?? d.ExtraUsageAlerts,
                AlertsEnabled = StoredJson.Bool(obj, "alertsEnabled") ?? d.AlertsEnabled,
                WarningAlerts = StoredJson.Bool(obj, "warningAlerts") ?? d.WarningAlerts,
                CriticalAlerts = StoredJson.Bool(obj, "criticalAlerts") ?? d.CriticalAlerts,
                ProviderBadge = StoredJson.Optional(obj, "providerBadge", node => Names.Parse<ProviderBadgeStyle>(Json.Str(node))) ?? d.ProviderBadge,
                ProviderColors = StoredJson.Bool(obj, "providerColors") ?? d.ProviderColors,
                OpenRouter = StoredJson.Optional(obj, "openRouter", OpenRouterSettings.Read) ?? d.OpenRouter,
                GroupAlwaysExpanded = StoredJson.Bool(obj, "groupAlwaysExpanded") ?? d.GroupAlwaysExpanded,
                Look = Look.Read(Json.At(obj, "look")) ?? LegacyLook(obj),
                AlertStyles = ReadAlertStyles(Json.Obj(obj, "alertStyles")),
            };
        }
        catch (JsonException) { return null; }
    }

    private static Look LegacyLook(JsonObject obj)
    {
        var look = new Look();
        return look with
        {
            NumberVisible = StoredJson.Boolean(Json.At(obj, "showPercentInMenuBar")) == false ? NumberVisible.Never : look.NumberVisible,
            MarkScope = StoredJson.Boolean(Json.At(obj, "menuBarBlockedDot")) == false ? MarkScope.None : look.MarkScope,
            NumberSource = Json.Str(obj, "menuBarMetric") switch
            {
                "session" => LimitSource.Session,
                "weekly" => LimitSource.Week,
                "modelScoped" => LimitSource.All,
                _ => look.NumberSource,
            },
        };
    }

    private static Dictionary<string, string> ReadAlertStyles(JsonObject? obj)
    {
        var styles = new Dictionary<string, string>();
        if (obj is null) return styles;
        try
        {
            foreach (var (key, node) in obj)
            {
                if (Json.Str(node) is not { } style) return [];
                if (Names.Parse<AlertCase>(key) is not null) styles[key] = style;
            }
        }
        catch (ArgumentException) { return []; }
        return styles;
    }
}

/// <summary>`Settings.openRouter`.</summary>
public sealed record OpenRouterSettings
{
    public bool ManagementKeyConfigured { get; init; }
    public Placement BalancePlacement { get; init; } = Placement.More;
    public bool DesktopAlerts { get; init; } = true;
    public bool NtfyEnabled { get; init; }
    public string? NtfyTopicOverride { get; init; }
    public JsonObject Write()
    {
        var obj = new JsonObject
        {
            ["managementKeyConfigured"] = ManagementKeyConfigured,
            ["balancePlacement"] = BalancePlacement.Stored(),
            ["desktopAlerts"] = DesktopAlerts,
            ["ntfyEnabled"] = NtfyEnabled,
        };
        if (NtfyTopicOverride is not null) obj["ntfyTopicOverride"] = NtfyTopicOverride;
        return obj;
    }
    public static OpenRouterSettings? Read(JsonNode? n)
    {
        if (n is not JsonObject obj) return null;
        var d = new OpenRouterSettings();
        try
        {
            return new OpenRouterSettings
            {
                ManagementKeyConfigured = StoredJson.Bool(obj, "managementKeyConfigured") ?? d.ManagementKeyConfigured,
                BalancePlacement = StoredJson.Optional(obj, "balancePlacement", node => Placements.Parse(Json.Str(node))) ?? d.BalancePlacement,
                DesktopAlerts = StoredJson.Bool(obj, "desktopAlerts") ?? d.DesktopAlerts,
                NtfyEnabled = StoredJson.Bool(obj, "ntfyEnabled") ?? d.NtfyEnabled,
                NtfyTopicOverride = StoredJson.Text(obj, "ntfyTopicOverride"),
            };
        }
        catch (JsonException) { return null; }
    }
}

// Stored Codable values are typed more strictly than the services' JSON.
internal static class StoredJson
{
    public static bool? Boolean(JsonNode? node) =>
        node is JsonValue value && value.TryGetValue<bool>(out var result) ? result : null;

    public static long? WholeLong(JsonNode? node) =>
        Json.NumberText(node) is { } text && decimal.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out var value)
            && value == decimal.Truncate(value) && value >= long.MinValue && value <= long.MaxValue ? (long)value : null;

    public static int? WholeInt(JsonNode? node) =>
        WholeLong(node) is >= int.MinValue and <= int.MaxValue and { } value ? (int)value : null;

    public static bool Contains(JsonObject obj, string key)
    {
        try { return obj.ContainsKey(key); }
        catch (ArgumentException) { return false; }
    }

    public static bool? Bool(JsonObject obj, string key) => Optional(obj, key, Boolean);

    public static string? Text(JsonObject obj, string key) => Optional(obj, key, Json.Str);

    public static T? Optional<T>(JsonObject obj, string key, Func<JsonNode?, T?> read) where T : struct =>
        Json.At(obj, key) is { } node ? read(node) ?? throw new JsonException() : null;

    public static T? Optional<T>(JsonObject obj, string key, Func<JsonNode?, T?> read) where T : class =>
        Json.At(obj, key) is { } node ? read(node) ?? throw new JsonException() : null;
}
