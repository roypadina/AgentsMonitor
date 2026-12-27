using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Security.Authentication;

namespace AgentsMonitor;

/// <param name="seconds">How long a server may say nothing, as `timeoutInterval`: every part of an answer starts it again.</param>
internal sealed class Http(HttpMessageHandler? handler = null, int seconds = 10) : IDisposable
{
    /// <summary>A server that sends for ever, a little at a time or a lot, must end too.</summary>
    private static readonly TimeSpan Longest = TimeSpan.FromMinutes(2);
    private const int MaxBody = 32 << 20;
    /// <summary>No server parks us longer, whatever it says. Also what a clock set back can cost.</summary>
    public static readonly TimeSpan MaxRetryAfter = TimeSpan.FromDays(1);

    private readonly HttpClient client = new(handler ?? CreateHandler()) { Timeout = Timeout.InfiniteTimeSpan };

    internal static SocketsHttpHandler CreateHandler() => new()
    {
        AllowAutoRedirect = false,
        UseCookies = false,
        AutomaticDecompression = DecompressionMethods.All,
        DefaultProxyCredentials = CredentialCache.DefaultCredentials,  // a company's proxy may want the Windows sign-in
        ConnectCallback = Connect,
    };

    /// <summary>
    /// .NET tries a server's addresses one after the other. Where IPv6 is announced but dead that takes longer than any request may, so the next
    /// address starts a quarter of a second after the one before, and the first connection wins.
    /// </summary>
    private static async ValueTask<Stream> Connect(SocketsHttpConnectionContext context, CancellationToken stop)
    {
        var to = context.DnsEndPoint;
        var all = await Dns.GetHostAddressesAsync(to.Host, stop);
        var (v6, v4) = (all.Where(a => a.AddressFamily == AddressFamily.InterNetworkV6).ToArray(), all.Where(a => a.AddressFamily == AddressFamily.InterNetwork).ToArray());
        // By turns, so that one dead family costs one step.
        var addresses = Enumerable.Range(0, Math.Max(v6.Length, v4.Length)).SelectMany(i => v6.Skip(i).Take(1).Concat(v4.Skip(i).Take(1))).ToArray();
        if (addresses.Length == 0) throw new SocketException((int)SocketError.HostNotFound);

        using var others = CancellationTokenSource.CreateLinkedTokenSource(stop);
        var open = new List<Task<Socket>>();
        Exception? failed = null;
        try
        {
            for (var next = 0; next < addresses.Length || open.Count > 0;)
            {
                if (next < addresses.Length) open.Add(One(addresses[next++]));
                var step = Task.Delay(next < addresses.Length ? 250 : Timeout.Infinite, others.Token);
                if (await Task.WhenAny([.. open, step]) is not Task<Socket> done)
                {
                    stop.ThrowIfCancellationRequested();
                    continue;
                }
                open.Remove(done);
                if (done.IsCompletedSuccessfully) return new NetworkStream(done.Result, ownsSocket: true);
                failed ??= done.Exception?.InnerException;
            }
        }
        finally
        {
            others.Cancel();
            foreach (var late in open) _ = late.ContinueWith(t => { if (t.IsCompletedSuccessfully) t.Result.Dispose(); else _ = t.Exception; }, TaskScheduler.Default);
        }
        stop.ThrowIfCancellationRequested();
        throw failed ?? new SocketException((int)SocketError.HostUnreachable);

        async Task<Socket> One(IPAddress address)
        {
            var socket = new Socket(address.AddressFamily, SocketType.Stream, ProtocolType.Tcp) { NoDelay = true };
            try
            {
                await socket.ConnectAsync(new IPEndPoint(address, to.Port), others.Token);
                return socket;
            }
            catch
            {
                socket.Dispose();
                throw;
            }
        }
    }

    public void Dispose() => client.Dispose();

