using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Text;

namespace AgentsMonitor.Tests;

/// <summary>`Http` against real sockets on this computer.</summary>
public sealed class HttpWireTests
{
    private static CancellationToken Stop => TestContext.Current.CancellationToken;

    [Fact]
    public async Task EveryPartOfAnAnswerStartsTheSilenceAgain()
    {
        using var server = Listen(IPAddress.Loopback, async (_, stream) =>
        {
            await Say(stream, "HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\n");
            foreach (var part in "work")
            {
                await Task.Delay(1000);  // well below the silence that ends it, also on a busy machine
                await Say(stream, part.ToString());
            }
        });
        using var http = new Http(seconds: 3);
        var took = Stopwatch.StartNew();

        var reply = await Get(http, Url(server));
        Assert.Equal("work", Encoding.ASCII.GetString(reply.Body));
        Assert.True(took.Elapsed > TimeSpan.FromSeconds(3), $"took {took.Elapsed}");
    }

    [Fact]
    public async Task SilenceAfterTheHeadersTimesOut()
    {
        using var server = Listen(IPAddress.Loopback, async (_, stream) =>
        {
            await Say(stream, "HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\n");
            await Task.Delay(5000);
        });
        using var http = new Http(seconds: 1);
        var took = Stopwatch.StartNew();

        Assert.Equal("timed out", await Reason(http, Url(server)));
        Assert.InRange(took.Elapsed, TimeSpan.FromSeconds(0.9), TimeSpan.FromSeconds(3));
    }

    [Fact]
    public async Task ABodyOver32MegabytesIsRefused()
    {
        using var server = Listen(IPAddress.Loopback, async (_, stream) =>
        {
            const int length = (32 << 20) + 1;
            await Say(stream, $"HTTP/1.1 200 OK\r\nContent-Length: {length}\r\nConnection: close\r\n\r\n");
            await stream.WriteAsync(new byte[length]);
        });
        using var http = new Http();

        Assert.Equal("the answer is damaged or too long", await Reason(http, Url(server)));
    }

    [Fact]
    public async Task BytesThatAreNoHttpGiveAPlainReason()
    {
        using var server = Listen(IPAddress.Loopback, (_, stream) => Say(stream, "made up, not HTTP\r\n\r\n"));
        using var http = new Http();

        Assert.Equal("connection failed", await Reason(http, Url(server)));
    }

    [Fact]
    public async Task AProxyThatWantsASignInIsNamed()
    {
        var asked = "";
        using var proxy = Listen(IPAddress.Loopback, (request, stream) =>
        {
            asked = request;
            return Say(stream, "HTTP/1.1 407 Proxy Authentication Required\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
        });
        var handler = Http.CreateHandler();
        handler.Proxy = new WebProxy(Url(proxy));
        using var http = new Http(handler);

        Assert.Equal("the proxy refused the connection", await Reason(http, new("https://example.invalid/")));
        Assert.StartsWith("CONNECT example.invalid:443 ", asked, StringComparison.Ordinal);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task LocalhostFindsAServerOnEitherAddressFamily(bool v6)
    {
        using var server = Listen(v6 ? IPAddress.IPv6Loopback : IPAddress.Loopback,
            (_, stream) => Say(stream, "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"));
        using var http = new Http(seconds: 2);

        Assert.Equal(200, (await Get(http, new($"http://localhost:{((IPEndPoint)server.LocalEndpoint).Port}/"))).Status);
    }

    /// <summary>Answers one connection, after the request's headers have come.</summary>
    private static TcpListener Listen(IPAddress address, Func<string, NetworkStream, Task> answer)
    {
        var listener = new TcpListener(address, 0);
        listener.Start();
        _ = Task.Run(async () =>
        {
            try
            {
                using var client = await listener.AcceptTcpClientAsync();
                var stream = client.GetStream();
                var request = new StringBuilder();
                var buffer = new byte[4096];
                while (!request.ToString().Contains("\r\n\r\n", StringComparison.Ordinal))
                {
                    var read = await stream.ReadAsync(buffer);
                    if (read == 0) return;
                    request.Append(Encoding.ASCII.GetString(buffer, 0, read));
                }
                await answer(request.ToString(), stream);
                // Closing with unread bytes would reset the connection under the answer.
                client.Client.Shutdown(SocketShutdown.Send);
                while (await stream.ReadAsync(buffer) != 0) { }
            }
            catch (Exception e) when (e is IOException or SocketException or ObjectDisposedException) { }  // the other side gave up
        });
        return listener;
    }

    private static Uri Url(TcpListener server) => new($"http://{server.LocalEndpoint}/");

    private static Task Say(Stream stream, string text) => stream.WriteAsync(Encoding.ASCII.GetBytes(text)).AsTask();

    private static async Task<UsageReply> Get(Http http, Uri address)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, address);
        return await http.Send(request, Stop);
    }

    private static async Task<string> Reason(Http http, Uri address)
    {
        var fault = await Assert.ThrowsAsync<UsageException>(() => Get(http, address));
        Assert.Equal(UsageFault.Transport, fault.Fault);
        return fault.Detail;
    }
}
