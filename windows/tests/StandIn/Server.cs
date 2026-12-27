using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace AgentsMonitor.StandIn;

/// <summary>One answer of a path.</summary>
public sealed class Step
{
    public int Status { get; init; } = 200;
    public Dictionary<string, string> Headers { get; init; } = [];
    public string Body { get; init; } = "";
    /// <summary>Makes the body at the moment of the request (in the same process only).</summary>
    public Func<string>? Make { get; init; }
    public int DelayMs { get; init; }
    /// <summary>Only this many bytes of the body are sent, then the connection closes.</summary>
    public int? Cut { get; init; }
    /// <summary>The answer waits for this.</summary>
    public Task? Hold { get; init; }
    /// <summary>Runs after the request is noted and before the answer goes.</summary>
    public Action? Before { get; init; }
}

/// <summary>A request as noted: `Token` is the made-up token's name, never its value.</summary>
public sealed record Seen(string Method, string Path, string Query, string Token, string Body);

/// <summary>
/// Scripted answers per path ("claude/usage", or "claude/usage#name" for one token). A path's steps are used in turn, the last one stays.
/// Also over HTTP: POST /_script {"path", "steps":[{"status","headers","body","delayMs","cut"}]}, GET /_requests.
/// </summary>
public sealed class Server : IDisposable
{
    private readonly TcpListener listener;
    private readonly Lock gate = new();
    private readonly Dictionary<string, Queue<Step>> script = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> tokens = new(StringComparer.Ordinal);
    private readonly List<Seen> seen = [];

    public Uri Url { get; }

    public Server(int port = 0)
    {
        listener = new(IPAddress.Loopback, port);
        listener.Start();
        Url = new($"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}/");
        _ = Accept();
    }

    public void Token(string value, string name) { lock (gate) tokens[value] = name; }
    public void Script(string path, params Step[] steps) { lock (gate) script[path] = new(steps); }
    public void Json(string path, string body) => Script(path, new Step { Body = body });
    public IReadOnlyList<Seen> Requests { get { lock (gate) return [.. seen]; } }
    public IReadOnlyList<Seen> To(string path) => [.. Requests.Where(r => r.Path == path)];
    public void Forget() { lock (gate) seen.Clear(); }
    public void Dispose() => listener.Stop();

    private async Task Accept()
    {
        while (true)
        {
            TcpClient client;
            try { client = await listener.AcceptTcpClientAsync(); }
            catch (Exception e) when (e is SocketException or ObjectDisposedException or InvalidOperationException) { return; }
            _ = Serve(client);
        }
    }

    private async Task Serve(TcpClient client)
    {
        try
        {
            using var _ = client;
            var stream = client.GetStream();
            var head = await Line(stream);
            var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            while (await Line(stream) is { Length: > 0 } line)
            {
                var colon = line.IndexOf(':');
                headers[line[..colon]] = line[(colon + 1)..].Trim();
            }
            var body = new MemoryStream();
            if (headers.GetValueOrDefault("Transfer-Encoding") == "chunked")
            {
                while (Convert.ToInt32(await Line(stream), 16) is > 0 and var size)
                {
                    await Copy(stream, body, size);
                    await Line(stream);
                }
                await Line(stream);
            }
            else if (int.TryParse(headers.GetValueOrDefault("Content-Length"), out var length)) await Copy(stream, body, length);

            var parts = head.Split(' ');
            var target = parts[1].TrimStart('/').Split('?', 2);
            var text = Encoding.UTF8.GetString(body.ToArray());
            var step = Answer(parts[0], target[0], target.Length > 1 ? target[1] : "", headers, text);

            step.Before?.Invoke();
            if (step.Hold is { } hold) await hold;
            if (step.DelayMs > 0) await Task.Delay(step.DelayMs);
            var reply = Encoding.UTF8.GetBytes(step.Make?.Invoke() ?? step.Body);
            var answer = new StringBuilder($"HTTP/1.1 {step.Status} Scripted\r\nConnection: close\r\nContent-Length: {reply.Length}\r\n");
            foreach (var (name, value) in step.Headers) answer.Append($"{name}: {value}\r\n");
            await stream.WriteAsync(Encoding.ASCII.GetBytes(answer.Append("\r\n").ToString()));
            await stream.WriteAsync(reply.AsMemory(0, Math.Min(step.Cut ?? reply.Length, reply.Length)));
        }
        // The other side gave up (stop, time-out).
        catch (Exception e) when (e is IOException or SocketException) { }
    }

    private Step Answer(string method, string path, string query, Dictionary<string, string> headers, string body)
    {
        if (path == "_script")
        {
            var order = JsonNode.Parse(body)!;
            Script((string)order["path"]!, [.. order["steps"]!.AsArray().Select(s => new Step
            {
                Status = (int?)s!["status"] ?? 200,
                Headers = s["headers"]?.AsObject().ToDictionary(h => h.Key, h => (string)h.Value!) ?? [],
                Body = (string?)s["body"] ?? "",
                DelayMs = (int?)s["delayMs"] ?? 0,
                Cut = (int?)s["cut"],
            })]);
            return new();
        }
        if (path == "_requests") return new() { Body = JsonSerializer.Serialize(Requests) };

        var secret = headers.GetValueOrDefault("x-api-key") ?? headers.GetValueOrDefault("Authorization")?.Replace("Bearer ", "");
        lock (gate)
        {
            string Named(string? value) => value is null ? "none" : tokens.GetValueOrDefault(value, "unknown");
            var token = Named(secret);
            // The renewal's token is in the form, not in a header.
            if (path == "claude/token")
                token = Named(body.Split('&').Select(p => p.Split('=', 2)).FirstOrDefault(p => p[0] == "refresh_token") is [_, var r] ? Uri.UnescapeDataString(r) : null);
            seen.Add(new(method, path, query, token, path == "claude/token" ? "" : body));
            if (!script.TryGetValue($"{path}#{token}", out var steps) && !script.TryGetValue(path, out steps)) return new() { Status = 404 };
            return steps.Count > 1 ? steps.Dequeue() : steps.Peek();
        }
    }

    private static async Task<string> Line(Stream stream)
    {
        var line = new List<byte>();
        var one = new byte[1];
        while (true)
        {
            await stream.ReadExactlyAsync(one);
            if (one[0] == '\n') return Encoding.ASCII.GetString([.. line]).TrimEnd('\r');
            line.Add(one[0]);
        }
    }

    private static async Task Copy(Stream from, Stream to, int count)
    {
        var bytes = new byte[count];
        await from.ReadExactlyAsync(bytes);
        to.Write(bytes);
    }
}
