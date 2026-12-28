using System.Collections.Immutable;
using System.Text.Json;

namespace AgentsMonitor;

public sealed partial class AppStore : IAccountList
{
    private readonly SynchronizationContext context;
    private readonly IUsageServices services;
    private readonly ICredentials credentials;
    private readonly ISecretStore secrets;
    private readonly TimeProvider clock;
    private readonly Func<Seq<Account>> discover;
    private readonly Func<string, string?> readEmail;
    private readonly Func<string, (UsageSnapshot? Last, bool SomeoneElse)>? lastShared;
    private readonly StateFile files;
    private readonly UsageHistory usageHistory;
    private readonly OpenRouterHistory openRouterHistory;
    private readonly CancellationTokenSource lifetime = new();
    private readonly Dictionary<Guid, long> accountVersions = [];
    private readonly Dictionary<Guid, long> emailReads = [];
    private readonly Dictionary<Guid, BackoffLadder> backoffState = [];
    private readonly Dictionary<Guid, DateTimeOffset> rateLimitedUntil = [];
    private readonly Dictionary<Guid, UsageSnapshot> lastSnapshot = [];
    /// <summary>The last email seen per account, also while its file can't be read.</summary>
    private readonly Dictionary<Guid, string> knownEmails = [];
    private readonly HashSet<Task> accountSaves = [];
    private readonly AlertEngine alertEngine = new();

    private Task? startTask;
    private Task? stopTask;
    private Task? refreshTask;
    private Task secretChanges = Task.CompletedTask;
    private CancellationTokenSource? pollTimer;
    private bool geminiPolling;
    private bool refreshPending;
    private bool changePosted;
    private bool stopping;
    /// <summary>The saved state was read. Before that nothing is written: it would be written over the user's accounts.</summary>
    internal bool Loaded { get; set; }
    /// <summary>The last write of the state failed; tried again after each poll and when quitting.</summary>
    private bool unsaved;
    /// <summary>A new sign-in is waiting for its numbers: the next refresh comes at once.</summary>
    private bool skipFloor;
    private long emailRead;
    private Seq<string> scannedProviders = [];
    private DateTimeOffset nextHistoryPrune;

    public AppStore(AppHome home, IUsageServices services, ICredentials credentials, ISecretStore secrets, TimeProvider clock,
        Func<Seq<Account>> discover, Func<string, string?> readEmail, Func<string, (UsageSnapshot? Last, bool SomeoneElse)>? lastShared = null)
    {
        context = SynchronizationContext.Current ?? throw new InvalidOperationException("The store needs a window synchronization context.");
        this.services = services;
        this.credentials = credentials;
        this.secrets = secrets;
        this.clock = clock;
        this.discover = discover;
        this.readEmail = readEmail;
        this.lastShared = lastShared;
        files = new(home);
        usageHistory = new(home.File("history.jsonl"));
        openRouterHistory = new(home.File("openrouter-history.jsonl"));
    }

    public event Action? Changed;
    public Action<Seq<Alert>, Account>? OnAlerts { get; set; }
    /// <summary>An error nobody expected. The store goes on; the app writes it down.</summary>
    public Action<Exception>? OnFault { get; set; }
    /// <summary>The saved state could not be read for half a minute. The store goes on trying.</summary>
    public Action? OnBlocked { get; set; }

    public Seq<Account> Accounts { get; private set; } = [];
    IReadOnlyList<Account> IAccountList.Accounts => Accounts;

    public ImmutableDictionary<Guid, AccountState> States { get; private set; } = ImmutableDictionary<Guid, AccountState>.Empty;
    public ImmutableDictionary<Guid, Seq<UsageSample>> History { get; private set; } = ImmutableDictionary<Guid, Seq<UsageSample>>.Empty;
    public ImmutableDictionary<Guid, string> AccountEmails { get; private set; } = ImmutableDictionary<Guid, string>.Empty;
    public DateTimeOffset? LastRefresh { get; private set; }
    public bool IsRefreshing { get; private set; }

