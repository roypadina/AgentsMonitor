using System.Globalization;
using System.Net;
using System.Net.Http.Json;
using System.Text;

namespace AgentsMonitor;

public static class Ntfy
{
    public const string BundleId = "com.roy.agentsmonitor";
    public const string LogHint = @"%LOCALAPPDATA%\AgentsMonitor\log";

    public enum Secret { Token, FallbackUrl }

    private static readonly UTF8Encoding Utf8 = new(false, true);

    private static string SecretName(Secret secret) => secret == Secret.Token
        ? BundleId + ".ntfy-token"
        : BundleId + ".ntfy-fallback-url";

    public static string? ReadSecret(ISecretStore store, Secret secret)
    {
        try
        {
            var text = Utf8.GetString(store.Read(SecretName(secret))).Trim();
            return text.Length == 0 ? null : text;
        }
        catch (CredentialException) { return null; }
        catch (DecoderFallbackException) { return null; }
    }

    public static void SetSecret(ISecretStore store, Secret secret, string value)
    {
        var name = SecretName(secret);
        var text = value.Trim();
        try
        {
            if (text.Length == 0) store.Delete(name);
            else store.Write(name, Encoding.UTF8.GetBytes(text));
        }
        catch (CredentialException) { }
    }

    internal static (string Scheme, string Host, int Port)? Origin(Uri url) =>
        url.IsAbsoluteUri && url.Host.Length != 0
            ? (url.Scheme.ToLowerInvariant(), url.Host.ToLowerInvariant(), url.Scheme is "http" or "https" || !url.IsDefaultPort ? url.Port : 0)
            : null;

    public static bool SameOrigin(Uri a, Uri b) => Origin(a) is { } origin && origin == Origin(b);

    public static string? Authorization(string? token, Uri target, Uri server) =>
        !string.IsNullOrEmpty(token) && SameOrigin(target, server) ? $"Bearer {token}" : null;

    public static Seq<string> Tags(IEnumerable<string> extra) => ["agents-monitor", .. extra];

