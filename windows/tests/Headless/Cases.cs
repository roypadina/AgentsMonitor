using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;
using AgentsMonitor.StandIn;
using static AgentsMonitor.Headless.Rig;

namespace AgentsMonitor.Headless;

internal static partial class Cases
{
    public static readonly (string Name, Func<Rig, Task<string>> Run)[] All =
    [
        ("poll of all providers", AllProviders),
        ("401, then a new token in the file", NewTokenAfter401),
        ("401 with the same token", SameTokenAfter401),
        ("own login renewed", OwnLoginRenewed),
        ("429 ladder, own login", Throttled),
        ("429 through the shared cache", ThrottledShared),
        ("500, time-out, broken and half JSON", BadAnswers),
        ("redirect not followed", Redirects),
        ("account removed, signed in again or converted while asked", AccountChanged),
        ("OpenRouter keys replaced while asked", OpenRouterReplaced),
        ("Admin key replaced while asked", AdminReplaced),
        ("two users of the shared cache at once", TwoCacheUsers),
        ("clock forward and back 3 hours", ClockJumps),
        ("stop in the middle of a poll", StopMidPoll),
        ("stop in the middle of a renewal", StopMidRenewal),
        ("start again with the same files", StartAgain),
        ("Gemini's 10 and 2 minutes", GeminiHolds),
        ("Anthropic's 15 minutes", AnthropicHold),
        ("30 days of history shown, 90 kept", HistoryAges),
        ("state.json damaged at start", DamagedState),
        ("a simulated day", Day),
    ];

    // Answers

    private const string Codex = """{"plan_type":"plus","rate_limit":{"primary_window":{"used_percent":37,"limit_window_seconds":18000,"reset_after_seconds":3600}}}""";
    private const string Credits = """{"data":{"total_credits":100,"total_usage":40}}""";

    private static string Keys(string hash, string name) =>
        $$"""{"data":[{"hash":"{{hash}}","label":"made-up","name":"{{name}}","usage":12,"usage_daily":2}]}""";

    private static void Spend(Rig rig, string token, string keyName)
    {
        var day = Iso(new DateTimeOffset(rig.Now.UtcDateTime.Date, TimeSpan.Zero).AddDays(-3));
        rig.Server.Json($"anthropic/analytics/cost#{token}",
            $$"""{"data":[{"starting_at":"{{day}}","group":{"api_key_id":"k1"},"cost":{"amount":"1234"} }],"has_more":false,"data_refreshed_at":"{{Iso(rig.Now)}}"}""");
        rig.Server.Json($"anthropic/usage_report/messages#{token}", """{"data":[],"has_more":false}""");
        rig.Server.Json($"anthropic/api_keys#{token}", $$"""{"data":[{"id":"k1","name":"{{keyName}}","status":"active"}],"has_more":false}""");
    }

    private static string Admin(Rig rig, string name)
    {
        var key = $"sk-ant-admin-FAKE-{name}";
        rig.Server.Token(key, name);
        Spend(rig, name, name + " key");
        return key;
    }

    private static string Management(Rig rig, string name)
    {
        var key = $"FAKE-openrouter-{name}";
        rig.Server.Token(key, name);
        rig.Server.Json($"openrouter/keys#{name}", Keys("hash-" + name, name + " key"));
        rig.Server.Json("openrouter/credits", Credits);
        return key;
    }

    private static T State<T>(App app, Account account) where T : AccountState
    {
        var state = app.Store.States.GetValueOrDefault(account.Id);
        Check(state is T, $"state of {account.Name}: expected {typeof(T).Name}, got {state}");
        return (T)state!;
    }

    private static int Session(App app, Account account) => app.Store.States[account.Id] switch
    {
        AccountState.Ok ok => ok.Snapshot.Limits.First(l => l.Kind == "session").Percent,
        var other => throw new Failed($"no numbers: {other}"),
    };

    /// <summary>One Claude profile with a live login, its usage at `percent`.</summary>
    private static void Work(Rig rig, int percent = 30)
    {
        rig.SignIn(".claude", "FAKE-work-1", "work-1");
        rig.Server.Json("claude/usage", rig.Usage(percent));
    }

    // Cases

