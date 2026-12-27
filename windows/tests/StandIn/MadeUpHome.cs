using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

namespace AgentsMonitor.StandIn;

/// <summary>Writes sign-in files with obviously false tokens. Only below the temp folder.</summary>
public static class MadeUpHome
{
    public static void Claude(string folder, string token, string email, DateTimeOffset expires, string? refresh = null) =>
        Login(folder, token, expires, refresh, email);

    private static void Login(string folder, string token, DateTimeOffset expires, string? refresh, string email)
    {
        var oauth = new JsonObject { ["accessToken"] = token, ["expiresAt"] = expires.ToUnixTimeMilliseconds() };
        if (refresh is not null) oauth["refreshToken"] = refresh;
        Write(Path.Combine(folder, ".credentials.json"), new JsonObject { ["claudeAiOauth"] = oauth }.ToJsonString());
        Write(Path.Combine(folder, ".claude.json"), new JsonObject { ["oauthAccount"] = new JsonObject { ["emailAddress"] = email } }.ToJsonString());
    }

    public static void Codex(string folder, string token, string email)
    {
        var claims = Convert.ToBase64String(Encoding.UTF8.GetBytes(new JsonObject { ["email"] = email }.ToJsonString())).TrimEnd('=');
        Write(Path.Combine(folder, "auth.json"), new JsonObject
        {
            ["tokens"] = new JsonObject { ["access_token"] = token, ["account_id"] = "made-up-account", ["id_token"] = $"e30.{claims}.x" },
        }.ToJsonString());
    }

    /// <summary>Written whole, and dated a minute back: the app waits for a file that was written this very moment.</summary>
    public static void Write(string file, string text)
    {
        if (!Path.GetFullPath(file).StartsWith(Path.GetFullPath(Path.GetTempPath()), StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("A made-up home must be in the temp folder.");
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        File.WriteAllText(file, text);
        File.SetLastWriteTimeUtc(file, DateTime.UtcNow.AddMinutes(-1));
    }

    /// <summary>
    /// The profile folders of a scene in `scenes.json` below `root/home`, and answers that give the scene's numbers. Claude's token of the account in
    /// folder ".claude-2" is named "claude-2", OpenAI's "codex".
    /// </summary>
    public static void Scene(string root, string name, Server server, DateTimeOffset now)
    {
        var scenes = JsonNode.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "scenes.json")))!["scenes"]!;
        JsonNode? Field(string field)
        {
            for (var scene = scenes[name]; scene is not null; scene = (string?)scene["base"] is { } b ? scenes[b] : null)
                if (scene[field] is { } value) return value;
            return null;
        }
        if (scenes[name] is null) throw new ArgumentException($"No scene {name}.");

        string Iso(double seconds) => now.AddSeconds(seconds).UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);
        foreach (var account in Field("accounts")?.AsArray() ?? [])
        {
            var folder = Path.GetFileName((string?)account!["kind"]?["local"]?["configDirPath"]);
            var provider = (string?)account["provider"] ?? "claude";
            if (folder is null || provider is not ("claude" or "codex")) continue;
            var id = (string)account["id"]!;
            var label = folder.TrimStart('.');
            var token = $"FAKE-{label}-token";
            var email = (string?)Field("emails")?[id] ?? "client@example.com";
            server.Token(token, label);
            var limits = Field("states")?[id]?["snapshot"]?["limits"]?.AsArray() ?? [];
            if (provider == "claude")
            {
                Claude(Path.Combine(root, "home", folder), token, email, now.AddDays(30));
                server.Json($"claude/usage#{label}", new JsonObject
                {
                    ["limits"] = new JsonArray([.. limits.Select(l => (JsonNode)new JsonObject
                    {
                        ["kind"] = (string)l!["kind"]!,
                        ["percent"] = (int)l["percent"]!,
                        ["severity"] = (string?)l["severity"] ?? "normal",
                        ["resets_at"] = l["resetsIn"] is { } r ? Iso((double)r) : null,
                        ["scope"] = l["model"] is { } m ? new JsonObject { ["model"] = new JsonObject { ["display_name"] = (string)m! } } : null,
                    })]),
                }.ToJsonString());
            }
            else
            {
                Codex(Path.Combine(root, "home", folder), token, email);
                JsonObject? Window(string kind) => limits.FirstOrDefault(l => (string?)l!["kind"] == kind) is { } l ? new JsonObject
                {
                    ["used_percent"] = (int)l["percent"]!,
                    ["limit_window_seconds"] = (double?)l["windowLength"] ?? (kind == "session" ? 18000 : 604800),
                    ["reset_after_seconds"] = (double?)l["resetsIn"],
                } : null;
                server.Json($"codex/usage#{label}", new JsonObject
                {
                    ["plan_type"] = "plus",
                    ["rate_limit"] = new JsonObject { ["primary_window"] = Window("session"), ["secondary_window"] = Window("weekly_all") },
                }.ToJsonString());
            }
        }
    }
}