    private Settings settings = FreezeSettings(new());
    public Settings Settings
    {
        get => settings;
        set
        {
            if (settings == value) return;
            bool intervalChanged = settings.PollSeconds != value.PollSeconds;
            if (settings.OpenRouter.ManagementKeyConfigured != value.OpenRouter.ManagementKeyConfigured)
                InvalidateOpenRouter(clearActivity: true);
            settings = FreezeSettings(value);
            UpdateAlertSettings();
            NotifyChanged();
            if (intervalChanged && pollTimer is not null) StartPolling();
        }
    }

    private JsonElement app = StateFile.EmptyApp;
    public JsonElement App
    {
        get => app;
        set
        {
            if (JsonElement.DeepEquals(app, value)) return;
            app = value.Clone();
            NotifyChanged();
        }
    }

    public const int HistoryDays = 30;
    internal static readonly TimeSpan MinRefreshInterval = TimeSpan.FromSeconds(20);
    internal static readonly TimeSpan MaxSeedAge = TimeSpan.FromDays(7);
    internal static readonly TimeSpan TrayMaxAge = TimeSpan.FromHours(1);

    public Task Start() => startTask ??= Bootstrap();

    private async Task Bootstrap()
    {
        if (stopping) return;
        for (var tries = 1; ; tries++)
        {
            try
            {
                await Load();
                break;
            }
            // The files are locked. Starting without them would look like a first start.
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { OnFault?.Invoke(ex); }
            if (tries == 6) OnBlocked?.Invoke();
            try { await Task.Delay(TimeSpan.FromSeconds(5), clock, lifetime.Token); }
            catch (OperationCanceledException) { return; }
        }
        if (stopping) return;
        StartPolling();
        await BestEffort(Save());
    }

    private async Task Load()
    {
        var now = clock.GetUtcNow();
        var loaded = await files.LoadOnWorker(() =>
        {
            var saved = files.Load();
            // The first start's own discovery counts as the scan.
            var scanned = Enum.GetValues<Provider>().Select(p => p.Stored()).Order(StringComparer.Ordinal).ToSeq();
            var accounts = saved.Accounts is { } known ? AdoptUnscannedProviders(known, saved.ScannedProviders, out scanned) : discover();

            // Samples from the future were written while the clock was wrong: they would keep new ones out.
            var latest = Json.Epoch(now);
            var history = usageHistory.PruneAndLoad(now.AddDays(-UsageHistory.KeepDays), now.AddDays(-HistoryDays)).Where(s => s.T <= latest)
                .GroupBy(s => s.Id).ToImmutableDictionary(g => g.Key, g => g.Select(FreezeSample).ToSeq());
            openRouterHistory.Prune(now.AddDays(-OpenRouterHistory.KeepDays));
            var openRouter = openRouterHistory.Load(now.AddDays(-OpenRouterHistory.KeepDays)).Where(s => s.T <= latest)
                .GroupBy(s => s.Id).ToImmutableDictionary(g => g.Key, g => g.ToSeq(), StringComparer.Ordinal);
            var last = accounts.Select(a =>
            {
                var shared = a.Provider == Provider.Claude && a.LocalPath is { } folder ? lastShared?.Invoke(folder) : null;
                // Someone else's file: the graph's last point is that person's too.
                return (a.Id, Snapshot: shared is { SomeoneElse: true } ? null : LastKnownSnapshot(history.GetValueOrDefault(a.Id)?.LastOrDefault(), now, shared?.Last));
            }).ToArray();
            return (Saved: saved, Accounts: accounts, Scanned: scanned, History: history, OpenRouter: openRouter, Alerts: files.LoadAlerts(), Last: last);
        });
        if (stopping) return;

        settings = FreezeSettings(loaded.Saved.Settings);
        UpdateAlertSettings();
        if (loaded.Alerts is not null) alertEngine.RestoreMemory(loaded.Alerts);
        OpenRouterKeys = loaded.Saved.OpenRouterKeys;
        SpendRules = loaded.Saved.SpendRules;
        AnthropicKeyPrefs = loaded.Saved.AnthropicKeyPrefs;
        SpendGroups = loaded.Saved.SpendGroups;
        AnthropicPeriod = loaded.Saved.AnthropicPeriod;
        app = loaded.Saved.App;
        scannedProviders = loaded.Scanned;
        Accounts = loaded.Accounts;
        States = Accounts.ToImmutableDictionary(a => a.Id, _ => (AccountState)new AccountState.Idle());
        History = loaded.History;
        openRouterSamples = loaded.OpenRouter;
        nextHistoryPrune = now.AddDays(1);
        // So a first poll that fails after a start still shows numbers (as `Stale`).
        foreach (var (id, last) in loaded.Last)
            if (last is not null) lastSnapshot[id] = last;

        Loaded = true;
        NotifyChanged();
    }

