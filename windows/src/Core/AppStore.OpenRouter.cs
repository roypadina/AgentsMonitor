using System.Collections.Immutable;
using System.Globalization;
using System.Text;

namespace AgentsMonitor;

public sealed class OpenRouterSetupError(string message) : Exception(message);

internal sealed record OpenRouterFetch(
    Seq<OpenRouterKeyUsage>? Listing,
    OpenRouterBalance? Balance,
    string? ManagementError,
    ImmutableDictionary<string, OpenRouterKeyUsage> Pasted,
    ImmutableDictionary<string, string> PastedErrors);

public sealed partial class AppStore
{
    public Seq<OpenRouterKeyConfig> OpenRouterKeys { get; private set; } = [];
    public OpenRouterState OpenRouterState { get; private set; } = new OpenRouterState.Idle();
    public ImmutableDictionary<string, OpenRouterActivityState> OpenRouterActivity { get; private set; } =
        ImmutableDictionary<string, OpenRouterActivityState>.Empty;

    private Seq<SpendRule> spendRules = [];
    public Seq<SpendRule> SpendRules
    {
        get => spendRules;
        set
        {
            value = value.Where(r => double.IsFinite(r.Threshold)).ToSeq();  // JSON has no infinity: the whole state could not be saved
            if (spendRules.Equals(value)) return;
            spendRules = value;
            NotifyChanged();
        }
    }

    private ImmutableDictionary<string, Seq<OpenRouterSample>> openRouterSamples = ImmutableDictionary<string, Seq<OpenRouterSample>>.Empty;
    private OpenRouterSnapshot? lastOpenRouterSnapshot;
    private long openRouterVersion;
    private long managementEdit;
    private bool openRouterWritingManagement;
    internal static readonly TimeSpan ActivityTtl = TimeSpan.FromMinutes(10);

    private Task<OpenRouterFetch?> FetchCurrentOpenRouter(CancellationToken stop)
    {
        var configs = OpenRouterKeys;
        bool management = Settings.OpenRouter.ManagementKeyConfigured;
        return openRouterWritingManagement || (!management && !configs.Any(k => k.Source == KeySource.Pasted))
            ? Task.FromResult<OpenRouterFetch?>(null)
            : Task.Run(() => FetchOpenRouter(configs, management, stop), stop);
    }

    private async Task<OpenRouterFetch?> FetchOpenRouter(Seq<OpenRouterKeyConfig> configs, bool management, CancellationToken stop)
    {
        async Task<(T? Value, string? Error)> Attempt<T>(Func<Task<T>> request, bool isManagement) where T : class
        {
            try { return (await request(), null); }
            catch (Exception ex) when (ex is not OperationCanceledException || !stop.IsCancellationRequested)
            {
                return (null, OpenRouterMessage(ex, isManagement));
            }
        }

        string? managementKey = null;
        string? managementError = null;
        if (management)
        {
            try { managementKey = ReadSecret(OpenRouter.ManagementSecret); }
            catch (Exception ex) when (ex is not OperationCanceledException || !stop.IsCancellationRequested)
            {
                managementError = OpenRouterMessage(ex, management: true);
            }
        }

        var listing = managementKey is null ? null : Attempt(() => services.OpenRouterKeys(managementKey, stop), true);
        var balance = managementKey is null ? null : Attempt(() => services.OpenRouterCredits(managementKey, stop), true);
        var pasted = configs.Where(k => k.Source == KeySource.Pasted).Select(config => Task.Run(async () =>
        {
            var result = await Attempt(() =>
            {
                if (OpenRouter.PastedGuid(config.Id) is not { } id) throw new CredentialException(CredentialFault.NotFound);
                return services.OpenRouterKey(ReadSecret(OpenRouter.PastedSecret(id)), config.Id, stop);
            }, false);
            return (config.Id, result.Value, result.Error);
        }, stop)).ToArray();

        Seq<OpenRouterKeyUsage>? listed = null;
        OpenRouterBalance? credits = null;
        if (listing is not null && balance is not null)
        {
            var first = await Task.WhenAny(listing, balance);
            await Task.WhenAll(listing, balance);
            var listingResult = await listing;
            var balanceResult = await balance;
            listed = listingResult.Value;
            credits = balanceResult.Value;
            managementError = first == listing
                ? listingResult.Error ?? balanceResult.Error
                : balanceResult.Error ?? listingResult.Error;
        }
        var keyResults = await Task.WhenAll(pasted);
        return new(listed, credits, managementError,
            keyResults.Where(r => r.Value is not null).ToImmutableDictionary(r => r.Id, r => r.Value!, StringComparer.Ordinal),
            keyResults.Where(r => r.Error is not null).ToImmutableDictionary(r => r.Id, r => r.Error!, StringComparer.Ordinal));
    }

