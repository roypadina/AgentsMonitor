namespace AgentsMonitor;

/// <summary>What one read of a sign-in gives: everything a request needs, from the same moment.</summary>
/// <param name="AccountId">OpenAI's `chatgpt-account-id`; null for Claude.</param>
/// <param name="Owner">A short hash of the account the folder belongs to now (from the profile's email or account id): the usage cache keeps it, so a swapped folder never shows the old account's numbers. null when unknown.</param>
public sealed record Credential(string Token, string? AccountId = null, string? Owner = null)
{
    /// <summary>Never the token.</summary>
    public override string ToString() => "credential";
}

/// <summary>Gives the token for a usage check. Implemented by `CredentialStore`; the store and its tests see only this.</summary>
public interface ICredentials
{
    /// <summary>
    /// Throws <see cref="CredentialException"/>, or <see cref="UsageException"/> Unauthorized for a Claude sign-in known to be expired.
    /// <paramref name="after401"/>: the server refused the last token: read the file again and wait for one that is being written.
    /// </summary>
    Task<Credential> For(Account account, bool after401, CancellationToken stop);
}

public enum LoginStatus
{
    /// <summary>Claude Code keeps this sign-in fresh.</summary>
    Live,
    /// <summary>There is one, but its token has run out.</summary>
    Stale,
    None,
}

/// <summary>A Claude Code profile folder.</summary>
public sealed record ClaudeProfile(string Path, string? Email);

/// <summary>
/// What the account sheets and the store need around accounts; the app gives it the store, tests a fake. All on the window's thread.
/// `SetAccounts` returns when the list is on the disk: a new secret is saved before it, an old one deleted after it.
/// </summary>
public interface IAccountList
{
    IReadOnlyList<Account> Accounts { get; }
    /// <summary>Saves the new list; the accounts named in <paramref name="changed"/> got another sign-in, so late answers to them are dropped and they are shown as not checked yet.</summary>
    Task SetAccounts(IReadOnlyList<Account> list, IReadOnlyCollection<Guid> changed);
    Task Refresh();
    /// <summary>One usage read as it would be polled, always from the server, never from the shared cache.</summary>
    Task<AccountState> Probe(Account account);
}

public static class AccountListRules
{
    internal const string NotSaved = "The List of Accounts Isn't Saved Yet";
    internal const string NotSavedText = "Its file can't be written right now: another program is using it, or the disk is full. The change counts, and Agents Monitor tries to save it again at every check.";

    /// <summary>`SetAccounts`, for after a login was stored or before one is deleted: the change is made either way; false when its file could not be written yet.</summary>
    public static async Task<bool> Keep(this IAccountList list, IReadOnlyList<Account> accounts, IReadOnlyCollection<Guid> changed)
    {
        try { await list.SetAccounts(accounts, changed); return true; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }
}