    private Seq<Account> AdoptUnscannedProviders(Seq<Account> accounts, Seq<string> scanned, out Seq<string> scannedAfter)
    {
        var recorded = scanned.ToHashSet(StringComparer.Ordinal);
        var knownFolders = accounts.Select(a => a.LocalPath).OfType<string>().ToHashSet(StringComparer.OrdinalIgnoreCase);
        var found = accounts.ToList();
        foreach (var provider in Enum.GetValues<Provider>())
        {
            if (!recorded.Add(provider.Stored())) continue;
            found.AddRange(discover().Where(a => a.Provider == provider && (a.LocalPath is null || !knownFolders.Contains(a.LocalPath))));
        }
        scannedAfter = recorded.Order(StringComparer.Ordinal).ToSeq();
        return found.ToSeq();
    }

    /// <summary>The newer of the shared cache's last answer (full detail) and the last history sample (percentages only), without the windows that have reset since.</summary>
    internal static UsageSnapshot? LastKnownSnapshot(UsageSample? latest, DateTimeOffset now, UsageSnapshot? shared = null)
    {
        var old = shared is not null && Json.Epoch(shared.FetchedAt) >= (latest?.T ?? 0) ? shared : latest?.ToSnapshot();
        if (old is null || now - old.FetchedAt >= MaxSeedAge) return null;
        var limits = old.Limits.Where(limit => limit.ResetsAt is { } reset
            ? reset > now
            : limit.WindowLength == TimeSpan.Zero || now - old.FetchedAt < limit.WindowLength).ToSeq();
        return limits.Count == 0 && old.Spend is null ? null : new(limits, old.Spend, old.FetchedAt);
    }

    public Seq<(DateTimeOffset Date, int Percent)> Points(Guid accountId, string label) =>
        (History.GetValueOrDefault(accountId) ?? []).Where(s => s.Percents.ContainsKey(label))
            .Select(s => (s.Date, s.Percents[label])).ToSeq();

    public void MoveAccounts(IReadOnlyCollection<int> offsets, int destination)
    {
        var moved = Move(Accounts, offsets, destination);
        if (Accounts.Equals(moved)) return;
        Accounts = moved;
        NotifyChanged();
    }

    private static Seq<T> Move<T>(Seq<T> items, IReadOnlyCollection<int> offsets, int destination)
    {
        var moving = offsets.Order().Select(i => items[i]);
        var rest = items.Where((_, i) => !offsets.Contains(i)).ToList();
        rest.InsertRange(destination - offsets.Count(i => i < destination), moving);
        return rest.ToSeq();
    }

    public Task SetAccounts(IReadOnlyList<Account> list, IReadOnlyCollection<Guid> changed)
    {
        var next = list.ToSeq();
        var old = Accounts.ToDictionary(a => a.Id);
        var removed = old.Values.Where(a => !next.Any(n => n.Id == a.Id)).ToSeq();
        var replaced = next.Where(a => !old.TryGetValue(a.Id, out var previous) || changed.Contains(a.Id) ||
            !SameSignIn(previous, a)).ToSeq();
        foreach (var account in removed.Concat(replaced))
        {
            accountVersions[account.Id] = Version(account.Id) + 1;
            emailReads.Remove(account.Id);
            backoffState.Remove(account.Id);
            rateLimitedUntil.Remove(account.Id);
            lastSnapshot.Remove(account.Id);
            knownEmails.Remove(account.Id);
        }

        if (!Accounts.Equals(next) || replaced.Count > 0)
        {
            Accounts = next;
            States = States.RemoveRange(removed.Select(a => a.Id))
                .SetItems(replaced.Select(a => KeyValuePair.Create(a.Id, (AccountState)new AccountState.Idle())));
            AccountEmails = AccountEmails.RemoveRange(removed.Concat(replaced).Select(a => a.Id));
            NotifyChanged();
        }
        if (replaced.Count > 0) (refreshPending, skipFloor) = (refreshPending || IsRefreshing, true);

        var saving = Save();
        accountSaves.Add(saving);
        _ = ForgetAccountSave(saving);
        if (replaced.Count > 0) _ = ReadEmails(replaced);
        return saving;
    }