    public async Task<UsageReply> Send(HttpRequestMessage request, CancellationToken stop)
    {
        try
        {
            using var whole = CancellationTokenSource.CreateLinkedTokenSource(stop);
            whole.CancelAfter(Longest);
            using var silent = CancellationTokenSource.CreateLinkedTokenSource(whole.Token);
            var quiet = TimeSpan.FromSeconds(seconds);
            silent.CancelAfter(quiet);
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, silent.Token);
            await using var content = await response.Content.ReadAsStreamAsync(silent.Token);
            using var body = new MemoryStream();
            var part = new byte[16 << 10];
            while (true)
            {
                silent.CancelAfter(quiet);
                var read = await content.ReadAsync(part, silent.Token);
                if (read == 0) break;
                if (body.Length + read > MaxBody) throw new InvalidDataException();
                body.Write(part, 0, read);
            }
            return new((int)response.StatusCode, body.ToArray(), RetryAfter(response.Headers));
        }
        catch (Exception error)
        {
            stop.ThrowIfCancellationRequested();
            throw new UsageException(UsageFault.Transport, detail: Reason(error));
        }
    }

    private static TimeSpan? RetryAfter(HttpResponseHeaders headers)
    {
        // Swift takes a number of seconds, including fractions, rather than an HTTP date.
        if (headers.TryGetValues("Retry-After", out var values)
            && double.TryParse(values.FirstOrDefault(), NumberStyles.Float, CultureInfo.InvariantCulture, out var seconds)
            && double.IsFinite(seconds))
            return TimeSpan.FromSeconds(Math.Clamp(seconds, -MaxRetryAfter.TotalSeconds, MaxRetryAfter.TotalSeconds));
        return null;
    }

    private static string Reason(Exception error)
    {
        for (Exception? cause = error; cause is not null; cause = cause.InnerException)
        {
            if (cause is TimeoutException or OperationCanceledException) return "timed out";
            if (cause is AuthenticationException) return "secure connection failed";

            var reason = cause switch
            {
                HttpRequestException { HttpRequestError: HttpRequestError.NameResolutionError } => "server not found",
                HttpRequestException { HttpRequestError: HttpRequestError.SecureConnectionError } => "secure connection failed",
                HttpRequestException { HttpRequestError: HttpRequestError.ProxyTunnelError } => "the proxy refused the connection",
                InvalidDataException => "the answer is damaged or too long",
                HttpIOException { HttpRequestError: HttpRequestError.ResponseEnded } => "connection lost",
                SocketException socket => socket.SocketErrorCode switch
                {
                    SocketError.TimedOut => "timed out",
                    SocketError.NetworkDown or SocketError.NetworkUnreachable or SocketError.HostUnreachable => "no internet connection",
                    SocketError.NetworkReset or SocketError.ConnectionAborted or SocketError.ConnectionReset => "connection lost",
                    SocketError.HostNotFound or SocketError.TryAgain or SocketError.NoData => "server not found",
                    SocketError.ConnectionRefused => "connection refused",
                    _ => Sentence(new SocketException(socket.ErrorCode)),
                },
                _ => null,
            };
            if (reason is not null) return reason;
        }

        // Protocol errors and injected handlers can put response text in their exception messages.
        return "connection failed";
    }

    private static string Sentence(Exception systemError)
    {
        var text = systemError.Message.Trim(' ', '.');
        return text[..1].ToLowerInvariant() + text[1..];
    }

    public static byte[] CheckedBody(UsageReply reply, bool forbidden = true) => reply.Status switch
    {
        >= 200 and < 300 => reply.Body,
        401 => throw new UsageException(UsageFault.Unauthorized, reply.Status),
        403 => throw new UsageException(forbidden ? UsageFault.Forbidden : UsageFault.Unauthorized, reply.Status),
        429 => throw new UsageException(UsageFault.RateLimited, reply.Status),
        _ => throw new UsageException(UsageFault.Http, reply.Status),
    };

    public static Uri Address(Uri root, string path, IEnumerable<(string Name, string Value)> query)
    {
        var address = new UriBuilder(new Uri(root, path))
        {
            Query = string.Join("&", query.Select(item => $"{EscapeQueryItem(item.Name)}={EscapeQueryItem(item.Value)}")),
        };
        return address.Uri;
    }

    private static string EscapeQueryItem(string text)
    {
        // URLComponents leaves these query characters alone, including colons in dates.
        var escaped = Uri.EscapeDataString(text);
        foreach (var character in "!$'()*+,;:@/?")
            escaped = escaped.Replace(Uri.HexEscape(character), character.ToString(), StringComparison.Ordinal);
        return escaped;
    }
}
