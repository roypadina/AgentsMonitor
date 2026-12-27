using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

public sealed class LimitReadingQATests
{
    private const long Epoch = 1_798_300_000;
    private const long Week = Epoch + 3 * 86_400;
    private const long Month = Epoch + 20 * 86_400;
    private const long SwiftEpoch = 978_307_200;
    private static readonly DateTimeOffset Now = DateTimeOffset.FromUnixTimeSeconds(Epoch);
    private static readonly TimeSpan Wait = TimeSpan.FromSeconds(10);

    private static UsageSnapshot Codex(string json) => OpenAI.Decode(Encoding.UTF8.GetBytes(json), Now);
    private static UsageSnapshot Google(string buckets) => Gemini.Decode(
        Encoding.UTF8.GetBytes("{\"groups\":[{\"name\":\"Gemini Models\",\"buckets\":[" + buckets + "]}]}"), Now);

    private static string Window(int percent, int? seconds = null, long? reset = null)
    {
        var fields = new JsonObject { ["used_percent"] = percent };
        if (seconds is not null) fields["limit_window_seconds"] = seconds.Value;
        if (reset is not null) fields["reset_at"] = reset.Value;
        return fields.ToJsonString();
    }

    private static string Primary(string window) => $$"""{"rate_limit":{"primary_window":{{window}} } }""";
    private static string Both(string primary, string secondary) =>
        $$"""{"rate_limit":{"primary_window":{{primary}},"secondary_window":{{secondary}} } }""";
    private static string Extra(string name, int percent) =>
        $$"""{"limit_name":"{{name}}","rate_limit":{"primary_window":{{Window(percent, 604_800)}} } }""";

    [Fact]
    public void LR01WindowIsNamedByItsOwnLength()
    {
        var weekly = Codex(Primary(Window(40, 604_800)));
        Assert.Equal(["Week"], weekly.Limits.Select(l => l.Label));

        var monthly = Codex(Primary(Window(40, 2_592_000)));
        Assert.Equal(["Month"], monthly.Limits.Select(l => l.Label));
        Assert.Equal(["monthly"], monthly.Limits.Select(l => l.Kind));
        Assert.Equal([30 * 86_400d], monthly.Limits.Select(l => l.WindowLength.TotalSeconds));
        Assert.Equal(["30d"], monthly.Limits.Select(l => l.ShortTag));
        Assert.Equal(40, monthly.BlockingPercent);
        Assert.Equal(["Month"], monthly.CompactLimits.Select(l => l.Label));

        var two = Codex(Both(Window(20, 604_800), Window(60, 604_800)));
        Assert.Equal(["Week"], two.Limits.Select(l => l.Label));
        Assert.Equal([60], two.Limits.Select(l => l.Percent));

        var shortWindow = Codex($$"""{"rate_limit":{"secondary_window":{{Window(1, 86_399)}} } }""");
        Assert.Equal(["session"], shortWindow.Limits.Select(l => l.Kind));
        foreach (var (seconds, kind) in new[] { (86_400, "weekly_all"), (1_209_599, "weekly_all"), (1_209_600, "monthly") })
            Assert.Equal([kind], Codex(Primary(Window(1, seconds))).Limits.Select(l => l.Kind));

        foreach (var seconds in new int?[] { null, 0 })
        {
            var snapshot = Codex(Both(Window(11, seconds), Window(22, seconds)));
            Assert.Equal(["session", "weekly_all"], snapshot.Limits.Select(l => l.Kind));
            Assert.Equal([11, 22], snapshot.Limits.Select(l => l.Percent));
        }

        var doubled = Codex($$"""{"additional_rate_limits":[{{Extra("Image Studio", 30)}},{{Extra("Image Studio", 70)}}]}""");
        Assert.Equal(["Week · Image Studio"], doubled.Limits.Select(l => l.Label));
        Assert.Equal([70], doubled.Limits.Select(l => l.Percent));
        Assert.Null(doubled.BlockingPercent);
    }