    private static bool SameSignIn(Account previous, Account next) =>
        previous.Provider == next.Provider && previous.IsLocal == next.IsLocal &&
        string.Equals(previous.LocalPath, next.LocalPath, StringComparison.OrdinalIgnoreCase) &&
        string.Equals(previous.LoginEmail, next.LoginEmail, StringComparison.OrdinalIgnoreCase);

    private long Version(Guid id) => accountVersions.GetValueOrDefault(id);

    private async Task ForgetAccountSave(Task saving)
    {
        try { await saving; }
        catch (Exception) { /* The SetAccounts caller receives the write failure. */ }
        finally { accountSaves.Remove(saving); }
    }

    public Task Save()
    {
        if (!Loaded) return Task.CompletedTask;
        var snapshot = new StateFile.Preferences(Accounts, Settings, OpenRouterKeys, SpendRules, AnthropicKeyPrefs,
            SpendGroups, AnthropicPeriod, scannedProviders, App);
        return Written(files.Enqueue(() => files.Write(snapshot), state: true));
    }

    private async Task Written(Task write)
    {
        try
        {
            await write;
            unsaved = false;
        }
        catch (Exception)
        {
            unsaved = true;
            throw;
        }
    }

    private static Settings FreezeSettings(Settings value) =>
        value with { AlertStyles = value.AlertStyles.ToImmutableDictionary(StringComparer.Ordinal) };

    private void UpdateAlertSettings()
    {
        alertEngine.Thresholds = Settings.Thresholds;
        alertEngine.ExtraUsageAlerts = Settings.ExtraUsageAlerts;
    }

    public Task RefreshEmails() => ReadEmails(Accounts);

    private async Task ReadEmails(Seq<Account> accounts)
    {
        var claude = accounts.Where(a => a.Provider == Provider.Claude).ToSeq();
        if (claude.Count == 0 || stopping) return;
        long read = ++emailRead;
        foreach (var account in claude) emailReads[account.Id] = read;

        var readBack = await Task.Run(() => claude.Select(a =>
        {
            string? email;
            try { email = a.LocalPath is { } folder ? readEmail(folder) : a.LoginEmail; }
            catch (Exception) { email = null; }  // only a line of text
            return (a.Id, Email: email);
        }).ToArray());
        if (stopping) return;

        var emails = AccountEmails;
        foreach (var (id, email) in readBack)
        {
            if (emailReads.GetValueOrDefault(id) != read) continue;
            emails = email is null ? emails.Remove(id) : emails.SetItem(id, email);
            if (email is null) continue;
            // Another person in a profile folder: the last numbers and pauses are not theirs.
            if (knownEmails.GetValueOrDefault(id) is { } known && !known.Equals(email, StringComparison.OrdinalIgnoreCase))
            {
                lastSnapshot.Remove(id);
                backoffState.Remove(id);
                rateLimitedUntil.Remove(id);
            }
            knownEmails[id] = email;
        }
        if (emails == AccountEmails) return;
        AccountEmails = emails;
        NotifyChanged();
    }

    public Task Refresh() => Refresh(force: false);