    internal static string OpenRouterMessage(Exception error, bool management) => error switch
    {
        UsageException { Fault: UsageFault.Unauthorized } => management
            ? "Management key expired — paste a new one in Settings" : "Key rejected — paste a new one in Settings",
        UsageException { Fault: UsageFault.Forbidden } => management
            ? "That's not a management key — paste a management key in Settings" : "Key rejected — paste a new one in Settings",
        UsageException usage => usage.Words("OpenRouter"),
        _ => management ? "Can't read the management key — paste it again in Settings" : "Can't read this key — paste it again in Settings",
    };

    public async Task LoadOpenRouterActivity(string keyId, DateTimeOffset? now = null)
    {
        if (stopping || openRouterWritingManagement || !Settings.OpenRouter.ManagementKeyConfigured ||
            !OpenRouterKeys.Any(k => k.Id == keyId && k.Source == KeySource.Managed)) return;
        var at = now ?? clock.GetUtcNow();
        var previous = OpenRouterActivity.GetValueOrDefault(keyId);
        if (previous is OpenRouterActivityState.Loading ||
            previous is OpenRouterActivityState.Ok ok && Within(ActivityTtl, ok.Activity.FetchedAt, at)) return;
        if (previous is not OpenRouterActivityState.Ok) SetActivity(keyId, new OpenRouterActivityState.Loading());

        long version = openRouterVersion;
        var stop = lifetime.Token;
        OpenRouterActivityState state;
        try
        {
            var activity = await Task.Run(() => services.OpenRouterActivity(ReadSecret(OpenRouter.ManagementSecret), keyId, stop), stop);
            state = new OpenRouterActivityState.Ok(activity);
        }
        catch (OperationCanceledException) when (stopping) { return; }
        catch (Exception ex)
        {
            state = previous is OpenRouterActivityState.Ok ? previous : new OpenRouterActivityState.Failed(OpenRouterMessage(ex, management: true));
        }
        if (!stopping && version == openRouterVersion && HasManagedKey(keyId)) SetActivity(keyId, state);
    }

    private void SetActivity(string id, OpenRouterActivityState state)
    {
        if (OpenRouterActivity.GetValueOrDefault(id) == state) return;
        OpenRouterActivity = OpenRouterActivity.SetItem(id, state);
        NotifyChanged();
    }

    private void InvalidateOpenRouter(bool clearActivity = false)
    {
        openRouterVersion++;
        DropActivity(OpenRouterActivity.Where(p => clearActivity || p.Value is OpenRouterActivityState.Loading || !HasManagedKey(p.Key)).Select(p => p.Key));
    }

    private bool HasManagedKey(string id) => OpenRouterKeys.Any(k => k.Id == id && k.Source == KeySource.Managed);

    private void DropActivity(IEnumerable<string> ids)
    {
        var activity = OpenRouterActivity.RemoveRange(ids);
        if (activity == OpenRouterActivity) return;
        OpenRouterActivity = activity;
        NotifyChanged();
    }

