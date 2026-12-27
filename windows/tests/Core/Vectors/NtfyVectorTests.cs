using static AgentsMonitor.Tests.Vectors.Dumps;

namespace AgentsMonitor.Tests.Vectors;

/// <summary>`credentials.json`, the ntfy operations (package 2b).</summary>
public class NtfyVectorTests
{
    [Fact]
    public void EveryCase() => VectorFile.Run("credentials", c =>
    {
        switch (c.Operation)
        {
            case "authorization":
                var target = new Uri(c.S("target"), UriKind.RelativeOrAbsolute);
                var server = new Uri(c.S("server"));
                return O(("origin", Ntfy.Origin(target) is { } o ? $"{o.Scheme}://{o.Host}:{o.Port}" : null),
                    ("sameOrigin", Ntfy.SameOrigin(target, server)), ("authorization", Ntfy.Authorization(Json.Str(c.In, "token"), target, server)));
            case "flowAndBody":
                var flow = Ntfy.Flow(c.S("key"));
                // The footer's last line names this system's log.
                c.Out["body"] = Json.Str(c.Out, "body")!.Replace("Console: subsystem com.roy.agentsmonitor", @"%LOCALAPPDATA%\AgentsMonitor\log", StringComparison.Ordinal);
                return O(("flow", flow), ("body", Ntfy.Body(c.S("body"), flow, c.S("event"), c.S("host"))));
            case "shouldFallback":
                return V(Ntfy.ShouldFallback((int?)c.NOrNull("status"), c.B("hasFallback")));
            case "splitTopicURL":
                var split = Ntfy.SplitTopicUrl(c.S("text"));
                return O(("server", split?.Server.GetLeftPart(UriPartial.Authority)), ("topic", split?.Topic));
            default: throw new ArgumentException(c.Operation);
        }
    }, only: c => c.Operation is "authorization" or "flowAndBody" or "shouldFallback" or "splitTopicURL");
}
