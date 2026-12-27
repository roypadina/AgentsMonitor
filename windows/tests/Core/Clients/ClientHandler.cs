using System.Collections.Concurrent;
using System.Net;
using System.Text;

namespace AgentsMonitor.Tests;

internal sealed record ClientRequest(Uri Address, HttpMethod Method, Dictionary<string, string> Headers, string Body);

internal sealed class ClientHandler(Func<int, HttpResponseMessage> respond) : HttpMessageHandler
{
    private readonly ConcurrentQueue<ClientRequest> requests = new();
    private int calls;

    public ClientRequest[] Requests => requests.ToArray();

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
    {
        var headers = request.Headers.NonValidated.ToDictionary(h => h.Key, h => h.Value.ToString(), StringComparer.OrdinalIgnoreCase);
        if (request.Content is { } content)
            foreach (var h in content.Headers.NonValidated)
                headers.Add(h.Key, h.Value.ToString());

        var body = request.Content is { } data ? await data.ReadAsStringAsync(cancellationToken) : "";
        requests.Enqueue(new(request.RequestUri!, request.Method, headers, body));
        return respond(Interlocked.Increment(ref calls) - 1);
    }

    public static HttpResponseMessage Reply(int status, string body = "")
    {
        var response = new HttpResponseMessage((HttpStatusCode)status) { Content = new StringContent(body, Encoding.UTF8) };
        if (status is >= 300 and < 400)
            response.Headers.Location = new("https://other.example.invalid/redirect");
        return response;
    }
}