    internal void ApplyOpenRouter(OpenRouterFetch? fetch, DateTimeOffset now)
    {
        if (openRouterWritingManagement) return;
        if (!OpenRouterConfigured)
        {
            SetOpenRouterState(new OpenRouterState.Idle());
            return;
        }
        if (fetch is null) return;
        if (!Settings.OpenRouter.ManagementKeyConfigured)
            fetch = fetch with { Listing = null, Balance = null, ManagementError = null };

        var configs = MergedConfigs(OpenRouterKeys, fetch.Listing)
            .Select(c => fetch.Pasted.TryGetValue(c.Id, out var fresh) ? c with { LastLabel = fresh.Label } : c).ToSeq();
        if (!configs.Equals(OpenRouterKeys))
        {
            bool keySetChanged = !configs.Select(c => c.Id).ToHashSet(StringComparer.Ordinal).SetEquals(OpenRouterKeys.Select(c => c.Id));
            OpenRouterKeys = configs;
            if (keySetChanged) DropActivity(OpenRouterActivity.Keys.Where(id => !HasManagedKey(id)));
            NotifyChanged();
            _ = BestEffort(Save());
        }

        var listed = FirstById(fetch.Listing ?? []);
        var previous = FirstById(lastOpenRouterSnapshot?.Keys ?? []);
        var keys = new List<OpenRouterKeyUsage>();
        foreach (var config in configs)
        {
            if ((listed.GetValueOrDefault(config.Id) ?? fetch.Pasted.GetValueOrDefault(config.Id)) is { } fresh)
            {
                keys.Add(fresh);
                continue;
            }
            var error = config.Source == KeySource.Managed ? fetch.ManagementError : fetch.PastedErrors.GetValueOrDefault(config.Id);
            if (error is null) continue;
            var failed = previous.GetValueOrDefault(config.Id) ??
                new OpenRouterKeyUsage { Id = config.Id, Name = config.LastName, Label = config.LastLabel ?? "" };
            keys.Add(failed with { Error = error });
        }

        if (fetch.Listing is null && fetch.Balance is null && fetch.Pasted.Count == 0)
        {
            var error = fetch.ManagementError ?? configs.Select(c => fetch.PastedErrors.GetValueOrDefault(c.Id)).OfType<string>().FirstOrDefault()
                ?? "Couldn't check OpenRouter";
            SetOpenRouterState(PreservingOpenRouter(new OpenRouterState.Failed(error), lastOpenRouterSnapshot));
            return;
        }

        var snapshot = new OpenRouterSnapshot(keys.ToSeq(), fetch.Balance, fetch.ManagementError, now);
        lastOpenRouterSnapshot = snapshot;
        SetOpenRouterState(new OpenRouterState.Ok(snapshot));

        var cutoff = Json.Epoch(now.AddDays(-OpenRouterHistory.KeepDays));
        var samples = new List<OpenRouterSample>();
        foreach (var key in keys.Where(k => k.Error is null))
        {
            var history = openRouterSamples.GetValueOrDefault(key.Id) ?? [];
            if (history.LastOrDefault()?.T > Json.Epoch(now))  // the clock was set back
                openRouterSamples = openRouterSamples.SetItem(key.Id, history = history.Where(s => s.T <= Json.Epoch(now)).ToSeq());
            if (!ShouldSample(history.LastOrDefault(), key.Usage, now)) continue;
            var sample = new OpenRouterSample(Json.Epoch(now), key.Id, key.Usage);
            samples.Add(sample);
            openRouterSamples = openRouterSamples.SetItem(key.Id, history.Append(sample).Where(s => s.T >= cutoff).ToSeq());
        }
        if (samples.Count > 0) _ = BestEffort(files.Enqueue(() => openRouterHistory.Append(samples)));

        var names = configs.ToDictionary(c => c.Id, c => c.DisplayName, StringComparer.Ordinal);
        var alerts = alertEngine.EvaluateSpendRules(SpendRules, snapshot, id => names.GetValueOrDefault(id, "OpenRouter key"),
            (id, window) => RollingSpent(id, window, now), now);
        Announce(alerts, OpenRouterAccount);
    }

    private void SetOpenRouterState(OpenRouterState state)
    {
        if (OpenRouterState == state) return;
        OpenRouterState = state;
        NotifyChanged();
    }

    internal static OpenRouterState PreservingOpenRouter(OpenRouterState state, OpenRouterSnapshot? last) =>
        state is OpenRouterState.Failed failed && last is not null ? new OpenRouterState.Stale(last, failed.Message) : state;

    private static Dictionary<string, OpenRouterKeyUsage> FirstById(Seq<OpenRouterKeyUsage> keys)
    {
        var byId = new Dictionary<string, OpenRouterKeyUsage>(StringComparer.Ordinal);
        foreach (var key in keys) byId.TryAdd(key.Id, key);
        return byId;
    }

    internal static Seq<OpenRouterKeyConfig> MergedConfigs(Seq<OpenRouterKeyConfig> existing, Seq<OpenRouterKeyUsage>? listing)
    {
        if (listing is null) return existing;
        var listed = FirstById(listing);
        var merged = new List<OpenRouterKeyConfig>();
        foreach (var config in existing)
        {
            if (config.Source != KeySource.Managed) merged.Add(config);
            else if (listed.TryGetValue(config.Id, out var row)) merged.Add(config with { LastName = row.Name, LastLabel = row.Label });
        }
        var seen = merged.Select(k => k.Id).ToHashSet(StringComparer.Ordinal);
        foreach (var row in listing)
        {
            if (seen.Add(row.Id))
                merged.Add(new OpenRouterKeyConfig { Id = row.Id, Source = KeySource.Managed, LastName = row.Name, LastLabel = row.Label });
        }
        return merged.ToSeq();
    }

