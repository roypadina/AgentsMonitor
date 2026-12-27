using System.Text.Json;

namespace AgentsMonitor.Tests;

public sealed class NtfyTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 20, 12, 0, 0, TimeSpan.Zero);
    private static readonly Alert Alert = new(Guid.Empty, "Work", "weekly_all|work", "Usage", "Check usage.", AlertLevel.Critical);

    [Theory]
    [InlineData("https://EXAMPLE.invalid:443/Work", true)]
    [InlineData("https://example.invalid:444/Work", false)]
    [InlineData("http://example.invalid:443/Work", false)]
    [InlineData("https://example.invalid.other.invalid/Work", false)]
    [InlineData("https://example.invalid@other.invalid/Work", false)]
    [InlineData("https://other.invalid@example.invalid/Work", true)]
    public void OriginContainsSchemeHostAndPort(string target, bool same)
    {
        var server = new Uri("https://example.invalid");
        Assert.Equal(same, Ntfy.SameOrigin(new(target), server));
        Assert.Equal(same ? "Bearer fixture-value" : null, Ntfy.Authorization("fixture-value", new(target), server));
        Assert.Null(Ntfy.Authorization("", new(target), server));
    }

    [Fact]
    public void FooterAndSecretNamesFollowTheContract()
    {
        var store = new MemorySecrets();
        Ntfy.SetSecret(store, Ntfy.Secret.Token, " fixture-value \n");
        Ntfy.SetSecret(store, Ntfy.Secret.FallbackUrl, "https://other.example.invalid/Work");
        Assert.Equal("fixture-value", Ntfy.ReadSecret(store, Ntfy.Secret.Token));
        Assert.Contains(Ntfy.BundleId + ".ntfy-token", store.Names);
        Assert.Contains(Ntfy.BundleId + ".ntfy-fallback-url", store.Names);
        Ntfy.SetSecret(store, Ntfy.Secret.Token, " \n");
        Assert.Null(Ntfy.ReadSecret(store, Ntfy.Secret.Token));

        Assert.Equal(new[] { "agents-monitor", "warning" }, Ntfy.Tags(["warning"]));
        Assert.Equal("weekly-model-limit", Ntfy.Flow("weekly_scoped|Work"));
        Assert.Equal("workspace-limit", Ntfy.Flow("workspace_limit"));
        Assert.Equal("extra-usage", Ntfy.Flow("spendBurst"));
        Assert.Equal("openrouter-spend", Ntfy.Flow("or"));
        Assert.Equal("unknown-window|work", Ntfy.Flow("Unknown Window|Work"));
        var eventId = Ntfy.EventId(Now.ToOffset(TimeSpan.FromHours(2)), 0x42);
        Assert.Equal("20261220-140000-0042", eventId);
        Assert.Equal("Check usage.\n\nsender: agents-monitor@work\nflow: weekly-limit\nevent: 20261220-140000-0042\nlog: %LOCALAPPDATA%\\AgentsMonitor\\log",
            Ntfy.Body("Check usage.", Ntfy.Flow(Alert.Key), eventId, Ntfy.ShortHost("work.example.invalid")));
    }

    [Fact]
    public void TopicUrlUsesFirstDecodedPathComponent()
    {
        Assert.Equal((new Uri("https://example.invalid:444/"), "Work room"),
            Ntfy.SplitTopicUrl(" https://example.invalid:444//Work%20room/more?choice=1 "));
        Assert.Equal((new Uri("https://example.invalid/"), "Work"),
            Ntfy.SplitTopicUrl("https://example.invalid/Work%2Froom/more"));
        Assert.Null(Ntfy.SplitTopicUrl("https://example.invalid/?topic=Work"));
        Assert.Null(Ntfy.SplitTopicUrl("ftp://example.invalid/Work"));
    }

    [Theory]
    [InlineData(200, true, 1)]
    [InlineData(299, false, 1)]
    [InlineData(302, false, 2)]
    [InlineData(401, true, 2)]
    [InlineData(403, false, 2)]
    [InlineData(429, false, 2)]
    [InlineData(500, true, 2)]
    [InlineData(null, false, 2)]
    public async Task FallbackReusesPayloadAndScopesAuthorization(int? status, bool sameOrigin, int count)
    {
        var secrets = new MemorySecrets();
        Ntfy.SetSecret(secrets, Ntfy.Secret.Token, "fixture-value");
        var fallback = sameOrigin ? "https://example.invalid:443/Personal" : "https://other.example.invalid/Personal";
        Ntfy.SetSecret(secrets, Ntfy.Secret.FallbackUrl, fallback);
        var handler = new ClientHandler(i =>
        {
            if (i > 0) return ClientHandler.Reply(200);
            if (status is null) throw new HttpRequestException("fixture-value");
            return ClientHandler.Reply(status.Value, "fixture-value");
        });
        using var sender = new NtfySender(secrets, new TestClock(Now), handler);

        await sender.Send(Alert, "https://example.invalid/service", "Work");
        var requests = handler.Requests;
        Assert.Equal(count, requests.Length);
        Assert.All(requests, r =>
        {
            Assert.Equal(HttpMethod.Post, r.Method);
            Assert.Equal("application/json", r.Headers["Content-Type"]);
        });
        Assert.Equal(new Uri("https://example.invalid/service"), requests[0].Address);
        Assert.Equal("Bearer fixture-value", requests[0].Headers["Authorization"]);
        using var primary = JsonDocument.Parse(requests[0].Body);
        Assert.Equal("Work", primary.RootElement.GetProperty("topic").GetString());
        Assert.Equal(Alert.Title, primary.RootElement.GetProperty("title").GetString());
        Assert.Equal(new[] { "agents-monitor", "rotating_light" },
            primary.RootElement.GetProperty("tags").EnumerateArray().Select(tag => tag.GetString()));
        Assert.Equal(4, primary.RootElement.GetProperty("priority").GetInt32());
        var message = primary.RootElement.GetProperty("message").GetString();
        Assert.StartsWith(Alert.Body + "\n\nsender: agents-monitor@", message, StringComparison.Ordinal);
        if (count == 1) return;

        Assert.Equal(new Uri(new Uri(fallback), "/"), requests[1].Address);
        Assert.Equal(sameOrigin, requests[1].Headers.ContainsKey("Authorization"));
        using var secondary = JsonDocument.Parse(requests[1].Body);
        Assert.Equal("Personal", secondary.RootElement.GetProperty("topic").GetString());
        Assert.Equal(message, secondary.RootElement.GetProperty("message").GetString());
    }

    [Fact]
    public async Task RelativeServerFallsBackWithoutAuthorization()
    {
        var secrets = new MemorySecrets();
        Ntfy.SetSecret(secrets, Ntfy.Secret.Token, "fixture-value");
        Ntfy.SetSecret(secrets, Ntfy.Secret.FallbackUrl, "https://example.invalid/Personal");
        var handler = new ClientHandler(_ => ClientHandler.Reply(200));
        using var sender = new NtfySender(secrets, new TestClock(Now), handler);

        await sender.Send(Alert, "service", "Work");
        var request = Assert.Single(handler.Requests);
        Assert.Equal(new Uri("https://example.invalid/"), request.Address);
        Assert.False(request.Headers.ContainsKey("Authorization"));
    }

    [Theory]
    [InlineData(false, false, false, false, null, 0, "", null)]
    [InlineData(false, true, true, false, null, 0, "", null)]
    [InlineData(true, false, true, false, null, 1, "Notify:True", null)]
    [InlineData(true, true, true, false, null, 1, "PopUp:True,Notify:False", null)]
    [InlineData(true, true, false, false, null, 1, "PopUp:False,Notify:False", null)]
    [InlineData(false, true, true, true, "", 0, "", null)]
    [InlineData(false, true, true, true, null, 1, "", "Work")]
    [InlineData(false, true, true, true, "Personal", 1, "", "Personal")]
    [InlineData(true, true, false, true, "", 1, "PopUp:False,Notify:False", null)]
    [InlineData(true, false, true, true, "Personal", 1, "Notify:True", "Personal")]
    public async Task DeliveryCountsAnAlertOnce(bool desktop, bool popUp, bool sound, bool phone, string? topic,
        int count, string calls, string? postedTopic)
    {
        var settings = new Settings { ToastEnabled = popUp, SoundEnabled = sound, NtfyServer = "https://example.invalid", NtfyDefaultTopic = topic == "" ? "" : "Work" };
        var account = new Account { Name = "Work", Kind = new AccountKind.Remote(), DesktopAlerts = desktop, NtfyEnabled = phone, NtfyTopicOverride = topic };
        var channels = new Channels();
        var posted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var handler = new ClientHandler(_ =>
        {
            posted.TrySetResult();
            return ClientHandler.Reply(200);
        });
        using var sender = new NtfySender(new MemorySecrets(), new TestClock(Now), handler);
        var delivery = new AlertDelivery(() => settings, channels, sender);

        Assert.Equal(0, delivery.Deliver([], account));
        Assert.Equal(count, delivery.Deliver([Alert], account));
        Assert.Equal(calls, string.Join(",", channels.Calls));
        if (postedTopic is null) Assert.Empty(handler.Requests);
        else
        {
            await posted.Task.WaitAsync(TimeSpan.FromSeconds(5), TestContext.Current.CancellationToken);
            using var payload = JsonDocument.Parse(Assert.Single(handler.Requests).Body);
            Assert.Equal(postedTopic, payload.RootElement.GetProperty("topic").GetString());
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task AFailingChannelLosesNothingElse(bool popUpFails)
    {
        var settings = new Settings { ToastEnabled = true, NtfyServer = "https://example.invalid", NtfyDefaultTopic = "Work" };
        var account = new Account { Name = "Work", Kind = new AccountKind.Remote(), DesktopAlerts = true, NtfyEnabled = true };
        var channels = new Failing(popUpFails);
        var handler = new ClientHandler(_ => ClientHandler.Reply(200));
        using var sender = new NtfySender(new MemorySecrets(), new TestClock(Now), handler);
        var faults = new List<Exception>();
        var delivery = new AlertDelivery(() => settings, channels, sender, faults.Add);

        Assert.Equal(2, delivery.Deliver([Alert, Alert], account));
        await sender.Finish().WaitAsync(TimeSpan.FromSeconds(5), TestContext.Current.CancellationToken);
        Assert.Equal(2, handler.Requests.Length);
        // A pop-up that did not show leaves Windows to show the banner.
        Assert.Equal(popUpFails ? "PopUp,Notify:True,PopUp,Notify:False" : "PopUp,Notify:False,PopUp,Notify:False", string.Join(",", channels.Calls));
        Assert.Equal(popUpFails ? 1 : 2, faults.Count);
    }

    [Theory]
    [InlineData("https://example.invalid", "made-up-room", 200, "made-up-room", "200")]
    [InlineData("https://ntfy.sh", "made-up-room", 403, "(hidden)", "403")]
    [InlineData("https://example.invalid", "made-up-room", null, "made-up-room", "error")]
    public async Task EachSendIsLoggedWithoutSecretsOrText(string server, string topic, int? status, string logged, string said)
    {
        var secrets = new MemorySecrets();
        Ntfy.SetSecret(secrets, Ntfy.Secret.Token, "fixture-value");
        var handler = new ClientHandler(_ => status is { } code ? ClientHandler.Reply(code) : throw new HttpRequestException("fixture-value"));
        var lines = new List<string>();
        using var sender = new NtfySender(secrets, new TestClock(Now), handler, lines.Add);

        await sender.Send(Alert, server, topic);

        using var payload = JsonDocument.Parse(Assert.Single(handler.Requests).Body);
        var eventId = payload.RootElement.GetProperty("message").GetString()!.Split("\nevent: ")[^1].Split('\n')[0];
        // The whole line, so neither the token nor the alert's words can be in it.
        Assert.Equal($"ntfy event={eventId} topic={logged} http={said}", Assert.Single(lines));
    }

    [Fact]
    public async Task FinishWaitsForASlowPost()
    {
        using var release = new ManualResetEventSlim();
        var handler = new ClientHandler(_ =>
        {
            release.Wait(TimeSpan.FromSeconds(5));
            return ClientHandler.Reply(200);
        });
        var lines = new List<string>();
        using var sender = new NtfySender(new MemorySecrets(), new TestClock(Now), handler, lines.Add);

        _ = sender.Send(Alert, "https://example.invalid", "Work");
        var finish = sender.Finish();
        await Task.Delay(100, TestContext.Current.CancellationToken);
        Assert.False(finish.IsCompleted);
        release.Set();
        await finish.WaitAsync(TimeSpan.FromSeconds(5), TestContext.Current.CancellationToken);
        Assert.Single(lines);
    }

    [Theory]
    [InlineData("https://public.example.invalid", true)]
    [InlineData("http://public.example.invalid", false)]
    [InlineData("http://8.8.8.8", false)]
    [InlineData("http://172.15.0.1", false)]
    [InlineData("http://172.32.0.1", false)]
    [InlineData("http://192.169.0.1", false)]
    [InlineData("http://100.63.0.1", false)]
    [InlineData("http://100.128.0.1", false)]
    [InlineData("http://[2001:db8::1]", false)]
    [InlineData("http://127.0.0.1:8080", true)]
    [InlineData("http://localhost", true)]
    [InlineData("http://[::1]", true)]
    [InlineData("http://10.0.0.5", true)]
    [InlineData("http://172.16.0.5", true)]
    [InlineData("http://172.31.0.5", true)]
    [InlineData("http://192.168.1.5", true)]
    [InlineData("http://169.254.1.5", true)]
    [InlineData("http://100.64.0.5", true)]
    [InlineData("http://[fe80::1]", true)]
    [InlineData("http://[fd00::1]", true)]
    [InlineData("http://nas", true)]
    [InlineData("http://nas.LOCAL", true)]
    public async Task TheTokenGoesOnlyWhereNobodyOnTheWayCanReadIt(string server, bool sent)
    {
        Assert.Equal(sent, Ntfy.Private(new(server)));

        var secrets = new MemorySecrets();
        Ntfy.SetSecret(secrets, Ntfy.Secret.Token, "fixture-value");
        var handler = new ClientHandler(_ => ClientHandler.Reply(200));
        var lines = new List<string>();
        using var sender = new NtfySender(secrets, new TestClock(Now), handler, lines.Add);

        await sender.Send(Alert, server, "Work");
        Assert.Equal(sent, Assert.Single(handler.Requests).Headers.ContainsKey("Authorization"));
        Assert.Equal(!sent, Assert.Single(lines).EndsWith("token not sent: http to a server outside your network", StringComparison.Ordinal));
        Assert.DoesNotContain("fixture-value", lines[0], StringComparison.Ordinal);
    }

    private sealed class Failing(bool popUpFails) : IAlertChannels
    {
        public List<string> Calls { get; } = [];

        public void PopUp(Alert alert, bool sound)
        {
            Calls.Add("PopUp");
            if (popUpFails && Calls.Count == 1) throw new InvalidOperationException();
        }

        public void Notify(Alert alert, bool banner)
        {
            Calls.Add($"Notify:{banner}");
            if (!popUpFails) throw new InvalidOperationException();
        }
    }

    private sealed class Channels : IAlertChannels
    {
        public List<string> Calls { get; } = [];
        public void Notify(Alert alert, bool banner) => Calls.Add($"Notify:{banner}");
        public void PopUp(Alert alert, bool sound) => Calls.Add($"PopUp:{sound}");
    }
}
