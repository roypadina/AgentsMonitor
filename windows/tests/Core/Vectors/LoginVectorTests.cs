using System.Text;
using System.Text.Json.Nodes;
using static AgentsMonitor.Tests.Vectors.Dumps;

namespace AgentsMonitor.Tests.Vectors;

/// <summary>`credentials.json`, the sign-in operations (package 1d). The store's are in StoreRuleVectorTests, ntfy's in NtfyVectorTests.</summary>
public class LoginVectorTests
{
    [Fact]
    public void EveryCase() => VectorFile.Run("credentials", c =>
    {
        switch (c.Operation)
        {
            case "expiresAtSeconds": return V(CredentialStore.ExpiresAtSeconds(c.N("rawExpiresAt")));
            case "loginStatus":
            {
                var payloads = Json.Arr(c.In, "payloads")!.Select(p => Json.Parse(Json.Str(p)!) as JsonObject).ToList();
                var login = payloads.Count == 0 || payloads[0] is null ? null : LocalLogin.Claude(payloads[0]!);
                var got = ClaudeProfiles.StatusOf(login, c.Now).ToString().ToLowerInvariant();
                // There is one file on Windows: the Mac's choice between two Keychain items has nothing to map to.
                c.Out.AsObject().Remove("freshestLogin");
                return O(("loginStatus", got));
            }
            case "mergeCredentials":
            {
                var r = Json.At(c.In, "response");
                var merged = CredentialStore.MergeCredentials(c.Utf8("json"),
                    new(Json.Str(r, "access_token")!, Json.Str(r, "refresh_token"), Json.Num(r, "expires_in")!.Value), c.Now);
                return O(("payload", merged is null ? null : Json.Parse(merged)));
            }
            case "loginOnly": return O(("payload", CredentialStore.LoginOnly(Json.Parse(c.S("json")) as JsonObject)));
            case "signInURL": return O(("url", ClaudeSignIn.SignInUrl(c.S("text"))));
            case "jwtClaims": return O(("claims", CodexAuthFile.JwtClaims(c.S("jwt"))));
            default: throw new ArgumentException(c.Operation);
        }
    }, c => c.Operation == "loginStatus" && Json.Arr(c.In, "payloads")!.Count > 1 ? "two Keychain items for one folder: Windows has one file" : null,
       c => c.Operation is "expiresAtSeconds" or "loginStatus" or "mergeCredentials" or "loginOnly" or "signInURL" or "jwtClaims");
}

public class UsageCacheVectorTests
{
    [Fact]
    public void EveryCase() => VectorFile.Run("stored", c =>
    {
        using var dirs = new TestDirs();
        var path = Path.Combine(dirs.New(), "work.usage.json");
        File.WriteAllBytes(path, c.Utf8("json"));
        var entry = SharedUsageCache.Read(path);
        JsonNode value = O(("error", c.Name));
        if (entry is not null)
        {
            // Through the cache's own writer: the same fields under the same names.
            SharedUsageCache.Write(entry, path);
            value = Json.Parse(File.ReadAllBytes(path))!;
        }
        if (c.Operation != "decide") return value;
        var decide = SharedUsageCache.Decide(entry, c.Now) switch
        {
            SharedUsageCache.Decision.Use u => O(("kind", "use"), ("body", u.Body)),
            SharedUsageCache.Decision.LastKnown => O(("kind", "lastKnown")),
            SharedUsageCache.Decision.Throttled => O(("kind", "throttled")),
            _ => O(("kind", "fetch")),
        };
        return O(("value", value), ("decide", decide));
    }, only: c => c.Operation == "decide" || Json.Str(c.In, "type") == "Entry");
}