    internal static bool ShouldSample(OpenRouterSample? last, double usage, DateTimeOffset now) =>
        last is null || Json.Epoch(now) - last.T >= (usage == last.U ? OpenRouterHistory.FlatGap : OpenRouterHistory.MinGap).TotalSeconds;

    internal Account OpenRouterAccount => new()
    {
        Id = OpenRouter.AlertAccountId, Name = "OpenRouter", Kind = new AccountKind.Remote(), Provider = Provider.OpenRouter,
        DesktopAlerts = Settings.OpenRouter.DesktopAlerts, NtfyEnabled = Settings.OpenRouter.NtfyEnabled,
        NtfyTopicOverride = Settings.OpenRouter.NtfyTopicOverride, Placement = Placement.Hidden,
    };

    internal void SetOpenRouterStateForTesting(OpenRouterState state)
    {
        SetOpenRouterState(state);
        if (state is OpenRouterState.Ok ok) lastOpenRouterSnapshot = ok.Snapshot;
    }

    public async Task ConnectManagementKey(string key)
    {
        key = key.Trim();
        if (key.Length == 0) throw new OpenRouterSetupError("Paste a management key first.");
        long edit = ++managementEdit;
        var stop = lifetime.Token;
        try
        {
            await Task.Run(() => services.OpenRouterCredits(key, stop), stop);
        }
        catch (UsageException ex) when (ex.Fault == UsageFault.Forbidden)
        {
            throw new OpenRouterSetupError("That's a regular API key, not a management key.");
        }
        catch (UsageException ex) when (ex.Fault == UsageFault.Unauthorized)
        {
            throw new OpenRouterSetupError("OpenRouter rejected this key.");
        }
        catch (UsageException ex)
        {
            throw new OpenRouterSetupError(ex.Words("OpenRouter") + ".");
        }

        bool saved = false;
        await ChangeSecrets(async () =>
        {
            if (stopping || edit != managementEdit) return;
            openRouterWritingManagement = true;
            InvalidateOpenRouter();
            try
            {
                await WriteSecret(OpenRouter.ManagementSecret, key, message => new OpenRouterSetupError(message));
                InvalidateOpenRouter(clearActivity: true);
                ForgetManagedNumbers();
                Settings = Settings with { OpenRouter = Settings.OpenRouter with { ManagementKeyConfigured = true } };
                await Save();
                saved = true;
            }
            finally { openRouterWritingManagement = false; }
        });
        if (saved) await Refresh(force: true);
    }

    /// <summary>The next management key may be another organisation's: its balance and keys must not come back as old numbers.</summary>
    private void ForgetManagedNumbers()
    {
        if (lastOpenRouterSnapshot is not { } last) return;
        var pasted = last.Keys.Where(k => OpenRouter.PastedGuid(k.Id) is not null).ToSeq();
        lastOpenRouterSnapshot = pasted.Count == 0 ? null : last with { Keys = pasted, Balance = null, ManagementError = null };
    }

    public Task DisconnectManagementKey()
    {
        managementEdit++;
        InvalidateOpenRouter(clearActivity: true);
        return ChangeSecrets(async () =>
        {
            var remaining = OpenRouterKeys.Where(k => k.Source != KeySource.Managed).ToSeq();
            if (!remaining.Equals(OpenRouterKeys))
            {
                OpenRouterKeys = remaining;
                NotifyChanged();
            }
            Settings = Settings with { OpenRouter = Settings.OpenRouter with { ManagementKeyConfigured = false } };
            ForgetManagedNumbers();
            if (!OpenRouterConfigured) SetOpenRouterState(new OpenRouterState.Idle());
            try { await Save(); }
            finally { await DeleteSecret(OpenRouter.ManagementSecret); }  // also when the list can't be saved now: nothing in the app would delete it later
        });
    }