    [Fact]
    public Task LR02MenuBarShowsThePlansWindow() => OneThread.Run(async () =>
    {
        const string cap = """
            "spend_control":{"individual_limit":{"used_percent":40}}
            """;
        var claude = new UsageSnapshot([new LimitInfo("weekly_all", 55)], null, Now);
        var monthly = Codex(Primary(Window(100, 2_592_000)));
        var mixed = Codex($$"""
            {"rate_limit":{"primary_window":{{Window(37, 604_800)}} },
             "additional_rate_limits":[{{Extra("A", 90)}},{{Extra("B", 100)}}],{{cap}} }
            """);
        var workspace = Codex("{" + cap + "}");

        async Task<(int? Number, IEnumerable<int> Marks, bool Blocked)> Read(Provider provider, UsageSnapshot snapshot, LimitSource source)
        {
            await using var test = new LimitStore(Now);
            var account = test.Local(provider);
            test.ClaudeReply = snapshot;
            test.OpenAIReply = (_, _) => Task.FromResult(snapshot);
            var store = test.Store;
            await store.SetAccounts([account], []);
            var settings = store.Settings;
            store.Settings = settings with { Look = settings.Look with { NumberSource = source, MarkSource = source, MarkScope = MarkScope.All } };
            await store.Refresh(force: true);
            var model = test.Tray();
            return (model.Number, model.Marks.Select(m => m.Percent), store.IsBlocked(account.Id));
        }

        foreach (var source in new[] { LimitSource.Session, LimitSource.Week, LimitSource.All })
        {
            var m = await Read(Provider.Codex, monthly, source);
            Assert.Equal(100, m.Number);
            Assert.Equal([100], m.Marks);
            Assert.True(m.Blocked);

            var x = await Read(Provider.Codex, mixed, source);
            var expected = source == LimitSource.All ? 100 : 37;
            Assert.Equal(expected, x.Number);
            Assert.Equal([expected], x.Marks);
            Assert.False(x.Blocked);

            var w = await Read(Provider.Codex, workspace, source);
            Assert.Equal(40, w.Number);
            Assert.Equal([40], w.Marks);
            Assert.False(w.Blocked);
        }
        var c = await Read(Provider.Claude, claude, LimitSource.Session);
        Assert.Null(c.Number);
        Assert.Empty(c.Marks);
    });

    [Fact]
    public void LR03NewLimitsAlertByTheUsersThresholdsOnly()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home().UserHome;
        Account AccountFor(Provider provider, string name) =>
            new() { Provider = provider, Name = name, Kind = new AccountKind.Local(Path.Combine(home, name)) };
        var openAI = AccountFor(Provider.Codex, "openai");
        var google = AccountFor(Provider.Gemini, "google");
        var engine = new AlertEngine { Thresholds = new AlertThresholds(85, 97) };

