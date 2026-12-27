using System.Text.Json.Nodes;
using static AgentsMonitor.Tests.Vectors.Dumps;

namespace AgentsMonitor.Tests.Vectors;

public class ClaudeUsageVectorTests
{
    [Fact]
    public void EveryCase() => VectorFile.Run("claude-usage", c =>
        Capture(c.Name, () => Snapshot(UsageSnapshot.DecodeClaude(c.Utf8("json"), c.Now))));
}

public class OpenAIUsageVectorTests
{
    [Fact]
    public void EveryCase() => VectorFile.Run("openai-usage", c =>
    {
        WindowsWords.MapSentences(c.Out);
        return Capture(c.Name, () =>
        {
            var s = OpenAI.Decode(c.Utf8("json"), c.Now);
            var o = Snapshot(s);
            o["openAICoverage"] = OpenAI.Coverage(s);
            o["openAINotes"] = A(OpenAI.Notes(s, c.Now), n => n);
            return o;
        });
    });
}

public class GeminiUsageVectorTests
{
    [Fact]
    public void EveryCase() => VectorFile.Run("gemini-usage", c =>
    {
        WindowsWords.MapSentences(c.Out);
        switch (c.Operation)
        {
            case "decode":
                return Capture(c.Name, () => Snapshot(Gemini.Decode(c.Utf8("json"), c.Now)));
            case "read":
                var r = Gemini.Read((int)c.N("status"), c.Utf8("json"), c.Utf8("err"), c.Now);
                return r.Snapshot is { } s ? Snapshot(s) : O(("error", c.Name), ("message", Gemini.Message(r.Fault!.Value)));
            case "message":
                var message = Gemini.Message(Enum.Parse<GeminiFault>(c.S("error"), true));
                // The whole expected value is one sentence here.
                return message == WindowsWords.Map(Json.Str(c.Out)!) ? c.Out.DeepClone() : V(message);
            default: throw new ArgumentException(c.Operation);
        }
    });

}
