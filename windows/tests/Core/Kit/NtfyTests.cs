namespace AgentsMonitor.Tests.Kit;

public sealed class NtfyTests
{
    private static readonly Uri Server = new("https://ntfy.example.test");

    [Fact]
    public void TestAuthHeaderOnlyToSameOrigin()
    {
        Assert.Equal("Bearer tk", Ntfy.Authorization("tk", new Uri("https://NTFY.example.test:443/other"), Server));
        Assert.Null(Ntfy.Authorization("tk", new Uri("https://ntfy.sh"), Server));
        Assert.Null(Ntfy.Authorization("tk", new Uri("http://ntfy.example.test"), Server));
        Assert.Null(Ntfy.Authorization("tk", new Uri("https://ntfy.example.test:8443"), Server));
        Assert.Null(Ntfy.Authorization(null, Server, Server));
        Assert.Null(Ntfy.Authorization("", Server, Server));
    }

    [Fact]
    public void TestFooterAndFirstTag()
    {
        Assert.Equal(new[] { "agents-monitor", "warning" }, Ntfy.Tags(["warning"]));
        var body = Ntfy.Body("Session at 90%", "session-limit", "20261025-101500-7f3a", "MacBook");
        Assert.Equal("Session at 90%\n\nsender: agents-monitor@MacBook\nflow: session-limit\nevent: 20261025-101500-7f3a\nlog: %LOCALAPPDATA%\\AgentsMonitor\\log", body);
        Assert.Equal("MacBook", Ntfy.ShortHost("MacBook.local"));
    }

    [Fact]
    public void TestEventIdFormat()
    {
        var clock = new TestClock(new DateTimeOffset(2026, 10, 25, 10, 15, 0, TimeSpan.Zero));
        var id = Ntfy.EventId(clock.GetLocalNow(), 0x7f3a);

        Assert.Matches(@"^[0-9]{8}-[0-9]{6}-[0-9a-f]{4}\z", id);
        Assert.Equal("-00ab", Ntfy.EventId(clock.GetLocalNow(), 0xAB)[^5..]);
    }

    [Fact]
    public void TestFlowFromAlertKey()
    {
        Assert.Equal("session-limit", Ntfy.Flow("session|"));
        Assert.Equal("weekly-limit", Ntfy.Flow("weekly_all|"));
        Assert.Equal("weekly-model-limit", Ntfy.Flow("weekly_scoped|Fable"));
        Assert.Equal("extra-usage", Ntfy.Flow("spendBurst"));
        Assert.Equal("test", Ntfy.Flow("test"));
    }

    [Fact]
    public void TestFallbackDecision()
    {
        Assert.False(Ntfy.ShouldFallback(200, hasFallback: true));
        Assert.False(Ntfy.ShouldFallback(204, hasFallback: true));
        Assert.True(Ntfy.ShouldFallback(401, hasFallback: true));
        Assert.True(Ntfy.ShouldFallback(500, hasFallback: true));
        Assert.True(Ntfy.ShouldFallback(null, hasFallback: true));
        Assert.False(Ntfy.ShouldFallback(500, hasFallback: false));
        Assert.False(Ntfy.ShouldFallback(null, hasFallback: false));
    }

    [Fact]
    public void TestSplitTopicURL()
    {
        var parts = Ntfy.SplitTopicUrl("https://ntfy.sh/some-topic");
        Assert.NotNull(parts);
        Assert.Equal(new Uri("https://ntfy.sh"), parts.Value.Server);
        Assert.Equal("some-topic", parts.Value.Topic);
        Assert.Null(Ntfy.SplitTopicUrl("https://ntfy.sh"));
        Assert.Null(Ntfy.SplitTopicUrl("not a url"));
        Assert.Null(Ntfy.Authorization("tk", parts.Value.Server, Server));
    }

    [Fact]
    public void TestSettingsHoldNoSecretsAndOldBlobDecodes()
    {
        string encoded = Json.Text(new Settings().Write()).ToLowerInvariant();
        Assert.DoesNotContain("token", encoded);
        Assert.DoesNotContain("fallback", encoded);

        var decoded = Settings.Read(Json.Parse("""{"ntfyServer":"https://ntfy.sh","ntfyDefaultTopic":"t"}"""));
        Assert.NotNull(decoded);
        Assert.Equal("https://ntfy.sh", decoded.NtfyServer);
        Assert.Equal("t", decoded.NtfyDefaultTopic);
    }
}