        Alert[] Evaluate(int percent, long reset)
        {
            var codex = Codex($$"""
                {"rate_limit":{"primary_window":{{Window(percent, 2_592_000, reset)}} },
                 "additional_rate_limits":[{"limit_name":"X","rate_limit":{"primary_window":{{Window(percent, 18_000, reset)}},
                   "secondary_window":{{Window(percent, 2_592_000, reset)}} } }],
                 "spend_control":{"individual_limit":{"used_percent":{{percent}},"reset_at":{{reset}} } } }
                """);
            var at = DateTimeOffset.FromUnixTimeSeconds(reset).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);
            var remaining = (100 - percent) / 100d;
            var gemini = Google(FormattableString.Invariant($$"""{"window":"monthly","remaining_fraction":{{remaining}},"reset_time":"{{at}}"}"""));
            return [.. engine.Evaluate(openAI, new AccountState.Ok(codex), Now), .. engine.Evaluate(google, new AccountState.Ok(gemini), Now)];
        }

        string[] titles = ["openai — Month", "openai — Session · X", "openai — Month · X", "openai — Workspace Limit", "google — Month"];
        var later = Month + 30 * 86_400;
        Assert.Empty(Evaluate(80, Month));
        var warned = Evaluate(86, Month);
        Assert.Equal(titles, warned.Select(a => a.Title));
        Assert.Equal(Enumerable.Repeat(AlertLevel.Warning, 5), warned.Select(a => a.Level));
        Assert.Empty(Evaluate(86, Month));
        var again = Evaluate(86, later);
        Assert.Equal(titles, again.Select(a => a.Title));
        Assert.Equal(Enumerable.Repeat(AlertLevel.Warning, 5), again.Select(a => a.Level));
        var critical = Evaluate(98, later);
        Assert.Equal(titles, critical.Select(a => a.Title));
        Assert.Equal(Enumerable.Repeat(AlertLevel.Critical, 5), critical.Select(a => a.Level));

        var flows = warned.Select(a => Ntfy.Flow(a.Key)).ToHashSet();
        Assert.True(flows.SetEquals(["monthly-limit", "session-model-limit", "monthly-model-limit", "workspace-limit"]));
        var claude = new UsageSnapshot([new LimitInfo("weekly_all", 80, Severity.Warning)], null, Now);
        var graded = engine.Evaluate(AccountFor(Provider.Claude, "claude"), new AccountState.Ok(claude), Now);
        Assert.Equal([AlertLevel.Warning], graded.Select(a => a.Level));
    }

    [Fact(Skip = "The stand-in executable is a POSIX script.", SkipWhen = nameof(GeminiToolFixture.IsWindows), SkipType = typeof(GeminiToolFixture))]
    public async Task LR04ToolGetsFixedEnvironmentAndOnlyAFinishedRunCounts()
    {
        using var tool = new GeminiToolFixture();
        const string key = "GEMINI_API_KEY";
        const string sentinel = "QA_SENTINEL_LR04";
        var previousKey = Environment.GetEnvironmentVariable(key);
        var previousSentinel = Environment.GetEnvironmentVariable(sentinel);
        Environment.SetEnvironmentVariable(key, "qa-fake-key");
        Environment.SetEnvironmentVariable(sentinel, "qa-fake");
        try
        {
            async Task<GeminiResult> Run(string script, bool hangs = false)
            {
                var (result, names, folder, pid) = await tool.Record(script, hangs);
                Assert.NotEmpty(names);
                Assert.False(string.IsNullOrEmpty(folder));
                Assert.True(pid > 0);
                string[] required = ["USERPROFILE", "HOMEDRIVE", "HOMEPATH", "USERNAME", "APPDATA", "LOCALAPPDATA", "ProgramData", "TEMP", "TMP", "PATH", "AGY_CLI_DISABLE_AUTO_UPDATE"];
                string[] optional = ["SystemRoot", "SystemDrive", "ComSpec", "PATHEXT", "PWD", "OLDPWD", "SHLVL", "_", "__CF_USER_TEXT_ENCODING"];
                Assert.Empty(required.Except(names, StringComparer.Ordinal));
                Assert.Empty(names.Except(required, StringComparer.Ordinal).Except(optional, StringComparer.Ordinal));
                Assert.False(Directory.Exists(folder));
                Assert.False(File.Exists(folder));
                Assert.Throws<ArgumentException>(() => Process.GetProcessById(pid));
                return result;
            }

            var ok = await Run(GeminiToolFixture.Good + "\necho 'sign in to sync' >&2");
            var snapshot = ok.Snapshot;
            Assert.NotNull(snapshot);
            Assert.Equal([50], snapshot.Limits.Select(l => l.Percent));
            foreach (var words in new[] { "You are not logged in.", "SIGN IN required" })
                Assert.Equal(GeminiFault.SignedOut, (await Run($"echo '{words}' >&2\nexit 1")).Fault);
            var hung = await Run(GeminiToolFixture.Good + "\n" + """
                : > "$USERPROFILE/ready"
                while :; do /bin/sleep 0.1; done
                """, hangs: true);
            Assert.Equal(GeminiFault.TimedOut, hung.Fault);
        }
        finally
        {
            Environment.SetEnvironmentVariable(key, previousKey);
            Environment.SetEnvironmentVariable(sentinel, previousSentinel);
        }
    }

    [Fact]
    public Task LR05GeminiStateIsItsOwnWhileSlowFailedOrSignedOut() => OneThread.Run(async () =>
    {
        await using var test = new LimitStore(Now, readLogins: true);
        const string answer = """
            {"rate_limit":{"primary_window":{"used_percent":21,"limit_window_seconds":18000},"secondary_window":{"used_percent":34,"limit_window_seconds":604800}}}
            """;
        using var http = new Http(new ClientHandler(_ => ClientHandler.Reply(200, answer)));
        var endpoints = Endpoints.Test(test.Home, new Uri("http://127.0.0.1:9090/"));
        test.OpenAIReply = new CodexUsageClient(http, endpoints, test.Clock).Fetch;

        var openAI = test.Local(Provider.Codex, "qa-ok");
        var gemini = test.Profiles.GeminiAccount();
        Directory.CreateDirectory(openAI.LocalPath!);
        var login = Path.Combine(openAI.LocalPath!, CodexAuthFile.FileName);
        File.WriteAllText(login, """{"tokens":{"access_token":"qa-fake-access","account_id":"qa-ok"}}""");
        File.SetLastWriteTimeUtc(login, Now.AddMinutes(-1).UtcDateTime);
        var store = test.Store;
        await store.SetAccounts([openAI, gemini], []);
        var stop = TestContext.Current.CancellationToken;

        void ReplyWith(int percent) => test.GeminiReply = () =>
            Task.FromResult<GeminiResult>(Google(FormattableString.Invariant($$"""{"window":"5h","remaining_fraction":{{(100 - percent) / 100d}}}""")));
        IEnumerable<int> Percents(Account account) => Assert.IsType<AccountState.Ok>(store.States[account.Id]).Snapshot.Limits.Select(l => l.Percent);

        ReplyWith(25);
        await store.Refresh(force: true).WaitAsync(Wait, stop);
        await LimitStore.Until(() => store.States[gemini.Id] is AccountState.Ok);
        Assert.Equal([21, 34], Percents(openAI));
        Assert.Equal([25], Percents(gemini));

        var slow = new TaskCompletionSource<GeminiResult>(TaskCreationOptions.RunContinuationsAsynchronously);
        test.GeminiReply = () => slow.Task;
        var start = Stopwatch.StartNew();
        await store.Refresh(force: true).WaitAsync(Wait, stop);
        Assert.True(start.Elapsed < TimeSpan.FromSeconds(1), "The poll waited for Google's tool.");
        Assert.Equal([25], Percents(gemini));
        Assert.Equal([21, 34], Percents(openAI));
        slow.SetResult(GeminiFault.TimedOut);
        await LimitStore.Until(() => store.States[gemini.Id] is not AccountState.Ok);
        var stale = Assert.IsType<AccountState.Stale>(store.States[gemini.Id]);
        Assert.Equal([25], stale.Snapshot.Limits.Select(l => l.Percent));
        Assert.Equal(Gemini.Message(GeminiFault.TimedOut), stale.Error);
        Assert.Equal([21, 34], Percents(openAI));

        test.GeminiReply = () => Task.FromResult<GeminiResult>(GeminiFault.SignedOut);
        await store.Refresh(force: true).WaitAsync(Wait, stop);
        await LimitStore.Until(() => store.States[gemini.Id] is not AccountState.Stale);
        Assert.Equal(new AccountState.NotLoggedIn(), store.States[gemini.Id]);
        Assert.Equal([openAI.Id], test.Tray().Marks.Select(m => m.Id));
        Assert.Equal([21, 34], Percents(openAI));

        ReplyWith(30);
        await store.Refresh(force: true).WaitAsync(Wait, stop);
        await LimitStore.Until(() => store.States[gemini.Id] is AccountState.Ok);
        Assert.Equal([30], Percents(gemini));
        Assert.Equal([21, 34], Percents(openAI));
    });

    [Fact]
    public void LR06SessionAndWeekAccountSurvivesTheUpdate()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        const string claudeId = "11111111-1111-1111-1111-111111111111";
        const string codexId = "22222222-2222-2222-2222-222222222222";
        Directory.CreateDirectory(home.Data);
        var claudePath = JsonSerializer.Serialize(Path.Combine(home.UserHome, ".claude"));
        var codexPath = JsonSerializer.Serialize(Path.Combine(home.UserHome, ".codex"));
        File.WriteAllText(home.File("state.json"), $$"""
            {"AgentsMonitor.accounts":[
              {"id":"{{claudeId}}","name":"me@example.com","kind":{"local":{"configDirPath":{{claudePath}} } },"desktopAlerts":true,"ntfyEnabled":false,"placement":"menuBar","showInMenuBar":true,"provider":"claude"},
              {"id":"{{codexId}}","name":"codex@example.com","kind":{"local":{"configDirPath":{{codexPath}} } },"desktopAlerts":true,"ntfyEnabled":false,"placement":"popover","showInMenuBar":false,"provider":"codex"}]}
            """);

        const long t = Epoch - 600;
        const long session = Epoch + 3 * 3600;
        var line = $$"""
            {"t":{{t}},"id":"{{codexId}}","p":{"Session":86,"Week":87,"Code Review":10},"r":{"Session":{{session}},"Week":{{Week}},"Code Review":{{Week}} } }
            """;
        var memory = JsonNode.Parse($$"""
            {"{{codexId}}|session|":{"level":1,"window":{{session - SwiftEpoch}} },"{{codexId}}|weekly_all|":{"level":1,"window":{{Week - SwiftEpoch}} } }
            """);

        var accounts = new StateFile(home).Load().Accounts;
        Assert.NotNull(accounts);
        Assert.Equal([claudeId, codexId], accounts.Select(a => Json.Id(a.Id)));
        Assert.Equal([Provider.Claude, Provider.Codex], accounts.Select(a => a.Provider));
        Assert.False(File.Exists(home.File("state.json.unreadable")));

        var history = home.File("history.jsonl");
        File.WriteAllText(history, line + "\n");
        var sample = Assert.Single(new UsageHistory(history).Load(DateTimeOffset.MinValue));
        var seeded = AppStore.LastKnownSnapshot(sample, Now);
        Assert.NotNull(seeded);
        var today = Codex($$"""
            {"rate_limit":{"primary_window":{{Window(86, 18_000, session)}},"secondary_window":{{Window(87, 604_800, Week)}} },
             "code_review_rate_limit":{{Window(10, reset: Week)}} }
            """);
        var engine = new AlertEngine { Thresholds = new AlertThresholds(80, 95) };
        engine.RestoreMemory(memory);
        var alerts = engine.Evaluate(accounts[1], new AccountState.Ok(today), Now);
        Assert.Equal(["Session", "Week", "Code Review"], seeded.Limits.Select(l => l.Label));
        Assert.Equal(["Session", "Week", "Code Review"], today.Limits.Select(l => l.Label));
        Assert.Equal(seeded.Limits.Select(l => l.Id), today.Limits.Select(l => l.Id));
        Assert.Empty(alerts);
    }

    [Fact]
    public void LR07NoSecondAlertForAWeeklyOrMonthlyOnlyPlan()
    {
        using var dirs = new TestDirs();
        var account = new Account { Name = "qa", Provider = Provider.Codex, Kind = new AccountKind.Local(Path.Combine(dirs.Home().UserHome, "qa")) };
        IEnumerable<AlertLevel> After(long storedReset, int percent, int seconds, long reset)
        {
            var engine = new AlertEngine { Thresholds = new AlertThresholds(80, 95) };
            var memory = JsonNode.Parse($$"""{"{{Json.Id(account.Id)}}|session|":{"level":1,"window":{{storedReset - SwiftEpoch}} } }""");
            engine.RestoreMemory(memory);
            var snapshot = Codex(Primary(Window(percent, seconds, reset)));
            return engine.Evaluate(account, new AccountState.Ok(snapshot), Now).Select(a => a.Level);
        }

        Assert.Empty(After(Week, 85, 604_800, Week));
        Assert.Empty(After(Month, 85, 2_592_000, Month));
        Assert.Equal([AlertLevel.Warning], After(Week, 85, 604_800, Week + 7 * 86_400));
        Assert.Equal([AlertLevel.Critical], After(Week, 98, 604_800, Week));
        Assert.Equal([AlertLevel.Warning], After(Epoch + 3 * 3600, 85, 604_800, Week));
    }

    [Fact]
    public Task LR08WeeklyWindowSavedAsSessionReadsAsTheWeek() => OneThread.Run(async () =>
    {
        await using var test = new LimitStore(Now);
        var weekly = Guid.NewGuid();
        var five = Guid.NewGuid();
        const long t = Epoch - 600;
        var path = test.Home.File("history.jsonl");
        Directory.CreateDirectory(test.Home.Data);
        File.WriteAllText(path, Header(weekly, t, 37, t + 3 * 86_400) + "\n" + Header(five, t, 44, t + 4 * 3600) + "\n");

        var store = test.Store;
        await store.Start();
        store.StopPolling();
        UsageSnapshot Read(Guid id)
        {
            var sample = Assert.Single(store.History[id]);
            var snapshot = AppStore.LastKnownSnapshot(sample, Now);
            Assert.NotNull(snapshot);
            return snapshot;
        }

        var w = Read(weekly);
        var s = Read(five);
        Assert.Equal(["Week"], w.Limits.Select(l => l.Label));
        Assert.Equal([7 * 86_400d], w.Limits.Select(l => l.WindowLength.TotalSeconds));
        Assert.Equal([37], store.Points(weekly, "Week").Select(p => p.Percent));
        Assert.Equal(["Session"], s.Limits.Select(l => l.Label));
        Assert.Equal([44], store.Points(five, "Session").Select(p => p.Percent));

        const long reset = t + 20 * 86_400;
        File.WriteAllText(path, Header(weekly, t, 10, reset) + "\n" + Header(weekly, reset - 3600, 90, reset) + "\n");
        Assert.Collection(new UsageHistory(path).Load(DateTimeOffset.MinValue),
            first => Assert.Equal(new KeyValuePair<string, int>("Month", 10), Assert.Single(first.Percents)),
            last => Assert.Equal(new KeyValuePair<string, int>("Month", 90), Assert.Single(last.Percents)));

        static string Header(Guid id, long date, int percent, long reset) =>
            $$"""{"t":{{date}},"id":"{{Json.Id(id)}}","p":{"Session":{{percent}} },"r":{"Session":{{reset}} } }""";
    });

    [Fact]
    public void LR10UnknownWindowNameKeepsTheModelGroup()
    {
        static string Group(string name, double left) =>
            FormattableString.Invariant($$"""{"name":"{{name}}","buckets":[{"window":"FORTNIGHT","name":"Sprint limit","remaining_fraction":{{left}}}]}""");
        var answer = $$"""{"groups":[{{Group("Gemini Models", 0.5)}},{{Group("Claude and GPT models", 0.2)}}]}""";
        var snapshot = Gemini.Decode(Encoding.UTF8.GetBytes(answer), Now);
        var sample = UsageSample.From(Guid.NewGuid(), snapshot, Now);

        Assert.Equal([50, 80], snapshot.Limits.Select(l => l.Percent));
        Assert.Equal(2, snapshot.Limits.Select(l => l.Label).ToHashSet().Count);
        Assert.Contains("Claude and GPT", snapshot.Limits.Last().Label);
        Assert.Equal([50, 80], sample.Percents.Values.Order());
        var restored = AppStore.LastKnownSnapshot(sample, Now);
        Assert.NotNull(restored);
        Assert.True(snapshot.Limits.Select(l => l.Label).ToHashSet().SetEquals(restored.Limits.Select(l => l.Label)));
    }
}
