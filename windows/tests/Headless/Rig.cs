using System.Globalization;
using System.Text.Json.Nodes;
using AgentsMonitor.StandIn;
using AgentsMonitor.Tests;

namespace AgentsMonitor.Headless;

internal sealed class Failed(string message) : Exception(message);

/// <summary>The app's secrets, whose writing can be made to fail.</summary>
internal sealed class Secrets(ISecretStore inner) : ISecretStore
{
    public bool FailWrites { get; set; }
    /// <summary>The disk fills up once the server has renewed: a login with this text can't be saved.</summary>
    public string? Refuses { get; set; }
    public byte[] Read(string name) => inner.Read(name);
    public bool Delete(string name) => inner.Delete(name);
    public void Write(string name, ReadOnlySpan<byte> secret)
    {
        if (FailWrites || Refuses is { } no && System.Text.Encoding.UTF8.GetString(secret).Contains(no)) throw new CredentialException(CredentialFault.BadPayload);
        inner.Write(name, secret);
    }
}

/// <summary>As on a PC: timers count the time that passes, and the time of day can be set apart from it.</summary>
internal sealed class Wall(DateTimeOffset start) : TimeProvider
{
    private readonly TestClock passing = new(start);
    private long off;
    public override DateTimeOffset GetUtcNow() => passing.GetUtcNow() + TimeSpan.FromTicks(Interlocked.Read(ref off));
    public override long GetTimestamp() => passing.GetTimestamp();
    public override long TimestampFrequency => passing.TimestampFrequency;
    public override TimeZoneInfo LocalTimeZone => passing.LocalTimeZone;
    public override ITimer CreateTimer(TimerCallback callback, object? state, TimeSpan dueTime, TimeSpan period) => passing.CreateTimer(callback, state, dueTime, period);
    public void Advance(TimeSpan by) => passing.Advance(by);
    public void Set(TimeSpan by) => Interlocked.Add(ref off, by.Ticks);
}

/// <summary>One start of the app on the rig's home, wired as the app does it.</summary>
internal sealed class App : IAlertChannels, IDisposable
{
    private readonly UsageServices services;
    private readonly NtfySender ntfy;
    public ClaudeProfiles Profiles { get; }
    public FolderUsageCache Cache { get; }
    public CredentialStore Credentials { get; }
    public UsageServices Services => services;
    public AppStore Store { get; }
    public List<Alert> Alerts { get; } = [];

    public App(Rig rig)
    {
        var endpoints = Endpoints.Test(rig.Home, rig.Server.Url);
        Profiles = new(rig.Home, new LoginFiles(rig.Home, rig.Clock), rig.Clock);
        Cache = new(rig.Home, rig.Clock);
        Credentials = new(Profiles, rig.Secrets, endpoints, rig.Clock);
        services = new(rig.Home, endpoints, Cache, rig.Clock);
        ntfy = new(rig.Secrets, rig.Clock);
        Store = new(rig.Home, services, Credentials, rig.Secrets, rig.Clock,
            () => Profiles.DiscoverAccounts().GetAwaiter().GetResult().ToSeq(),
            folder => Profiles.Email(folder).GetAwaiter().GetResult(),
            folder => Cache.Seed(folder, Profiles.Email(folder).GetAwaiter().GetResult()));
        var delivery = new AlertDelivery(() => Store.Settings, this, ntfy);
        Store.OnAlerts = (alerts, account) =>
        {
            Alerts.AddRange(alerts);
            delivery.Deliver(alerts, account);
        };
    }

    public void PopUp(Alert alert, bool sound) { }
    public void Notify(Alert alert, bool banner) { }

    public async Task Quit()
    {
        await Store.Stop();
        await Credentials.Finish();
    }

    public void Dispose()
    {
        services.Dispose();
        ntfy.Dispose();
    }
}

