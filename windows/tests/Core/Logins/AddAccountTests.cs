namespace AgentsMonitor.Tests.Logins;

/// <summary>`AccountChanges.AddLocal` and `AddGemini`: what the Mac's sheets do, which its tests do not reach.</summary>
public sealed class AddAccountTests : IDisposable
{
    private readonly LoginApp app = new();
    public void Dispose() => app.Dispose();

    private static Account Own(string name) => new() { Name = name, Kind = new AccountKind.Remote() };

    [Fact]
    public async Task addLocalWithNothingToAskAddsTheFolder()
    {
        await app.Changes().AddLocal(new(app.In(".claude-work"), "work@example.com"));
        var added = Assert.Single(app.List.List);
        Assert.Equal(("work@example.com", new AccountKind.Local(app.In(".claude-work"))), (added.Name, (AccountKind.Local)added.Kind));
        Assert.Empty(app.Questions.Choices);
        Assert.Equal(1, app.List.Refreshes);
    }

    [Theory]
    [InlineData(null), InlineData(0), InlineData(1)]
    public async Task addLocalAsksWhenAnOwnLoginHasNoEmail(int? pick)
    {
        var own = Own("acct#1");
        app.List.List = [own];
        app.Questions.Pick = _ => pick;
        await app.Changes().AddLocal(new(app.In(".claude-work"), "work@example.com"));
        var asked = Assert.Single(app.Questions.Choices);
        Assert.Equal("Add work@example.com", asked.Title);
        Assert.Equal(["A new account", "acct#1"], asked.Options);
        if (pick is null) Assert.Equal([own], app.List.List);
        else if (pick == 0) Assert.Equal(["acct#1", "work@example.com"], app.List.List.Select(a => a.Name));
        else Assert.Equal([own with { LoginEmail = "work@example.com" }], app.List.List);
    }

    [Fact]
    public async Task addGeminiAddsOnceAfterAGoodCheck()
    {
        app.List.ProbeAnswer = new AccountState.Ok(new([], null, DateTimeOffset.UtcNow));
        Assert.Null(await app.Changes().AddGemini());
        Assert.Null(await app.Changes().AddGemini());
        Assert.Equal(Provider.Gemini, Assert.Single(app.List.List).Provider);
    }

    [Fact]
    public async Task addGeminiAddsNothingAfterAFailedCheckAndSaysWhy()
    {
        app.List.ProbeAnswer = new AccountState.NeedsReauth();
        Assert.Equal("Login token expired", await app.Changes().AddGemini());
        app.List.ProbeAnswer = new AccountState.Failed("no words for this");
        Assert.Equal("Not available right now. Try again in a moment", await app.Changes().AddGemini());
        Assert.Empty(app.List.List);
    }
}