    private static async Task<string> AllProviders(Rig rig)
    {
        MadeUpHome.Scene(Path.GetDirectoryName(rig.Home.UserHome)!, "main", rig.Server, rig.Now);
        rig.Server.Json("claude/usage#claude-3", "{}");
        rig.Server.Script("claude/usage#claude-3", new Step { Status = 500 });
        InstallAgy(rig, Gemini(0.5));
        var app = await rig.Started();
        var store = app.Store;
        Same(5, store.Accounts.Count, "accounts found (4 Claude, 1 OpenAI)");

        var router = Management(rig, "or-1");
        rig.Server.Token("FAKE-openrouter-pasted", "pasted");
        rig.Server.Json("openrouter/key", """{"data":{"label":"made-up","name":"pasted key","usage":3,"usage_daily":1}}""");
        var admin = Admin(rig, "admin-1");
        await rig.Done(store.ConnectManagementKey(router));
        await rig.Done(store.AddPastedKey("FAKE-openrouter-pasted", "Personal"));
        await rig.Done(store.ConnectAnthropicAdminKey(admin));
        // Last: the clock steps above would run past the 30 seconds Google's tool gets.
        await rig.Done(store.SetAccounts([.. store.Accounts, app.Profiles.GeminiAccount()], []));
        await rig.Poll(app);
        await rig.Until(() => store.Accounts.All(a => store.States[a.Id] is not AccountState.Idle), "every account checked", tick: false);

        foreach (var account in store.Accounts)
        {
            if (account.LocalPath!.EndsWith(".claude-3", StringComparison.Ordinal)) State<AccountState.Failed>(app, account);
            else State<AccountState.Ok>(app, account);
        }
        foreach (var label in new[] { "claude", "claude-2", "claude-4" })
            Check(rig.Server.To("claude/usage").Any(r => r.Token == label), $"the token of {label} was not used");
        Check(rig.Server.To("codex/usage").All(r => r.Token == "codex"), "OpenAI got another token");
        Check(store.OpenRouterState is OpenRouterState.Ok, $"OpenRouter: {store.OpenRouterState}");
        Same(2, store.OpenRouterSnapshot!.Keys.Count, "OpenRouter keys");
        Same(60.0, store.OpenRouterSnapshot.Balance!.Usd, "OpenRouter balance");
        Check(store.AnthropicSpend is AnthropicSpendState.Ok { Snapshot.Keys: [{ Name: "admin-1 key", ActualUsd: > 0 }] }, $"Anthropic spend: {store.AnthropicSpend}");
        Check(rig.Server.Requests.All(r => r.Token != "unknown"), "a token the server does not know was sent");
        Check(app.Alerts.Count > 0, "the scene's full limits alerted nothing");
        return $"{store.Accounts.Count} accounts, {app.Alerts.Count} alerts";
    }

    private static async Task<string> NewTokenAfter401(Rig rig)
    {
        Work(rig);
        var good = rig.Usage(30);
        rig.Server.Token("FAKE-work-2", "work-2");
        rig.Server.Script("claude/usage",
            new Step { Status = 401, Before = () => MadeUpHome.Claude(rig.Folder(".claude"), "FAKE-work-2", "work@example.com", rig.Now.AddDays(30)) },
            new Step { Body = good });
        var app = await rig.Started();
        State<AccountState.Ok>(app, app.Store.Accounts[0]);
        Same("work-1,work-2", string.Join(',', rig.Server.To("claude/usage").Select(r => r.Token)), "tokens asked with");
        return "";
    }

    private static async Task<string> SameTokenAfter401(Rig rig)
    {
        Work(rig);
        rig.Server.Script("claude/usage", new Step { Status = 401 });
        var app = await rig.Started();
        State<AccountState.NeedsReauth>(app, app.Store.Accounts[0]);
        Same(1, rig.Server.To("claude/usage").Count, "requests");
        return "";
    }

    private static async Task<string> OwnLoginRenewed(Rig rig)
    {
        foreach (var name in new[] { "access-1", "access-2", "access-3", "refresh-1", "refresh-2", "refresh-3" }) rig.Server.Token("FAKE-" + name, name);
        string Renewed(int n) => $$"""{"access_token":"FAKE-access-{{n}}","refresh_token":"FAKE-refresh-{{n}}","expires_in":3600}""";
        rig.Server.Json("claude/usage", rig.Usage(30));
        rig.Server.Script("claude/token", new Step { Status = 500 }, new Step { Body = Renewed(2) });
        var app = rig.NewApp();
        var account = await rig.Own(app, "FAKE-access-1", "FAKE-refresh-1", rig.Now.AddHours(-1));
        Directory.CreateDirectory(rig.Home.Data);
        await rig.Started(app);

        // The sign-in is found by nobody: an own login is added by hand. The renewal's 500 comes first.
        await rig.Done(app.Store.SetAccounts([account], []));
        await rig.Poll(app);
        State<AccountState.Failed>(app, account);
        await rig.Poll(app);
        State<AccountState.Ok>(app, account);
        Same("FAKE-refresh-2", rig.Saved(account, "refreshToken"), "saved refresh token");
        Same("access-2", rig.Server.To("claude/usage")[^1].Token, "usage asked with");

        // A disk that takes nothing: no renewal is tried, so the refresh token is not used up.
        rig.Server.Json("claude/token", Renewed(3));
        rig.Secrets.FailWrites = true;
        await rig.Poll(app, TimeSpan.FromHours(2));
        Same("Can't read the saved login", State<AccountState.Stale>(app, account).Error, "words while nothing can be written");
        Same(2, rig.Server.To("claude/token").Count, "renewals while nothing can be written");
        rig.Secrets.FailWrites = false;

        // The renewed login cannot be saved: it is used from memory and written when it can be.
        rig.Secrets.Refuses = "FAKE-access-3";
        await rig.Poll(app);
        State<AccountState.Ok>(app, account);
        await rig.Poll(app);
        Same("access-3", rig.Server.To("claude/usage")[^1].Token, "usage asked with, while unsaved");
        Same("FAKE-refresh-2", rig.Saved(account, "refreshToken"), "saved while it cannot be written");
        rig.Secrets.Refuses = null;
        await rig.Done(app.Quit());
        Same("FAKE-refresh-3", rig.Saved(account, "refreshToken"), "saved at quit");

        var again = await rig.Started();
        await rig.Poll(again, TimeSpan.FromHours(2));
        State<AccountState.Ok>(again, account);
        Same("refresh-1,refresh-1,refresh-2,refresh-3", string.Join(',', rig.Server.To("claude/token").Select(r => r.Token)),
            "refresh tokens sent (the first one twice: its first answer was a 500)");
        return "";
    }

