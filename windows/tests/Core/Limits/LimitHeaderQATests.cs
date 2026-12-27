using System.Text;

namespace AgentsMonitor.Tests;

public sealed class LimitHeaderQATests
{
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(1_798_300_000);

    private static AccountState OpenAIState(string json) =>
        new AccountState.Ok(OpenAI.Decode(Encoding.UTF8.GetBytes(json), Now));

    private static string Say(params AccountState[] states) => new Standing(states, new Look()).Sentence;

    private static string Workspace(int used) => $$"""{"spend_control":{"individual_limit":{"used_percent":{{used}} } } }""";

    [Fact]
    public void LR11NoMainLimitIsJudgedByTheFullestOne()
    {
        Assert.Equal("Room to work", Say(OpenAIState(Workspace(40))));
        Assert.Equal("Nearly full", Say(OpenAIState(Workspace(90))));
        const string features = """
            {"additional_rate_limits":[{"limit_name":"A","rate_limit":{"primary_window":{"used_percent":20}}},{"limit_name":"B","rate_limit":{"primary_window":{"used_percent":100}}}]}
            """;
        Assert.Equal("Limit reached", Say(OpenAIState(features)));
        var gemini = Gemini.Decode("""{"groups":[{"name":"Claude and GPT models","buckets":[{"window":"WEEKLY","remaining_fraction":0.8}]}]}"""u8, Now);
        Assert.Equal("Room to work", Say(new AccountState.Ok(gemini)));
    }

    [Fact]
    public void LR12OnlyCreditsLeftIsRoom()
    {
        Assert.Equal("Room to work", Say(OpenAIState("""{"credits":{"has_credits":true,"balance":"12.5"}}""")));
        Assert.Equal("Room to work", Say(OpenAIState("""{"credits":{"has_credits":true}}""")));
        Assert.Equal("Room to work", Say(OpenAIState("""{"credits":{"unlimited":true}}""")));
    }

    [Fact]
    public void LR13OnlyCreditsAndNoneLeftIsFull()
    {
        string[] answers = [
            """{"credits":{"has_credits":false}}""",
            """{"credits":{"has_credits":true,"balance":"0"}}""",
            """{"credits":{"has_credits":true,"balance":"5","overage_limit_reached":true}}""",
            """{"credits":{"has_credits":true,"balance":"5"},"spend_control":{"reached":true}}""",
        ];
        foreach (var answer in answers)
            Assert.Equal("Limit reached", Say(OpenAIState(answer)));
    }

    [Fact]
    public void LR14GettingYourUsageOnlyWhileAnAnswerIsMissing()
    {
        Assert.Equal("Getting your usage", Say(new AccountState.Idle()));
        Assert.Equal("Getting your usage", Say(new AccountState.RateLimited(Now.AddSeconds(60))));
        var nothing = OpenAIState("""{"plan_type":"business"}""");
        Assert.Equal("Agents Monitor", Say(nothing));
        Assert.Equal("Getting your usage", Say(nothing, new AccountState.Idle()));
        Assert.Equal(1, new Standing([nothing, new AccountState.Idle()], new Look()).Waiting);
    }
}
