using System.Text.Json.Nodes;
using AgentsMonitor;

namespace AgentsMonitor.Tests;

public class AlertStyleTests
{
    private static Settings Decode(string json) => Settings.Read(JsonNode.Parse(json))!;

    [Fact]
    public void TestLevelMapsToCase()
    {
        static Alert Make(AlertLevel level) => new(Guid.Empty, "Work", "k", "title", "body", level);
        Assert.Equal(AlertCase.Warning, Make(AlertLevel.Warning).Case);
        Assert.Equal(AlertCase.Warning, Make(AlertLevel.None).Case);
        Assert.Equal(AlertCase.Critical, Make(AlertLevel.Critical).Case);
    }

    [Fact]
    public void TestMissingKeyIsEmpty()
    {
        const string old = """{"pollSeconds":300,"thresholds":{"warning":70,"critical":90},"ntfyServer":"https://ntfy.example","ntfyDefaultTopic":"my-topic","showPercentInMenuBar":false,"toastEnabled":false,"soundEnabled":false}""";
        foreach (var s in new[] { Decode("{}"), Decode(old) }) Assert.Empty(s.AlertStyles);
    }

    [Fact]
    public void TestAlertStylesDropUnknownCases()
    {
        var s = Decode("""{"alertStyles":{"warning":"island","critical":"classic","bogus":"capsule"}}""");
        Assert.Equal(new Dictionary<string, string> { ["warning"] = "island", ["critical"] = "classic" }, s.AlertStyles);
    }

    [Fact]
    public void TestWrongTypeKeepsTheOtherSettings()
    {
        foreach (var json in new[] { """{"alertStyles":"island","ntfyDefaultTopic":"t","alertStyles2":1}""", """{"alertStyles":{"warning":5},"ntfyDefaultTopic":"t"}""" })
        {
            var s = Decode(json);
            Assert.Empty(s.AlertStyles);
            Assert.Equal("t", s.NtfyDefaultTopic);
        }
    }

    [Fact]
    public void TestRoundTripWritesAnObject()
    {
        var s = new Settings { AlertStyles = new Dictionary<string, string> { ["critical"] = "island" } };
        var node = s.Write();
        var back = Settings.Read(node)!;
        Assert.Equal(s.Write().ToJsonString(), back.Write().ToJsonString());
        Assert.Equal("island", node["alertStyles"]!["critical"]!.GetValue<string>());
        Assert.Single(node["alertStyles"]!.AsObject());
    }

    [Fact]
    public void TestGroupAlwaysExpanded()
    {
        Assert.False(Decode("{}").GroupAlwaysExpanded);
        Assert.False(Decode("""{"toastEnabled":false}""").GroupAlwaysExpanded);
        var s = new Settings { GroupAlwaysExpanded = true };
        Assert.True(Settings.Read(s.Write())!.GroupAlwaysExpanded);
    }
}