    private static async Task<string> Throttled(Rig rig)
    {
        rig.Server.Token("FAKE-access", "access");
        var app = rig.NewApp();
        var account = await rig.Own(app, "FAKE-access", "FAKE-refresh", rig.Now.AddDays(30));
        await rig.Started(app);
        foreach (var headers in new Dictionary<string, string>[] { new() { ["Retry-After"] = "5" }, [] })
        {
            rig.Server.Script("claude/usage", new Step { Status = 429, Headers = headers });
            rig.Server.Forget();
            if (headers.Count > 0) await rig.Done(app.Store.SetAccounts([account], []));
            foreach (var minutes in new[] { 3, 6, 12, 15, 15 })
            {
                // Not ticking: the wait counts from the moment the answer came.
                var asked = rig.Server.To("claude/usage").Count;
                await rig.Done(app.Store.Refresh(force: true), tick: false);
                Same(asked + 1, rig.Server.To("claude/usage").Count, $"a request when the step of {minutes} min begins");
                Check(app.Store.States[account.Id] is AccountState.RateLimited or AccountState.Stale { Error: ['U', 's', 'a', 'g', 'e', ..] },
                    $"state: {app.Store.States[account.Id]}");
                rig.Clock.Advance(TimeSpan.FromMinutes(minutes) - TimeSpan.FromSeconds(1));
                await rig.Done(app.Store.Refresh(force: true), tick: false);
                Same(asked + 1, rig.Server.To("claude/usage").Count, $"requests one second before the {minutes} min are over");
                rig.Clock.Advance(TimeSpan.FromSeconds(1));
            }
            Same(5, rig.Server.To("claude/usage").Count, "requests");
            // A good answer resets the ladder for the next round.
            rig.Server.Json("claude/usage", rig.Usage(30));
            await rig.Done(app.Store.Refresh(force: true), tick: false);
            State<AccountState.Ok>(app, account);
        }
        return "Retry-After does not move an own login's ladder, as Swift";
    }

    private static async Task<string> ThrottledShared(Rig rig)
    {
        foreach (var (header, seconds) in new (string?, int)[] { ("600", 600), (null, 900) })
        {
            var folder = $".claude-{seconds}";
            rig.SignIn(folder, $"FAKE-{seconds}", $"t{seconds}", $"w{seconds}@example.com");
            var path = $"claude/usage#t{seconds}";
            rig.Server.Script(path, new Step { Status = 429, Headers = header is null ? [] : new() { ["Retry-After"] = header } });
        }
        var app = await rig.Started();
        Same(2, app.Store.Accounts.Count, "accounts");
        var start = rig.Now;
        var asked = new Dictionary<string, List<int>> { ["t600"] = [], ["t900"] = [] };
        var before = 0;
        for (var minute = 0; minute <= 24; minute++)
        {
            if (minute > 0) await rig.Poll(app, start.AddMinutes(minute) - rig.Now);
            var all = rig.Server.To("claude/usage");
            foreach (var request in all.Skip(before)) asked[request.Token].Add(minute);
            before = all.Count;
        }
        foreach (var account in app.Store.Accounts) State<AccountState.RateLimited>(app, account);
        // The store's steps are 3, 6, 12 and 15 minutes; the folder's cache holds the server's word on top of it.
        Check(asked["t600"].Count == 2 && asked["t600"][1] >= 10, "Retry-After 600: asked in minutes " + string.Join(',', asked["t600"]));
        Check(asked["t900"].Count == 2 && asked["t900"][1] >= 15, "no Retry-After: asked in minutes " + string.Join(',', asked["t900"]));
        return $"asked in minutes {string.Join(',', asked["t600"])} and {string.Join(',', asked["t900"])}";
    }

    private static async Task<string> BadAnswers(Rig rig)
    {
        Work(rig);
        var good = rig.Usage(30);
        var app = await rig.Started();
        var account = app.Store.Accounts[0];
        var said = new List<string>();
        foreach (var (step, words) in new (Step, string)[]
        {
            (new Step { Status = 500 }, "Anthropic's servers are having problems"),
            (new Step { Body = good, DelayMs = 11_000 }, "Can't reach Anthropic: timed out"),
            (new Step { Body = "<html>sign in to the hotel</html>" }, "Anthropic sent usage data this version can't read"),
            (new Step { Body = good[..(good.Length / 2)] }, "Anthropic sent usage data this version can't read"),
            (new Step { Body = good, Cut = good.Length / 2 }, "Can't reach Anthropic: connection lost"),
        })
        {
            rig.Server.Script("claude/usage", step);
            rig.Clock.Advance(TimeSpan.FromSeconds(181));
            // Not ticking: the time-out is the real 10 seconds.
            await app.Store.Refresh(force: true).WaitAsync(TimeSpan.FromSeconds(20));
            var stale = State<AccountState.Stale>(app, account);
            Same(words, stale.Error, "words");
            Same(30, stale.Snapshot.WorstPercent, "kept number");
        }
        rig.Server.Json("claude/usage", rig.Usage(40));
        await rig.Poll(app);
        Same(40, Session(app, account), "after it is well again");
        return "";
    }