internal sealed class Rig : IAsyncDisposable
{
    private readonly TestDirs dirs = new();
    private readonly List<App> apps = [];
    public AppHome Home { get; }
    public Server Server { get; } = new();
    // Near the real time: the usage cache's lock and the sign-in files are dated by the disk.
    public Wall Clock { get; } = new(DateTimeOffset.FromUnixTimeSeconds(DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
    public Secrets Secrets { get; }
    public DateTimeOffset Now => Clock.GetUtcNow();

    public Rig()
    {
        Home = dirs.Home();
#if WINDOWS
        Secrets = new(new Platform.DpapiSecretStore(Home));
#else
        Secrets = new(new MemorySecrets());
#endif
    }

    public App NewApp()
    {
        var app = new App(this);
        apps.Add(app);
        return app;
    }

    /// <summary>A started app whose poll timer is off: the case asks for each poll.</summary>
    public async Task<App> Started(App? app = null)
    {
        app ??= NewApp();
        await Done(app.Store.Start());
        app.Store.StopPolling();
        await Idle(app);
        return app;
    }

    public static void Check(bool ok, string what)
    {
        if (!ok) throw new Failed(what);
    }

    public static void Same<T>(T expected, T actual, string what) =>
        Check(EqualityComparer<T>.Default.Equals(expected, actual), $"{what}: expected {expected}, got {actual}");

    /// <summary>Waits for something that happens off this thread; the made-up clock moves a second now and then, for those who wait by it.</summary>
    public async Task Until(Func<bool> condition, string what, bool tick = true)
    {
        var started = Environment.TickCount64;
        for (var turn = 1; !condition(); turn++)
        {
            Check(Environment.TickCount64 - started < 20_000, "nothing happened: " + what);
            await Task.Delay(2);
            if (tick && turn % 50 == 0) Clock.Advance(TimeSpan.FromSeconds(1));
        }
    }

    public async Task Done(Task task, bool tick = true)
    {
        await Until(() => task.IsCompleted, "a task", tick);
        await task;
    }

    public Task Idle(App app) => Until(() => !app.Store.IsRefreshing, "the poll");

    /// <summary>One poll, `after` this long; by default just past the usage cache's age.</summary>
    public async Task Poll(App app, TimeSpan? after = null)
    {
        Clock.Advance(after ?? TimeSpan.FromSeconds(181));
        await Done(app.Store.Refresh(force: true));
        await Idle(app);
    }

    // Sign-ins

    public string Folder(string name) => Path.Combine(Home.UserHome, name);

    public void SignIn(string folder, string token, string name, string email = "work@example.com")
    {
        Server.Token(token, name);
        MadeUpHome.Claude(Folder(folder), token, email, Now.AddDays(30));
    }

    /// <summary>An own login, saved as the app saves it.</summary>
    public async Task<Account> Own(App app, string access, string refresh, DateTimeOffset expires)
    {
        var account = new Account { Name = "Personal", Kind = new AccountKind.Remote(), LoginEmail = "personal@example.com" };
        await app.Credentials.Store(new JsonObject
        {
            ["claudeAiOauth"] = new JsonObject { ["accessToken"] = access, ["refreshToken"] = refresh, ["expiresAt"] = expires.ToUnixTimeMilliseconds() },
        }, account.Id, replacing: false);
        return account;
    }

    public string Saved(Account account, string field) =>
        (string)JsonNode.Parse(Secrets.Read(CredentialStore.SecretName(account.Id)))!["claudeAiOauth"]![field]!;

    public static string Iso(DateTimeOffset at) => at.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);

    public string Usage(int session, int week = 10, DateTimeOffset? sessionReset = null) =>
        $$"""{"limits":[{"kind":"session","percent":{{session}},"resets_at":"{{Iso(sessionReset ?? Now.AddHours(4))}}"},{"kind":"weekly_all","percent":{{week}},"resets_at":"{{Iso(Now.AddDays(5))}}"}]}""";

    public async ValueTask DisposeAsync()
    {
        foreach (var app in apps)
        {
            try { await Done(app.Quit()); }
            catch (Failed) { }  // the case has its own failure to report
            app.Dispose();
        }
        Server.Dispose();
        dirs.Dispose();
    }
}