    public async Task AddPastedKey(string secret, string? nickname, CancellationToken cancel = default)
    {
        secret = secret.Trim();
        if (secret.Length == 0) throw new OpenRouterSetupError("Paste a key first.");
        var uuid = Guid.NewGuid();
        string id = OpenRouter.PastedId(uuid);
        var stop = lifetime.Token;
        OpenRouterKeyUsage usage;
        try
        {
            usage = await Task.Run(() => services.OpenRouterKey(secret, id, stop), stop);
        }
        catch (UsageException ex) when (ex.Fault is UsageFault.Unauthorized or UsageFault.Forbidden)
        {
            throw new OpenRouterSetupError("OpenRouter rejected this key.");
        }
        catch (UsageException ex)
        {
            throw new OpenRouterSetupError(ex.Words("OpenRouter") + ".");
        }

        await ChangeSecrets(async () =>
        {
            if (stopping) return;
            cancel.ThrowIfCancellationRequested();  // the sheet was closed during the check
            await WriteSecret(OpenRouter.PastedSecret(uuid), secret, message => new OpenRouterSetupError(message));
            OpenRouterKeys = OpenRouterKeys.Append(new OpenRouterKeyConfig
            {
                Id = id, Source = KeySource.Pasted, Nickname = TrimmedOrNull(nickname), LastName = usage.Name, LastLabel = usage.Label,
            }).ToSeq();
            InvalidateOpenRouter();
            NotifyChanged();
            await Save();
        });
        await Refresh(force: true);
    }

    public Task RemoveKey(string id) => ChangeSecrets(async () =>
    {
        var key = OpenRouterKeys.FirstOrDefault(k => k.Id == id);
        if (key is null) return;
        if (key.Source == KeySource.Managed)
        {
            await SetPlacement(Placement.Hidden, id);
            return;
        }
        OpenRouterKeys = OpenRouterKeys.Where(k => k.Id != id).ToSeq();
        InvalidateOpenRouter();
        NotifyChanged();
        try { await Save(); }
        finally { if (OpenRouter.PastedGuid(id) is { } uuid) await DeleteSecret(OpenRouter.PastedSecret(uuid)); }
    });

    public Task SetPlacement(Placement placement, string keyId) => SetPlacement(placement, [new KeyRef(KeyProvider.OpenRouter, keyId)]);

    public Task SetNickname(string? nickname, string keyId)
    {
        if (OpenRouterKeys.All(k => k.Id != keyId)) return Task.CompletedTask;
        string? trimmed = TrimmedOrNull(nickname);
        UpdateOpenRouterKeys(OpenRouterKeys.Select(k => k.Id == keyId ? k with { Nickname = trimmed } : k).ToSeq());
        return Save();
    }

    private static string? TrimmedOrNull(string? text) => text?.Trim() is { Length: > 0 } value ? value : null;

    private void UpdateOpenRouterKeys(Seq<OpenRouterKeyConfig> keys)
    {
        if (OpenRouterKeys.Equals(keys)) return;
        OpenRouterKeys = keys;
        NotifyChanged();
    }

    public Task MoveKeys(IReadOnlyCollection<int> offsets, int destination)
    {
        UpdateOpenRouterKeys(Move(OpenRouterKeys, offsets, destination));
        return Save();
    }

    public Task SetPlacement(Placement placement, Guid accountId) => Accounts.Any(a => a.Id == accountId)
        ? SetAccounts(Accounts.Select(a => a.Id == accountId ? a with { Placement = placement } : a).ToSeq(), [])
        : Task.CompletedTask;

    public Task RenameAccount(Guid id, string name) => TrimmedOrNull(name) is { } trimmed && Accounts.Any(a => a.Id == id)
        ? SetAccounts(Accounts.Select(a => a.Id == id ? a with { Name = trimmed } : a).ToSeq(), [])
        : Task.CompletedTask;

    public Seq<Account> PanelAccounts => Accounts.Where(a => a.Placement.ShowsInPopover()).ToSeq();
    public Seq<Account> MoreAccounts => Accounts.Where(a => a.Placement == Placement.More).ToSeq();
    public Seq<OpenRouterKeyConfig> PanelKeys => OpenRouterKeys.Where(k => k.Placement.ShowsInPopover()).ToSeq();
    public Seq<OpenRouterKeyConfig> MoreKeys => OpenRouterKeys.Where(k => k.Placement.ShowsOnMore()).ToSeq();
    public int HiddenKeyCount => OpenRouterKeys.Count(k => k.Placement == Placement.Hidden);
    public bool OpenRouterConfigured => Settings.OpenRouter.ManagementKeyConfigured || OpenRouterKeys.Count > 0;
    public bool ShowsMoreEntry => OpenRouterConfigured || MoreAccounts.Count > 0;
    public OpenRouterSnapshot? OpenRouterSnapshot => OpenRouterState.Numbers;