    private static async Task<string> Redirects(Rig rig)
    {
        Work(rig);
        rig.SignIn(".codex-none", "FAKE-unused", "unused");
        MadeUpHome.Codex(rig.Folder(".codex"), "FAKE-codex", "client@example.com");
        rig.Server.Token("FAKE-codex", "codex");
        var away = new Step { Status = 307, Headers = new() { ["Location"] = rig.Server.Url + "elsewhere" } };
        foreach (var path in new[] { "claude/usage", "codex/usage", "claude/token", "openrouter/credits", "anthropic/analytics/cost", "" })
            rig.Server.Script(path, away);
        var app = rig.NewApp();
        var own = await rig.Own(app, "FAKE-access", "FAKE-refresh", rig.Now.AddHours(-1));
        await rig.Started(app);
        await rig.Done(app.Store.SetAccounts([.. app.Store.Accounts, own with { NtfyEnabled = true }], []));
        app.Store.Settings = app.Store.Settings with { NtfyServer = rig.Server.Url.AbsoluteUri, NtfyDefaultTopic = "made-up-topic" };
        await rig.Poll(app);
        foreach (var account in app.Store.Accounts) State<AccountState.Failed>(app, account);
        foreach (var (connect, name) in new (Func<Task>, string)[]
        {
            (() => app.Store.ConnectManagementKey("FAKE-openrouter"), "OpenRouter"),
            (() => app.Store.ConnectAnthropicAdminKey("sk-ant-admin-FAKE"), "Anthropic"),
        })
        {
            try { await rig.Done(connect()); throw new Failed($"{name} took a redirect for an answer"); }
            catch (Exception e) when (e is OpenRouterSetupError or AnthropicSetupError) { }
        }
        Check(rig.Server.To("claude/token").Count > 0, "no renewal was tried");
        using var ntfy = new NtfySender(rig.Secrets, rig.Clock);
        var posts = rig.Server.To("").Count;
        await rig.Done(ntfy.Send(new(own.Id, own.Name, "test", "Usage", "Made-up alert.", AlertLevel.Warning), rig.Server.Url.AbsoluteUri, "made-up-topic"));
        Same(posts + 1, rig.Server.To("").Count, "alerts posted to the redirecting address");
        Same(0, rig.Server.To("elsewhere").Count, "requests to the redirect's address");
        Same("FAKE-refresh", rig.Saved(own, "refreshToken"), "saved refresh token");
        return "";
    }

    private static async Task<string> AccountChanged(Rig rig)
    {
        rig.Server.Token("FAKE-access", "access");
        rig.SignIn(".claude-other", "FAKE-work-1", "work-1");
        rig.Server.Json("claude/usage", rig.Usage(30));
        var app = rig.NewApp();
        var account = await rig.Own(app, "FAKE-access", "FAKE-refresh", rig.Now.AddDays(30));
        await rig.Started(app);
        var shown99 = false;
        app.Store.Changed += () => shown99 |= app.Store.States.GetValueOrDefault(account.Id) is AccountState.Ok { Snapshot.WorstPercent: 99 };
        foreach (var (name, list, changed, asks) in new (string, Account[], Guid[], int)[]
        {
            ("signed in again", [account], [account.Id], 2),
            ("converted", [account with { Kind = new AccountKind.Local(rig.Folder(".claude-other")) }], [], 2),
            ("removed", [], [], 1),
        })
        {
            rig.Server.Json("claude/usage", rig.Usage(30));
            await rig.Done(app.Store.SetAccounts([account], [account.Id]));
            var release = new TaskCompletionSource();
            rig.Server.Script("claude/usage", new Step { Body = rig.Usage(99), Hold = release.Task }, new Step { Body = rig.Usage(40) });
            rig.Clock.Advance(TimeSpan.FromSeconds(181));
            rig.Server.Forget();
            var alerts = app.Alerts.Count;
            var poll = app.Store.Refresh(force: true);
            await rig.Until(() => rig.Server.To("claude/usage").Count == 1, name + ": the request");
            await rig.Done(app.Store.SetAccounts(list, changed));
            release.SetResult();
            await rig.Done(poll);
            await rig.Idle(app);
            Same(asks, rig.Server.To("claude/usage").Count, name + ": requests (the new sign-in is asked at once)");
            if (list.Length == 0) Check(!app.Store.States.ContainsKey(account.Id), name + ": still has a state");
            else Same(40, Session(app, account), name + ": number");
            Check(!shown99 && app.Store.History.GetValueOrDefault(account.Id)?.Any(h => h.Percents.Values.Contains(99)) != true, name + ": the old answer is shown");
            Same(alerts, app.Alerts.Count, name + ": alerts");
        }
        return "";
    }