    public Task Refresh(bool force)
    {
        if (stopping || !Loaded) return Task.CompletedTask;
        if (refreshTask is { IsCompleted: false } || IsRefreshing)
        {
            refreshPending |= force;
            return Task.CompletedTask;
        }
        if (!force && !skipFloor && LastRefresh is { } last && Within(MinRefreshInterval, last, clock.GetUtcNow()))
            return Task.CompletedTask;
        return refreshTask = RunRefresh();
    }

    private async Task RunRefresh()
    {
        try
        {
            do
            {
                refreshPending = false;
                await Poll(lifetime.Token);
            }
            while (refreshPending && !stopping);
        }
        catch (OperationCanceledException) when (stopping) { }
        catch (Exception ex) { OnFault?.Invoke(ex); }  // the next poll comes all the same
    }

    /// <summary>`at` is less than `span` ago. A time in the future, left by a clock that was set back, is not.</summary>
    private static bool Within(TimeSpan span, DateTimeOffset at, DateTimeOffset now) => now - at is var age && age >= TimeSpan.Zero && age < span;

    private async Task Poll(CancellationToken stop)
    {
        IsRefreshing = true;
        skipFloor = false;
        NotifyChanged();
        try
        {
            _ = RefreshEmails();  // the user may have signed in to another account in Claude Code
            var now = clock.GetUtcNow();
            long spendVersion = anthropicVersion;
            TrimHistory(now);
            var requests = new List<Task<(Guid Id, long Version, AccountState State)>>();
            foreach (var account in Accounts)
            {
                long version = Version(account.Id);
                if (rateLimitedUntil.TryGetValue(account.Id, out var until) && until > now && until - now <= BackoffLadder.Longest)
                {
                    SetState(account.Id, PreservingSnapshot(new AccountState.RateLimited(until), lastSnapshot.GetValueOrDefault(account.Id)));
                }
                else if (account.Provider == Provider.Gemini)
                {
                    if (!geminiPolling) _ = PollGemini(account.Id, version, stop);
                }
                else
                {
                    requests.Add(Task.Run(async () =>
                        (account.Id, version, await Fetch(account, account.LocalPath, stop)), stop));
                }
            }

            long routerVersion = openRouterVersion;
            var router = FetchCurrentOpenRouter(stop);
            var results = new List<(Guid Id, long Version, AccountState State)>();
            await foreach (var completed in Task.WhenEach(requests)) results.Add(await completed);
            if (stopping) return;
            Apply(results, now);
            SaveAlertMemory();  // before the slower services: what was announced is not announced again after a crash

            var fetched = await router;
            if (stopping) return;
            if (routerVersion == openRouterVersion) ApplyOpenRouter(fetched, now);
            SaveAlertMemory();
            if (spendVersion == anthropicVersion) await RefreshAnthropicSpend(now, stop);
            if (unsaved && !stopping) _ = BestEffort(Save());
        }
        finally
        {
            if (!stopping)
            {
                IsRefreshing = false;
                LastRefresh = clock.GetUtcNow();
                NotifyChanged();
            }
        }
    }

    private async Task PollGemini(Guid id, long version, CancellationToken stop)
    {
        geminiPolling = true;
        AccountState state;
        try
        {
            state = await Task.Run(() => FetchGemini(fresh: false, stop), stop);
        }
        catch (OperationCanceledException) when (stopping) { return; }
        catch (Exception ex)
        {
            OnFault?.Invoke(ex);
            state = new AccountState.Failed("Couldn't check usage");
        }
        finally { geminiPolling = false; }
        if (stopping) return;
        if (Version(id) != version)
        {
            if (Accounts.Any(a => a.Id == id)) _ = Refresh(force: true);
            return;
        }
        Apply([(id, version, state)], clock.GetUtcNow());
        SaveAlertMemory();
    }

    private async Task<AccountState> FetchGemini(bool fresh, CancellationToken stop)
    {
        var result = await services.Gemini(fresh, stop);
        return GeminiState(result);
    }

    internal static AccountState GeminiState(GeminiResult result) => result switch
    {
        { Snapshot: { } snapshot } => new AccountState.Ok(snapshot),
        { Fault: GeminiFault.SignedOut } => new AccountState.NotLoggedIn(),
        { Fault: { } fault } => new AccountState.Failed(Gemini.Message(fault)),
        _ => new AccountState.Failed("Couldn't check usage"),
    };