    public OpenRouterKeyUsage? KeyUsage(string id) => OpenRouterSnapshot?.Keys.FirstOrDefault(k => k.Id == id);

    public int? OpenRouterPercent(string id)
    {
        if (KeyUsage(id) is not { Error: null } usage) return null;
        if (usage.CapPercent is { } cap) return cap;
        var ratio = SpendRules.Where(r => r.Enabled && r.Kind == SpendRuleKind.Spend && r.Threshold > 0 &&
            (r.Scope is SpendScope.EachKey || r.Scope is SpendScope.Key key && key.Id == id))
            .Select(r => RollingSpent(id, r.Window) / r.Threshold * 100).Max();
        return ratio is { } value ? Math.Clamp(Json.Rounded(value), 0, 100) : null;
    }

    public double? RollingSpent(string id, SpendWindow window, DateTimeOffset? now = null)
    {
        if (KeyUsage(id) is not { } usage) return null;
        return window.IsRolling()
            ? OpenRouterHistory.Spent(openRouterSamples.GetValueOrDefault(id) ?? [], window.Start(now ?? clock.GetUtcNow()), usage.Usage, window.MaxSampleGap())?.Usd
            : usage.Spend(window);
    }

    public static string OpenRouterSummary(OpenRouterState state, int keyCount, bool showBalance = true)
    {
        static string Short(string error)
        {
            string clause = error.Split(" — ", 2, StringSplitOptions.None)[0];
            return clause.Length == 0 ? clause : char.ToLowerInvariant(clause[0]) + clause[1..];
        }

        if (state is OpenRouterState.Failed failed) return Short(failed.Message);
        if (state.Numbers is not { } snapshot) return "checking…";
        if (snapshot.ManagementError is { } error) return Short(error);
        var parts = new List<string>();
        if (showBalance && snapshot.Balance is { } balance) parts.Add($"balance {OpenRouter.FormatUsd(balance.Usd)}");
        if (keyCount > 0) parts.Add(keyCount == 1 ? "1 key" : FormattableString.Invariant($"{keyCount} keys"));
        return string.Join(" · ", parts);
    }

    public static ImmutableDictionary<string, string> OpenRouterTags(IReadOnlyList<OpenRouterKeyConfig> keys)
    {
        var tags = keys.ToImmutableDictionary(k => k.Id,
            k => "o" + string.Concat(k.DisplayName.EnumerateRunes().Where(Rune.IsNumber)), StringComparer.Ordinal);
        return tags.Values.Distinct(StringComparer.Ordinal).Count() == keys.Count ? tags :
            keys.Select((k, i) => KeyValuePair.Create(k.Id, "o" + (i + 1).ToString(CultureInfo.InvariantCulture)))
                .ToImmutableDictionary(StringComparer.Ordinal);
    }

    public Seq<string> OpenRouterTrayTexts
    {
        get
        {
            if (OpenRouterState is OpenRouterState.Stale stale && clock.GetUtcNow() - stale.Snapshot.FetchedAt >= TrayMaxAge ||
                OpenRouterSnapshot is not { } snapshot) return [];
            var shown = OpenRouterKeys.Where(k => k.Placement.ShowsInMenuBar()).ToSeq();
            var tags = shown.Count == 1 && TrayAccounts.Count == 0 ? ImmutableDictionary<string, string>.Empty : OpenRouterTags(shown);
            var texts = new List<string>();
            foreach (var config in shown)
            {
                if (KeyUsage(config.Id) is not { Error: null } usage) continue;
                var value = OpenRouterPercent(config.Id) is { } percent
                    ? FormattableString.Invariant($"{percent}%") : OpenRouter.FormatUsdCompact(usage.UsageDaily);
                texts.Add(tags.TryGetValue(config.Id, out var tag) ? $"{tag} {value}" : value);
            }
            if (Settings.OpenRouter.BalancePlacement.ShowsInMenuBar() && snapshot.Balance is { } balance)
                texts.Add(OpenRouter.Money(balance.Usd, 0));
            return texts.ToSeq();
        }
    }
}