    private static async Task<string> OpenRouterReplaced(Rig rig)
    {
        var first = Management(rig, "or-1");
        var second = Management(rig, "or-2");
        var app = await rig.Started();
        var store = app.Store;
        await rig.Done(store.ConnectManagementKey(first));
        await rig.Idle(app);

        var release = new TaskCompletionSource();
        rig.Server.Script("openrouter/keys#or-1", new Step { Body = Keys("hash-late", "late answer"), Hold = release.Task });
        rig.Server.Forget();
        var poll = store.Refresh(force: true);
        await rig.Until(() => rig.Server.To("openrouter/keys").Count == 1, "the request with the old key");
        var late = false;
        store.Changed += () => late |= store.OpenRouterSnapshot?.Keys.Any(k => k.Id == "hash-late") == true;
        await rig.Done(store.ConnectManagementKey(second));
        release.SetResult();
        await rig.Done(poll);
        await rig.Idle(app);
        Check(!late, "the old key's late listing was shown");
        Same("hash-or-2", string.Join(',', store.OpenRouterKeys.Select(k => k.Id)), "keys");
        Same("hash-or-2", string.Join(',', store.OpenRouterSnapshot!.Keys.Select(k => k.Id)), "numbers");

        // A pasted key removed while it is asked about does not come back.
        rig.Server.Token("FAKE-openrouter-pasted", "pasted");
        rig.Server.Json("openrouter/key", """{"data":{"label":"made-up","name":"pasted key"}}""");
        await rig.Done(store.AddPastedKey("FAKE-openrouter-pasted", null));
        await rig.Idle(app);
        var hold = new TaskCompletionSource();
        rig.Server.Script("openrouter/key", new Step { Body = """{"data":{"label":"made-up"}}""", Hold = hold.Task });
        rig.Server.Forget();
        poll = store.Refresh(force: true);
        await rig.Until(() => rig.Server.To("openrouter/key").Count == 1, "the request for the pasted key");
        var pasted = store.OpenRouterKeys.First(k => k.Source == KeySource.Pasted).Id;
        await rig.Done(store.RemoveKey(pasted));
        hold.SetResult();
        await rig.Done(poll);
        Check(store.OpenRouterKeys.All(k => k.Id != pasted), "the removed key is back");
        await rig.Poll(app);
        Check(store.OpenRouterSnapshot!.Keys.All(k => k.Id != pasted), "the removed key's numbers are back");
        return "";
    }

    private static async Task<string> AdminReplaced(Rig rig)
    {
        var first = Admin(rig, "admin-1");
        var second = Admin(rig, "admin-2");
        var app = await rig.Started();
        var store = app.Store;
        await rig.Done(store.ConnectAnthropicAdminKey(first));

        var release = new TaskCompletionSource();
        rig.Server.Script("anthropic/api_keys#admin-1", new Step { Body = """{"data":[{"id":"k1","name":"late answer","status":"active"}],"has_more":false}""", Hold = release.Task });
        rig.Server.Forget();
        rig.Clock.Advance(TimeSpan.FromMinutes(16));
        var poll = store.Refresh(force: true);
        await rig.Until(() => rig.Server.To("anthropic/api_keys").Count == 1, "the request with the old key");
        await rig.Done(store.ConnectAnthropicAdminKey(second));
        release.SetResult();
        await rig.Done(poll);
        await rig.Idle(app);
        Check(store.AnthropicSpend is AnthropicSpendState.Ok { Snapshot.Keys: [{ Name: "admin-2 key" }] },
            "shown: " + (store.AnthropicSpend is AnthropicSpendState.Ok ok ? ok.Snapshot.Keys.FirstOrDefault()?.Name : store.AnthropicSpend.ToString()));
        return "";
    }

    private static async Task<string> TwoCacheUsers(Rig rig)
    {
        Work(rig);
        var release = new TaskCompletionSource();
        rig.Server.Script("claude/usage", new Step { Body = rig.Usage(30), Hold = release.Task });
        var one = rig.NewApp();
        var two = rig.NewApp();
        var credential = new Credential("FAKE-work-1", Owner: "made-up");
        var first = one.Services.Claude(credential, rig.Folder(".claude"), default);
        await rig.Until(() => rig.Server.To("claude/usage").Count == 1, "the first request", tick: false);
        var second = two.Services.Claude(credential, rig.Folder(".claude"), default);
        for (var i = 0; i < 4; i++)
        {
            await Task.Delay(20);
            rig.Clock.Advance(TimeSpan.FromSeconds(0.5));
        }
        Check(!second.IsCompleted, "the second did not wait for the first one's answer");
        release.SetResult();
        await rig.Done(first);
        await rig.Done(second);
        Same(1, rig.Server.To("claude/usage").Count, "requests");
        Same(30, (await second).WorstPercent, "the second one's number");
        return "";
    }