    private void Apply(IReadOnlyList<(Guid Id, long Version, AccountState State)> results, DateTimeOffset now)
    {
        var samples = new List<UsageSample>();
        foreach (var (id, version, fetched) in results)
        {
            if (Version(id) != version || Accounts.FirstOrDefault(a => a.Id == id) is not { } account) continue;
            var resolved = fetched;
            if (fetched is AccountState.RateLimited)
            {
                var ladder = backoffState.GetValueOrDefault(id);
                var until = clock.GetUtcNow() + ladder.Advance();
                backoffState[id] = ladder;
                rateLimitedUntil[id] = until;
                resolved = new AccountState.RateLimited(until);
            }
            else
            {
                backoffState.Remove(id);
                rateLimitedUntil.Remove(id);
            }

            if (resolved is AccountState.Ok ok)
            {
                lastSnapshot[id] = ok.Snapshot;
                var history = History.GetValueOrDefault(id) ?? [];
                if (history.LastOrDefault()?.T > Json.Epoch(now)) history = history.Where(s => s.T <= Json.Epoch(now)).ToSeq();  // the clock was set back
                if (Json.Epoch(now) - (history.LastOrDefault()?.T ?? 0) >= UsageHistory.MinGap.TotalSeconds)
                {
                    var sample = FreezeSample(UsageSample.From(id, ok.Snapshot, now));
                    samples.Add(sample);
                    var cutoff = Json.Epoch(clock.GetUtcNow().AddDays(-HistoryDays));
                    History = History.SetItem(id, history.Append(sample).Where(s => s.T >= cutoff).ToSeq());
                    NotifyChanged();
                }
            }
            var display = PreservingSnapshot(resolved, lastSnapshot.GetValueOrDefault(id));
            SetState(id, display);
            var alerts = alertEngine.Evaluate(account, display, clock.GetUtcNow());
            Announce(alerts, account);
        }
        if (samples.Count > 0) _ = BestEffort(files.Enqueue(() => usageHistory.Append(samples)));
    }

    private void Announce(Seq<Alert> alerts, Account account)
    {
        if (alerts.Count == 0) return;
        try { OnAlerts?.Invoke(alerts, account); }
        catch (Exception ex) { OnFault?.Invoke(ex); }
    }

    private static UsageSample FreezeSample(UsageSample sample) => sample with
    {
        Percents = sample.Percents.ToImmutableDictionary(StringComparer.Ordinal),
        Resets = sample.Resets?.ToImmutableDictionary(StringComparer.Ordinal),
    };

    private void TrimHistory(DateTimeOffset now)
    {
        var cutoff = Json.Epoch(now.AddDays(-HistoryDays));
        var history = History;
        foreach (var (id, samples) in History)
        {
            if (samples.Count == 0 || samples[0].T >= cutoff) continue;
            var keep = samples.Where(s => s.T >= cutoff).ToSeq();
            history = keep.Count == 0 ? history.Remove(id) : history.SetItem(id, keep);
        }
        if (history != History)
        {
            History = history;
            NotifyChanged();
        }
        if (now < nextHistoryPrune) return;
        nextHistoryPrune = now.AddDays(1);
        _ = BestEffort(files.Enqueue(() =>
        {
            usageHistory.Prune(now.AddDays(-UsageHistory.KeepDays));
            openRouterHistory.Prune(now.AddDays(-OpenRouterHistory.KeepDays));
        }));
    }

    private void SetState(Guid id, AccountState state)
    {
        if (States.GetValueOrDefault(id) == state) return;
        States = States.SetItem(id, state);
        NotifyChanged();
    }

    private void SaveAlertMemory()
    {
        var memory = alertEngine.WriteMemory();
        _ = BestEffort(files.Enqueue(() => files.WriteAlerts(memory)));
    }