    public static string EventId(DateTimeOffset localTime, ushort random) =>
        localTime.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture) + "-" + random.ToString("x4", CultureInfo.InvariantCulture);

    public static string ShortHost(string hostName) =>
        hostName.Split('.', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? hostName;

    public static string Flow(string key) => key.Split('|', 2)[0] switch
    {
        "session" => "session-limit",
        "weekly_all" => "weekly-limit",
        "monthly" => "monthly-limit",
        "weekly_scoped" => "weekly-model-limit",
        "session_scoped" => "session-model-limit",
        "monthly_scoped" => "monthly-model-limit",
        "workspace_limit" => "workspace-limit",
        "spendBurst" or "spend" => "extra-usage",
        "test" => "test",
        "or" => "openrouter-spend",
        _ => key.ToLowerInvariant().Replace(' ', '-'),
    };

    public static string Body(string text, string flow, string eventId, string host) =>
        $"{text}\n\nsender: agents-monitor@{host}\nflow: {flow}\nevent: {eventId}\nlog: {LogHint}";

    public static bool ShouldFallback(int? status, bool hasFallback) =>
        hasFallback && status is not (>= 200 and < 300);

    public static (Uri Server, string Topic)? SplitTopicUrl(string text)
    {
        var trimmed = text.Trim();
        if (!trimmed.StartsWith("https:", StringComparison.Ordinal) && !trimmed.StartsWith("http:", StringComparison.Ordinal))
            return null;

        var options = new UriCreationOptions { DangerousDisablePathAndQueryCanonicalization = true };
        if (!Uri.TryCreate(trimmed, options, out var url) || url.Host.Length == 0) return null;
        var path = Uri.UnescapeDataString(url.AbsolutePath);
        var topic = path.Split('/', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
        return topic is null ? null : (new UriBuilder(url.Scheme, url.Host, url.Port).Uri, topic);
    }

    /// <summary>Nobody on the way can read what is sent there: https, or a server on this PC or in the user's own network. macOS blocks other http by itself.</summary>
    internal static bool Private(Uri target)
    {
        if (target.Scheme == "https" || target.IsLoopback) return true;
        if (!IPAddress.TryParse(target.Host.Trim('[', ']'), out var address))
            return !target.Host.Contains('.') || target.Host.EndsWith(".local", StringComparison.OrdinalIgnoreCase);
        if (address.IsIPv6LinkLocal || address.IsIPv6UniqueLocal) return true;
        var b = address.GetAddressBytes();
        return b.Length == 4 && (b[0] == 10 || b[0] == 172 && b[1] is >= 16 and < 32 || b[0] == 192 && b[1] == 168 || b[0] == 169 && b[1] == 254
            || b[0] == 100 && b[1] is >= 64 and < 128);
    }

    internal static bool IsServer(Uri url) =>
        url.IsAbsoluteUri && url.Scheme is "https" or "http" && url.Host.Length != 0;
}

/// <param name="log">One line for each send: event, topic (hidden for ntfy.sh, where a topic's name is its secret) and status, never the token or the text.</param>
public sealed class NtfySender(ISecretStore secrets, TimeProvider time, HttpMessageHandler? handler = null, Action<string>? log = null) : IDisposable
{
    private readonly Http http = new(handler);
    private readonly Lock gate = new();
    private readonly HashSet<Task> underWay = [];

    /// <summary>Ends when what is being sent now has gone out. An alert counts as announced from the start, so the app waits for this before it quits.</summary>
    public Task Finish() { lock (gate) return Task.WhenAll(underWay); }

    public void Dispose() => http.Dispose();

    public Task Send(Alert alert, string server, string topic)
    {
        if (!Uri.TryCreate(server, UriKind.RelativeOrAbsolute, out var url)) return Task.CompletedTask;

        var eventId = Ntfy.EventId(time.GetLocalNow(), (ushort)Random.Shared.Next(1 << 16));
        var message = Ntfy.Body(alert.Body, Ntfy.Flow(alert.Key), eventId, Ntfy.ShortHost(Environment.MachineName));
        var critical = alert.Level == AlertLevel.Critical;
        var tags = Ntfy.Tags([critical ? "rotating_light" : "warning"]);

        var sending = Task.Run(async () =>
        {
            var token = Ntfy.ReadSecret(secrets, Ntfy.Secret.Token);
            var fallback = Ntfy.ReadSecret(secrets, Ntfy.Secret.FallbackUrl);
            var status = Ntfy.IsServer(url) ? await Post(url, topic) : null;
            if (fallback is not null && Ntfy.ShouldFallback(status, true) && Ntfy.SplitTopicUrl(fallback) is { } other)
                await Post(other.Server, other.Topic);

            async Task<int?> Post(Uri target, string targetTopic)
            {
                using var request = new HttpRequestMessage(HttpMethod.Post, target);
                request.Content = JsonContent.Create(new
                {
                    title = alert.Title,
                    message,
                    priority = critical ? 4 : 3,
                    tags,
                    topic = targetTopic,
                }, mediaType: new("application/json"));
                var hidden = Ntfy.Private(target);
                if (Ntfy.Authorization(token, target, url) is { } auth && hidden)
                    request.Headers.TryAddWithoutValidation("Authorization", auth);
                int? status = null;
                try { status = (await http.Send(request, CancellationToken.None)).Status; }
                catch (UsageException) { }
                log?.Invoke($"ntfy event={eventId} topic={(target.Host == "ntfy.sh" ? "(hidden)" : targetTopic)} http={status?.ToString(CultureInfo.InvariantCulture) ?? "error"}"
                    + (!hidden && !string.IsNullOrEmpty(token) ? " token not sent: http to a server outside your network" : ""));
                return status;
            }
        });
        lock (gate) underWay.Add(sending);
        _ = sending.ContinueWith(t => { lock (gate) underWay.Remove(t); }, TaskScheduler.Default);
        return sending;
    }
}