    private static async Task<string> ClockJumps(Rig rig)
    {
        rig.SignIn(".claude", "FAKE-work-1", "work-1");
        rig.Server.Script("claude/usage", new Step { Make = () => rig.Usage(30) });
        var app = rig.NewApp();
        var store = app.Store;
        await rig.Done(store.Start());
        await rig.Idle(app);
        int Asked() => rig.Server.To("claude/usage").Count;
        async Task Pass(int seconds)
        {
            for (var i = 0; i < seconds; i++)
            {
                rig.Clock.Advance(TimeSpan.FromSeconds(1));
                await Task.Delay(3);
            }
        }
        Same(1, Asked(), "requests at start");

        rig.Clock.Set(TimeSpan.FromHours(3));
        await rig.Until(() => Asked() == 2, "the poll after 3 hours forward");
        await Pass(60);
        Same(2, Asked(), "requests a minute after 3 hours forward");

        rig.Clock.Set(TimeSpan.FromHours(-3));
        await Pass(20 * 60);
        Check(store.LastRefresh <= rig.Now, "no poll since the clock went back");
        var quiet = Asked();
        State<AccountState.Ok>(app, store.Accounts[0]);
        await rig.Done(store.Refresh(force: true));
        State<AccountState.Ok>(app, store.Accounts[0]);
        Check(quiet > 2 && quiet < 10, "asks again at the usual pace: an answer dated 3 hours ahead is not a fresh one");
        var lines = store.History.Values.Single();
        Check(lines.Count > 2 && lines.All(l => l.T <= rig.Now.ToUnixTimeSeconds() + 1), "the history goes on after the clock went back, without lines from the future");
        rig.Clock.Set(TimeSpan.FromHours(3.5));
        var before = Asked();
        await rig.Until(() => Asked() > before, "polls again once the time has caught up");
        return $"polls go on after 3 h back; requests in 20 min: {quiet - 2}";
    }

    private static async Task<string> StopMidPoll(Rig rig)
    {
        Work(rig);
        var app = await rig.Started();
        var release = new TaskCompletionSource();
        rig.Server.Script("claude/usage", new Step { Body = rig.Usage(99), Hold = release.Task });
        rig.Clock.Advance(TimeSpan.FromSeconds(181));
        var poll = app.Store.Refresh(force: true);
        await rig.Until(() => rig.Server.To("claude/usage").Count == 2, "the request");
        await Task.Delay(200);  // the last poll's writes
        var files = new[] { "state.json", "alerts.json" }.Select(n => rig.Home.File(n)).ToDictionary(f => f, f => File.ReadAllText(f));
        await rig.Done(app.Quit(), tick: false);
        Check(!app.Store.IsRefreshing, "still shows a refresh");
        await rig.Done(poll);
        release.SetResult();
        await Task.Delay(100);
        Same(30, Session(app, app.Store.Accounts[0]), "number after stop");
        Same(0, app.Alerts.Count, "alerts");
        Check(!Directory.EnumerateDirectories(rig.Home.File("cache"), "*.lock*").Any(), "the cache's lock was left");
        foreach (var (file, text) in files) Check(File.ReadAllText(file) == text, Path.GetFileName(file) + " changed after stop");
        await rig.Done(app.Store.Refresh(force: true));
        Same(2, rig.Server.To("claude/usage").Count, "requests after stop");
        return "";
    }

    private static async Task<string> StopMidRenewal(Rig rig)
    {
        rig.Server.Json("claude/usage", rig.Usage(30));
        var release = new TaskCompletionSource();
        rig.Server.Script("claude/token", new Step { Body = """{"access_token":"FAKE-access-2","refresh_token":"FAKE-refresh-2","expires_in":3600}""", Hold = release.Task });
        var app = rig.NewApp();
        var account = await rig.Own(app, "FAKE-access-1", "FAKE-refresh-1", rig.Now.AddHours(1));
        await rig.Started(app);
        await rig.Done(app.Store.SetAccounts([account], []));
        rig.Clock.Advance(TimeSpan.FromHours(2));
        var poll = app.Store.Refresh(force: true);
        await rig.Until(() => rig.Server.To("claude/token").Count == 1, "the renewal", tick: false);
        await rig.Done(app.Store.Stop(), tick: false);
        var finish = app.Credentials.Finish();
        await Task.Delay(100);
        Check(!finish.IsCompleted, "Finish did not wait for the renewal");
        release.SetResult();
        await rig.Done(finish, tick: false);
        await rig.Done(poll);
        Same("FAKE-refresh-2", rig.Saved(account, "refreshToken"), "saved refresh token");
        return "";
    }

    private static async Task<string> StartAgain(Rig rig)
    {
        Work(rig, 85);
        var reset = rig.Now.AddHours(4);
        rig.Server.Script("claude/usage", new Step { Make = () => rig.Usage(85, sessionReset: reset) });
        var first = await rig.Started();
        var account = first.Store.Accounts[0];
        Same(1, first.Alerts.Count, "alerts of the first run");
        first.Store.Settings = first.Store.Settings with { PollSeconds = 120 };
        await rig.Done(first.Store.RenameAccount(account.Id, "Work"));
        await rig.Done(first.Quit());

        rig.Clock.Advance(TimeSpan.FromMinutes(10));
        var second = await rig.Started();
        State<AccountState.Ok>(second, second.Store.Accounts[0]);
        Same(account.Id, second.Store.Accounts.Single().Id, "account");
        Same("Work", second.Store.Accounts[0].Name, "name");
        Same(120, second.Store.Settings.PollSeconds, "setting");
        Same(0, second.Alerts.Count, "alerts of the second run");
        Same(2, second.Store.History[account.Id].Count, "history lines");
        await rig.Done(second.Quit());

        rig.Server.Script("claude/usage", new Step { Status = 500 });
        rig.Clock.Advance(TimeSpan.FromMinutes(10));
        var third = await rig.Started();
        Same(85, State<AccountState.Stale>(third, account).Snapshot.WorstPercent, "number from before the start");
        Same(0, third.Alerts.Count, "alerts of the third run");
        return "";
    }

