namespace AgentsMonitor;

public sealed class AnthropicSetupError(string message) : Exception(message);

public sealed partial class AppStore
{
    public AnthropicSpendState AnthropicSpend { get; private set; } = new AnthropicSpendState.Off();
    private DateTimeOffset? anthropicSpendFetchedAt;
    private long anthropicVersion;
    private long anthropicEdit;
    private bool anthropicWritingKey;

    private async Task RefreshAnthropicSpend(DateTimeOffset now, CancellationToken stop, bool force = false)
    {
        if (stopping || anthropicWritingKey) return;
        if (!force && anthropicSpendFetchedAt is { } fetched && Within(AgentsMonitor.AnthropicSpend.PollInterval, fetched, now)) return;
        anthropicSpendFetchedAt = now;
        long version = anthropicVersion;
        var last = LastAnthropicSnapshot;
        string key;
        try
        {
            key = await Task.Run(() => ReadSecret(AgentsMonitor.AnthropicSpend.AdminSecret), stop);
        }
        catch (OperationCanceledException) when (stopping) { return; }
        catch (CredentialException ex) when (ex.Fault == CredentialFault.NotFound)
        {
            if (!stopping && anthropicVersion == version) SetAnthropicSpend(new AnthropicSpendState.Off());
            return;
        }
        catch (Exception)
        {
            if (!stopping && anthropicVersion == version)
                SetAnthropicSpend(new AnthropicSpendState.Failed("Couldn't read the saved Admin key", last));
            return;
        }
        if (stopping || anthropicVersion != version) return;
        if (last is null) SetAnthropicSpend(new AnthropicSpendState.Loading());

        try
        {
            var snapshot = await Task.Run(() => services.AnthropicSpend(key, stop), stop);
            if (!stopping && anthropicVersion == version) SetAnthropicSpend(new AnthropicSpendState.Ok(snapshot));
        }
        catch (OperationCanceledException) when (stopping) { }
        catch (Exception ex)
        {
            if (stopping || anthropicVersion != version) return;
            var usage = ex as UsageException;
            var message = usage is null ? "Couldn't check Anthropic API spend" : AnthropicMessage(usage);
            SetAnthropicSpend(new AnthropicSpendState.Failed(message, last));
            if (usage is not ({ Fault: UsageFault.RateLimited or UsageFault.Unauthorized or UsageFault.Forbidden } or
                { Fault: UsageFault.Http, Status: 404 }))
            {
                anthropicSpendFetchedAt = null;
            }
        }
    }

    public Task RefreshAnthropicSpendNow()
    {
        var now = clock.GetUtcNow();
        return anthropicSpendFetchedAt is { } last && Within(TimeSpan.FromMinutes(1), last, now)
            ? Task.CompletedTask
            : RefreshAnthropicSpend(now, lifetime.Token, force: true);
    }

    internal AnthropicSpendSnapshot? LastAnthropicSnapshot => AnthropicSpend switch
    {
        AnthropicSpendState.Ok ok => ok.Snapshot,
        AnthropicSpendState.Failed failed => failed.Last,
        _ => null,
    };

    internal static string AnthropicMessage(UsageException error) => error switch
    {
        { Fault: UsageFault.Unauthorized } => "Anthropic rejected the Admin key",
        { Fault: UsageFault.Forbidden } => "This key can't read usage — it must be an Admin API key",
        { Fault: UsageFault.Http, Status: 404 } => "Usage analytics isn't available for this organization",
        _ => error.Words("Anthropic"),
    };

    public async Task ConnectAnthropicAdminKey(string key)
    {
        key = key.Trim();
        if (key.Length == 0) throw new AnthropicSetupError("Paste an Admin API key first.");
        if (!key.StartsWith("sk-ant-admin", StringComparison.Ordinal))
            throw new AnthropicSetupError("That's not an Admin API key (they start with sk-ant-admin).");

        long edit = ++anthropicEdit;
        var stop = lifetime.Token;
        AnthropicSpendSnapshot snapshot;
        try
        {
            snapshot = await Task.Run(() => services.AnthropicSpend(key, stop), stop);
        }
        catch (UsageException ex)
        {
            throw new AnthropicSetupError(AnthropicMessage(ex) + ".");
        }

        await ChangeSecrets(async () =>
        {
            if (stopping || edit != anthropicEdit) return;
            anthropicVersion++;
            anthropicSpendFetchedAt = null;
            anthropicWritingKey = true;
            try
            {
                await WriteSecret(AgentsMonitor.AnthropicSpend.AdminSecret, key, message => new AnthropicSetupError(message));
                SetAnthropicSpend(new AnthropicSpendState.Ok(snapshot));
                anthropicSpendFetchedAt = snapshot.FetchedAt;
                await Save();
            }
            finally { anthropicWritingKey = false; }
        });
    }

    public Task DisconnectAnthropicAdminKey()
    {
        anthropicEdit++;
        anthropicVersion++;
        return ChangeSecrets(async () =>
        {
            anthropicVersion++;
            anthropicWritingKey = true;
            try
            {
                SetAnthropicSpend(new AnthropicSpendState.Off());
                anthropicSpendFetchedAt = null;
                try { await Save(); }
                finally { await DeleteSecret(AgentsMonitor.AnthropicSpend.AdminSecret); }  // also when the list can't be saved now: nothing in the app would delete it later
            }
            finally { anthropicWritingKey = false; }
        });
    }

    private void SetAnthropicSpend(AnthropicSpendState state)
    {
        if (AnthropicSpend == state) return;
        AnthropicSpend = state;
        NotifyChanged();
    }
}