    internal AccountState PreservingSnapshot(AccountState state, UsageSnapshot? last) =>
        (state, last) switch
        {
            (AccountState.RateLimited limited, { } snapshot) => new AccountState.Stale(snapshot, ThrottledText(limited.Until, clock.LocalTimeZone)),
            (AccountState.Failed failure, { } snapshot) => new AccountState.Stale(snapshot, failure.Message),
            _ => state,
        };

    private static string ThrottledText(DateTimeOffset until, TimeZoneInfo zone) => $"Usage API throttled — retrying {TimeZoneInfo.ConvertTime(until, zone):t}";

    public void StartPolling()
    {
        if (stopping) return;
        StopPolling();
        pollTimer = new CancellationTokenSource();
        _ = RunPolling(pollTimer);
    }

    private async Task RunPolling(CancellationTokenSource timer)
    {
        var stop = timer.Token;
        try
        {
            while (!stop.IsCancellationRequested)
            {
                await Refresh();
                if (refreshTask is { IsCompleted: false } active) await active;
                if (stop.IsCancellationRequested) break;
                var now = clock.GetUtcNow();
                var resets = lastSnapshot.Values.SelectMany(s => s.Limits)
                    .Select(l => l.ResetsAt).OfType<DateTimeOffset>();
                var wait = TimeSpan.FromSeconds(NextPollDelay(Settings.PollSeconds, resets, now));
                await Task.Run(() => WaitForPoll(now, wait, stop), stop);
            }
        }
        catch (OperationCanceledException) when (stop.IsCancellationRequested) { }
        finally
        {
            if (pollTimer == timer) pollTimer = null;
            timer.Dispose();
        }
    }

    private async Task WaitForPoll(DateTimeOffset from, TimeSpan wait, CancellationToken stop)
    {
        // A relative timer can pause during sleep, so this looks at the clock every second. A clock set back ends the wait too.
        while (from + wait - clock.GetUtcNow() is var remaining && remaining > TimeSpan.Zero && remaining <= wait)
            await Task.Delay(remaining < TimeSpan.FromSeconds(1) ? remaining : TimeSpan.FromSeconds(1), clock, stop);
    }

    internal static int NextPollDelay(int pollSeconds, IEnumerable<DateTimeOffset> resets, DateTimeOffset now)
    {
        int interval = Math.Max(pollSeconds, 1);
        var next = resets.Where(r => r > now).DefaultIfEmpty(DateTimeOffset.MaxValue).Min();
        if (next == DateTimeOffset.MaxValue) return interval;
        return (int)Math.Min(interval, Math.Max(Math.Ceiling((next - now).TotalSeconds) + 15, 185));
    }

    public void StopPolling()
    {
        var timer = pollTimer;
        pollTimer = null;
        timer?.Cancel();
    }

    public Task Stop() => stopTask ??= StopAndDrain();

    private async Task StopAndDrain()
    {
        stopping = true;
        StopPolling();
        _ = lifetime.CancelAsync();
        if (IsRefreshing)
        {
            IsRefreshing = false;
            NotifyChanged();
        }
        if (unsaved) _ = BestEffort(Save());
        try
        {
            await Task.WhenAll([files.Drain, secretChanges, .. accountSaves]).WaitAsync(TimeSpan.FromSeconds(3), clock);
        }
        catch (TimeoutException) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }

    public (int Percent, Severity Severity)? Worst
    {
        get
        {
            var now = clock.GetUtcNow();
            return States.Values.Select(s => TraySnapshot(s, now)).OfType<UsageSnapshot>()
                .Select(s => ((int Percent, Severity Severity)?)(s.WorstPercent, s.WorstSeverity)).Max();
        }
    }

    public int? WorstPercent(Guid accountId) => Snapshot(accountId)?.WorstPercent;

    public bool IsBlocked(Guid accountId) =>
        Snapshot(accountId)?.Limits.Any(l => UsageSnapshot.IsBlocking(l.Kind) && l.Percent >= 100) == true;

    private UsageSnapshot? Snapshot(Guid accountId) => TraySnapshot(States.GetValueOrDefault(accountId), clock.GetUtcNow());

