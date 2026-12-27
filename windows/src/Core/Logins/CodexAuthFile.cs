using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>
/// Codex keeps its login in `CODEX_HOME\auth.json`. The token is never refreshed here: OpenAI rotates the refresh token on use, so spending it
/// would invalidate the copy on disk and force `codex login`.
/// </summary>
public static class CodexAuthFile
{
    public const string FileName = "auth.json";

    /// <summary>Token, account id and email from one read. An API-key login has no ChatGPT tokens and no usage to report (NotFound).</summary>
    public static LocalLogin Pick(JsonObject root)
    {
        if (Json.Obj(root, "tokens") is not { } tokens) return new("", Fault: CredentialFault.NotFound);
        if (Json.Str(tokens, "access_token") is not { Length: > 0 } token) return new("", Fault: CredentialFault.BadPayload);
        // Claims only, no signature check: a display string, never an authorization decision.
        var email = Json.Str(tokens, "id_token") is { } id ? Json.Str(JwtClaims(id), "email") : null;
        return new(token, null, Json.Str(tokens, "account_id"), email);
    }

    public static JsonObject? JwtClaims(string jwt)
    {
        if (jwt.Split('.') is not [_, var body, ..]) return null;
        body = body.Replace('-', '+').Replace('_', '/');
        try { return Json.Parse(Convert.FromBase64String(body + new string('=', (4 - body.Length % 4) % 4))) as JsonObject; }
        catch (FormatException) { return null; }
    }
}