    /// <summary>Read so that Windows lets the writer go on writing and replacing.</summary>
    private static string[] Lines(string file)
    {
        if (!File.Exists(file)) return [];
        using var reader = new StreamReader(new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete));
        return reader.ReadToEnd().Split('\n', StringSplitOptions.RemoveEmptyEntries);
    }

    private static string Gemini(double left) =>
        $$"""{"groups":[{"name":"Gemini models","buckets":[{"window":"5h","remaining_fraction":{{left.ToString(CultureInfo.InvariantCulture)}}}]}]}""";

    private static string AgyFolder(Rig rig) => Path.Combine(rig.Home.UserHome, "AppData", "Local", "agy", "bin");

    /// <summary>On Windows the stand-in program; elsewhere, where the runner starts any executable file, a script of the same name.</summary>
    private static void InstallAgy(Rig rig, string output)
    {
        var folder = AgyFolder(rig);
        MadeUpHome.Write(Path.Combine(folder, "agy.out"), output);
        var tool = Path.Combine(folder, "agy.exe");
        if (OperatingSystem.IsWindows())
            foreach (var file in Directory.GetFiles(AppContext.BaseDirectory, "agy.*")) File.Copy(file, Path.Combine(folder, Path.GetFileName(file)));
        else
        {
            File.WriteAllText(tool, "#!/bin/sh\necho run >> \"${0%/*}/agy.runs\"\n/bin/cat \"${0%/*}/agy.out\"\n");
            File.SetUnixFileMode(tool, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        }
    }

    private static async Task<string> GeminiHolds(Rig rig)
    {
        InstallAgy(rig, Gemini(0.5));
        var app = await rig.Started();
        var account = app.Profiles.GeminiAccount();
        await rig.Done(app.Store.SetAccounts([account], []));
        int Runs()
        {
            var file = Path.Combine(AgyFolder(rig), "agy.runs");
            return Lines(file).Length;
        }
        async Task After(TimeSpan time, int runs, string what)
        {
            rig.Clock.Advance(time);
            // The tool runs beside the poll: not ticking, and a moment for it to end.
            await app.Store.Refresh(force: true);
            await rig.Until(() => Runs() >= runs, what, tick: false);
            await Task.Delay(500);
            Same(runs, Runs(), what);
        }
        await After(TimeSpan.Zero, 1, "first");
        State<AccountState.Ok>(app, account);
        await After(TimeSpan.FromSeconds(599), 1, "9:59 after an answer");
        await After(TimeSpan.FromSeconds(1), 2, "10:00 after an answer");
        MadeUpHome.Write(Path.Combine(AgyFolder(rig), "agy.out"), "not json");
        await After(TimeSpan.FromMinutes(10), 3, "10 minutes later, now broken");
        Check(app.Store.States[account.Id] is AccountState.Stale, $"state after a failure: {app.Store.States[account.Id]}");
        await After(TimeSpan.FromSeconds(119), 3, "1:59 after a failure");
        await After(TimeSpan.FromSeconds(1), 4, "2:00 after a failure");
        return "";
    }

    private static async Task<string> AnthropicHold(Rig rig)
    {
        var admin = Admin(rig, "admin-1");
        var app = await rig.Started();
        await rig.Done(app.Store.ConnectAnthropicAdminKey(admin));
        int Asked() => rig.Server.To("anthropic/api_keys").Count;
        var asked = Asked();
        await rig.Poll(app, TimeSpan.FromMinutes(14));
        Same(asked, Asked(), "14 minutes after");
        await rig.Poll(app, TimeSpan.FromMinutes(1));
        Same(asked + 1, Asked(), "15 minutes after");

        // A refusal waits the 15 minutes too; a broken server is asked again at the next poll.
        foreach (var (status, after) in new[] { (401, 0), (500, 1) })
        {
            rig.Server.Script("anthropic/analytics/cost#admin-1", new Step { Status = status });
            await rig.Poll(app, TimeSpan.FromMinutes(15));
            Check(app.Store.AnthropicSpend is AnthropicSpendState.Failed { Last: not null }, $"state: {app.Store.AnthropicSpend}");
            var costs = rig.Server.To("anthropic/analytics/cost").Count;
            await rig.Poll(app);
            Same(costs + after, rig.Server.To("anthropic/analytics/cost").Count, $"requests at the poll after a {status}");
        }
        return "";
    }

    private static async Task<string> HistoryAges(Rig rig)
    {
        Work(rig);
        var first = await rig.Started();
        var id = first.Store.Accounts[0].Id;
        await rig.Done(first.Quit());

        var file = rig.Home.File("history.jsonl");
        var start = rig.Now;
        var text = new StringBuilder();
        foreach (var days in new[] { 100, 91, 89, 31, 29, 1 })
            text.Append(new JsonObject { ["t"] = start.AddDays(-days).ToUnixTimeSeconds(), ["id"] = id.ToString().ToUpperInvariant(), ["p"] = new JsonObject { ["Session"] = days % 100 } }.ToJsonString()).Append('\n');
        File.WriteAllText(file, text.ToString());
        string Ages(IEnumerable<double> times) => string.Join(',', times.Select(t => Math.Round((start.ToUnixTimeSeconds() - t) / 86400)));
        IEnumerable<double> Kept() => Lines(file).Select(l => (double)JsonNode.Parse(l)!["t"]!);

        var app = await rig.Started();
        Same("29,1,0", Ages(app.Store.History[id].Select(s => s.T)), "shown at start, in days");
        Same("89,31,29,1,0", Ages(Kept()), "kept at start, in days");

        rig.SignIn(".claude", "FAKE-work-1", "work-1");
        await rig.Poll(app, TimeSpan.FromDays(2));
        await rig.Until(() => Ages(Kept()) == "31,29,1,0,-2", "the old line leaves the file and the new one arrives", tick: false);
        Check(app.Store.History[id].All(s => rig.Now.ToUnixTimeSeconds() - s.T <= 30 * 86400), "a line older than 30 days is shown");
        Same("1,0,-2", Ages(app.Store.History[id].Select(s => s.T)), "shown two days later");
        return "";
    }

    private static async Task<string> DamagedState(Rig rig)
    {
        Work(rig);
        Directory.CreateDirectory(rig.Home.Data);
        var broken = Encoding.UTF8.GetBytes("{\"AgentsMonitor.accounts\":[{\"id\":");
        File.WriteAllBytes(rig.Home.File("state.json"), broken);
        File.WriteAllText(rig.Home.File("alerts.json"), "{\"half");
        File.WriteAllText(rig.Home.File("history.jsonl"), "{\"t\":1,\"id\"");
        var app = await rig.Started();
        State<AccountState.Ok>(app, app.Store.Accounts.Single());
        Check(File.ReadAllBytes(rig.Home.File("state.json.unreadable")).SequenceEqual(broken), "the copy is not the damaged file");
        await rig.Done(app.Quit());
        var state = JsonNode.Parse(File.ReadAllText(rig.Home.File("state.json")))!;
        Same(1, state["AgentsMonitor.accounts"]!.AsArray().Count, "accounts written");

        // One account that cannot be read costs only itself.
        state["AgentsMonitor.accounts"]!.AsArray().Add(new JsonObject { ["name"] = "no id" });
        File.WriteAllText(rig.Home.File("state.json"), state.ToJsonString());
        var again = await rig.Started();
        Same(1, again.Store.Accounts.Count, "accounts kept");
        return "";
    }

    private static async Task<string> Day(Rig rig)
    {
        var start = rig.Now;
        rig.SignIn(".claude", "FAKE-work-1", "work-1");
        // Four 6-hour sessions, each rising to 100 %; one week that rises to 100 % in 22 hours. The reset time wobbles a second, as the real one does.
        var wobble = 0;
        rig.Server.Script("claude/usage", new Step
        {
            Make = () =>
            {
                var passed = (rig.Now - start).TotalHours;
                var window = (int)(passed / 6);
                var session = Math.Min(100, (int)((passed - window * 6) * 105 / 6));
                var week = Math.Min(100, (int)(passed * 100 / 22));
                var reset = start.AddHours((window + 1) * 6).AddSeconds(++wobble % 2);
                return $$"""{"limits":[{"kind":"session","percent":{{session}},"resets_at":"{{Iso(reset)}}"},{"kind":"weekly_all","percent":{{week}},"resets_at":"{{Iso(start.AddDays(5))}}"}]}""";
            },
        });
        rig.Server.Script("", new Step());
        var app = rig.NewApp();
        await rig.Started(app);
        app.Store.Settings = app.Store.Settings with { NtfyServer = rig.Server.Url.AbsoluteUri, NtfyDefaultTopic = "made-up-topic" };
        await rig.Done(app.Store.SetAccounts([app.Store.Accounts[0] with { NtfyEnabled = true }], []));

        long early = 0;
        for (var poll = 1; poll < 720; poll++)
        {
            await rig.Poll(app, start.AddMinutes(2 * poll) - rig.Now);
            if (poll == 100) early = GC.GetTotalMemory(true);
        }
        var grown = GC.GetTotalMemory(true) - early;
        var counts = string.Join(", ", app.Alerts.GroupBy(a => (a.Key, a.Level)).OrderBy(g => g.Key.Key, StringComparer.Ordinal)
            .ThenBy(g => g.Key.Level).Select(g => $"{g.Key.Key.TrimEnd('|')} {g.Key.Level} {g.Count()}"));
        // The Swift engine: once per level and window, at 80 % and 95 %.
        Same("session Warning 4, session Critical 4, weekly_all Warning 1, weekly_all Critical 1", counts, "alerts");
        await rig.Until(() => rig.Server.To("").Count == app.Alerts.Count, $"ntfy got {rig.Server.To("").Count}");
        Check(grown < 5_000_000, $"memory grew by {grown / 1024} KB between poll 100 and poll 720");
        return $"720 polls, {rig.Server.To("claude/usage").Count} requests; {counts}; memory +{grown / 1024} KB";
    }
}