    internal static UsageSnapshot? TraySnapshot(AccountState? state, DateTimeOffset now) => state switch
    {
        AccountState.Ok ok => ok.Snapshot,
        AccountState.Stale stale when Within(TrayMaxAge, stale.Snapshot.FetchedAt, now) => stale.Snapshot,
        _ => null,
    };

    public Seq<Account> TrayAccounts => Accounts.Where(a => a.Placement.ShowsInMenuBar()).ToSeq();

    public async Task<AccountState> Probe(Account account) => await Task.Run(() => account.Provider == Provider.Gemini
        ? FetchGemini(fresh: true, lifetime.Token)
        : Fetch(account, null, lifetime.Token), lifetime.Token);

    private async Task<AccountState> Fetch(Account account, string? sharedFolder, CancellationToken stop)
    {
        Task<UsageSnapshot> GetUsage(Credential credential) => account.Provider switch
        {
            Provider.Claude => services.Claude(credential, sharedFolder, stop),
            Provider.Codex when account.IsLocal => services.OpenAI(credential, stop),
            _ => throw new CredentialException(CredentialFault.NotFound),
        };

        string? usedToken = null;
        try
        {
            try
            {
                var credential = await credentials.For(account, after401: false, stop);
                usedToken = credential.Token;
                return new AccountState.Ok(await GetUsage(credential));
            }
            // Only when the server refused a token: `credentials` has already waited for a new one when the saved one had run out.
            catch (UsageException ex) when (ex.Fault == UsageFault.Unauthorized && usedToken is not null)
            {
                var credential = await credentials.For(account, after401: true, stop);
                if (string.Equals(credential.Token, usedToken, StringComparison.Ordinal)) throw;
                return new AccountState.Ok(await GetUsage(credential));
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException || !stop.IsCancellationRequested)
        {
            return StateForError(ex, account, clock.GetUtcNow(), clock.LocalTimeZone);
        }
    }

    internal static AccountState StateForError(Exception error, Account account, DateTimeOffset now, TimeZoneInfo? zone = null) => error switch
    {
        ParkedException parked => new AccountState.Stale(parked.Last, ThrottledText(parked.Until, zone ?? TimeZoneInfo.Local)),
        CredentialException { Fault: CredentialFault.NotFound } => new AccountState.NotLoggedIn(),
        CredentialException { Fault: CredentialFault.Denied } => new AccountState.Denied(),
        CredentialException { Fault: CredentialFault.RefreshFailed } => new AccountState.NeedsSignIn(),
        CredentialException { Fault: CredentialFault.BadPayload } => new AccountState.Failed("Can't read the saved login"),
        UsageException { Fault: UsageFault.Unauthorized } => account.IsLocal ? new AccountState.NeedsReauth() : new AccountState.NeedsSignIn(),
        UsageException { Fault: UsageFault.RateLimited } => new AccountState.RateLimited(now),
        UsageException usage => new AccountState.Failed(usage.Words(account.Provider.Company())),
        _ => new AccountState.Failed("Couldn't check usage"),
    };

    private void NotifyChanged()
    {
        if (changePosted) return;
        changePosted = true;
        context.Post(_ =>
        {
            changePosted = false;
            Changed?.Invoke();
        }, null);
    }

    private static async Task BestEffort(Task write)
    {
        try { await write; }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    private string ReadSecret(string name) => System.Text.Encoding.UTF8.GetString(secrets.Read(name)).Trim();

    private Task WriteSecret(string name, string value, Func<string, Exception> setupError) => files.Enqueue(() =>
    {
        try { secrets.Write(name, System.Text.Encoding.UTF8.GetBytes(value)); }
        catch (Exception) { throw setupError("Couldn't save the key."); }
    });

    private Task DeleteSecret(string name) => files.Enqueue(() =>
    {
        if (!secrets.Delete(name)) throw new IOException("Couldn't delete the saved key.");
    });

    private Task ChangeSecrets(Func<Task> change)
    {
        var previous = secretChanges;
        var current = RunSecretChange(previous, change);
        secretChanges = Task.WhenAny(current);
        return current;
    }

    private static async Task RunSecretChange(Task previous, Func<Task> change)
    {
        await previous;
        await change();
    }
}
