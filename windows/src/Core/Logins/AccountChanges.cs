using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>What a folder row of "Add Claude Account" shows.</summary>
public enum RowAction { Added, Spinner, Add, SignIn }

/// <summary>What a row's Add does.</summary>
public abstract record AddPlan(Account Account)
{
    public sealed record Add(Account Account) : AddPlan(Account);
    public sealed record AskWhich(Account Account, Seq<Guid> Candidates) : AddPlan(Account);
}

/// <summary>What switching an own login to a folder's Claude Code login does, by that folder's login status.</summary>
public abstract record ConvertPlan
{
    public sealed record Refuse : ConvertPlan;
    public sealed record Confirm(bool StaleWarning) : ConvertPlan;
}

/// <summary>
/// Everything the account sheets do to the list and the saved logins: the sheets draw and call. A new secret is saved before the list, an old one
/// deleted after it. On the window's thread. `note`: the words for a failed check (`Words.CompactNote`).
/// </summary>
public sealed class AccountChanges(AppHome home, LoginFiles files, ClaudeProfiles profiles, CredentialStore credentials, IAccountList list, IQuestions questions,
    Func<Account, AccountState, string?> note)
{
    // Add

    /// <summary>"Other Folder…": the row for a profile folder outside `~\.claude*`; null when it was refused, with the reason told.</summary>
    public async Task<ClaudeProfile?> OtherFolder(string path) => await Refused(path) ? null : await profiles.Profile(path);

    public async Task AddLocal(ClaudeProfile profile)
    {
        var plan = PlanAdd(profile, list.Accounts);
        AccountChoice choice = new AccountChoice.NewAccount();
        if (plan is AddPlan.AskWhich which)
            choice = await SignInFlow.ChooseAccount(questions, profile.Email, [.. list.Accounts.Where(a => which.Candidates.Contains(a.Id))], adding: true);
        if (ApplyAdd(plan, choice, list.Accounts, profile.Email) is not { } after) return;
        await list.SetAccounts(after, choice is AccountChoice.NewAccount ? [plan.Account.Id] : []);
        _ = list.Refresh();
    }

    public async Task AddCodex(string path)
    {
        if (await Refused(path)) return;
        if (await profiles.CodexAccount(path) is not { } account)
        {
            await questions.Tell("No Codex login found there", "That folder has no readable auth.json with a ChatGPT token — pick the directory Codex uses as CODEX_HOME, and run `codex login` in it first. An api-key-only login has no usage to report.");
            return;
        }
        await Append(account);
    }

    /// <summary>One check, then the account is added; null when it worked, else what to do.</summary>
    public async Task<string?> AddGemini()
    {
        var account = profiles.GeminiAccount();
        var state = await list.Probe(account);
        if (state is not AccountState.Ok) return note(account, state) ?? "Not available right now. Try again in a moment";
        if (list.Accounts.All(a => a.Provider != Provider.Gemini)) await Append(account);
        return null;
    }

    private async Task Append(Account account)
    {
        await list.SetAccounts([.. list.Accounts, account], [account.Id]);
        _ = list.Refresh();
    }

    private async Task<bool> Refused(string path)
    {
        if (!await Task.Run(() => Paths.LeadsToWsl(path))) return false;
        await questions.Tell("Can't Use That Folder", Paths.WslRefusal);
        return true;
    }

    // Change

    /// <summary>
    /// Own login → the login Claude Code keeps in a folder. Same account id, so history, alert memory and settings stay. The switch happens only if
    /// one usage read through that folder's login works; the account's own login is kept until the account is removed.
    /// </summary>
    public async Task UseClaudeCodeLogin(Account account, string path)
    {
        if (await Refused(path)) return;
        var status = await profiles.Status(path);
        var email = await profiles.Email(path, look: true);
        var folder = Paths.Short(path, home);
        if (PlanConvert(status) is not ConvertPlan.Confirm confirm)
        {
            await questions.Tell($"No Claude Code Login in {folder}", $"That profile runs on a setup-token or API key, or isn't signed in. Keep Agents Monitor's own login for “{account.Name}”.");
            return;
        }
        if (!await questions.Ask($"Use Claude Code's Login for “{account.Name}”?",
            $"Agents Monitor will read the login Claude Code keeps in {folder}{(email is null ? "" : $" ({email})")}, and check it once. If the check fails, “{account.Name}” keeps its own login. History and settings stay."
                + (confirm.StaleWarning ? "\n\nClaude Code hasn't refreshed that login lately, so the check may fail." : ""), "Use Claude Code's Login")) return;
        if (Current(account.Id) is not { IsLocal: false } current) return;
        files.Forget(ClaudeProfiles.LoginFile(path));  // the check is of what is in the file now
        var state = await list.Probe(Converted(current, path));
        if (!ConvertAfterProbe(state))
        {
            await questions.Tell($"Claude Code's Login in {folder} Didn't Work", state is AccountState.RateLimited
                ? $"Usage is throttled right now, so the check couldn't finish. Try again in a few minutes. “{account.Name}” keeps its own login."
                : $"{note(current, state) ?? "couldn't check usage right now"}. “{account.Name}” keeps its own login.");
            return;
        }
        // The check took time: the folder may have another sign-in than the one agreed to, the account may be gone or changed.
        if (!string.Equals(await profiles.Email(path, look: true), email, StringComparison.OrdinalIgnoreCase))
        {
            await questions.Tell($"The Login in {folder} Changed", $"Someone else signed in there during the check. “{account.Name}” keeps its own login.");
            return;
        }
        if (Current(account.Id) is not { IsLocal: false }) return;
        await list.SetAccounts([.. list.Accounts.Select(a => a.Id == account.Id ? Converted(a, path) : a)], [account.Id]);
        _ = list.Refresh();
    }

    /// <summary>
    /// The pasted login of a new account (`accountId` null) or for one that is there. null when it is saved, else the error for the sheet, with
    /// nothing overwritten.
    /// </summary>
    public async Task<string?> SavePasted(Guid? accountId, string pasted, CancellationToken cancel = default)
    {
        var login = Json.Parse(pasted) as JsonObject;
        if (Json.Str(Json.Obj(login, "claudeAiOauth"), "accessToken") is not { Length: > 0 })
            return "That doesn't look like Claude Code credentials JSON (missing claudeAiOauth.accessToken).";
        // It would work for some hours and could not renew itself, in place of a login that can.
        if (accountId is not null && CredentialStore.LoginOnly(login) is null)
            return "That login can't renew itself (missing claudeAiOauth.refreshToken), so the saved one was kept.";
        if (await FolderOf(Json.Str(Json.Obj(login, "claudeAiOauth"), "accessToken")!) is { } mine)
            return $"That is the login Claude Code uses in {Paths.Short(mine, home)} on this PC. Two programs can't share one login: add that folder instead.";
        // One login renews itself once: a second account with it would sign out the first.
        if (await credentials.HolderOf(login!, list.Accounts.Where(a => a is { Provider: Provider.Claude, Kind: AccountKind.Remote }).Select(a => a.Id)) is { } holder && holder != accountId)
            return $"That login is already saved for “{Current(holder)?.Name}”.";
        var id = accountId ?? Guid.NewGuid();
        bool Gone() => accountId is not null && Current(id) is null;
        if (Gone() || cancel.IsCancellationRequested) return null;  // from here on it is saved
        try { await credentials.Store(login!, id, replacing: accountId is not null); }
        catch (CredentialException) { return "Save failed: the login's file can't be written"; }
        if (Gone())  // removed while the login was being stored
        {
            await credentials.Remove(id);
            return null;
        }
        if (!await list.Keep(SavedList(accountId, id, list.Accounts), [id])) await questions.Tell(AccountListRules.NotSaved, AccountListRules.NotSavedText);
        _ = list.Refresh();
        return null;
    }

    /// <summary>The profile folder on this PC that holds this very login. Renewing a copy of it would sign Claude Code out there.</summary>
    private async Task<string?> FolderOf(string token)
    {
        var folders = (await profiles.Discover()).Select(p => p.Path).Concat(profiles.Chosen()).Concat(list.Accounts.Where(a => a.Provider == Provider.Claude).Select(a => a.LocalPath).OfType<string>());
        foreach (var folder in folders.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            try { if ((await profiles.Login(folder, false, default))?.Token == token) return folder; }
            catch (CredentialException) { }  // can't be read: nothing to compare with
        }
        return null;
    }

    public async Task Rename(Guid id, string name)
    {
        if (CanRename(name)) await list.SetAccounts([.. list.Accounts.Select(a => a.Id == id ? a with { Name = name.Trim() } : a)], []);
    }

    /// <summary>
    /// After a question, as the Delete key is close at hand here. Also deletes the login the app stored for a Claude account (own, or one converted to
    /// a Claude Code login, which keeps it). Never Claude Code's or Codex's.
    /// </summary>
    public async Task Remove(Account account)
    {
        if (!await questions.Ask($"Remove “{account.Name}”?", account.IsLocal
            ? "It leaves the panel and the tray. Its sign-in on this PC stays, so you can add it again."
            : "Agents Monitor also deletes the login it keeps for this account. To add it again, you sign in again.", "Remove", danger: !account.IsLocal)) return;
        if (Current(account.Id) is null) return;
        var saved = await list.Keep([.. list.Accounts.Where(a => a.Id != account.Id)], [account.Id]);
        // Also when the list can't be saved now: an account without its login is safer than a login without an account.
        var gone = account.Provider != Provider.Claude || await credentials.Remove(account.Id);
        if (!saved) await questions.Tell(AccountListRules.NotSaved, AccountListRules.NotSavedText);
        if (!gone)
            await questions.Tell($"“{account.Name}” Is Removed, Its Login Is Not", "The saved login's file can't be deleted right now. It stays encrypted for your Windows account.");
    }

    private Account? Current(Guid id) => list.Accounts.FirstOrDefault(a => a.Id == id);

    // Rules

    public static bool CanRename(string name) => name.Trim() != "";

    public static string LoginLabel(Account account) => account.Kind is AccountKind.Remote ? "Own login"
        : account.Provider switch { Provider.Gemini => "Antigravity tool", Provider.Codex => "Codex login", _ => "Claude Code login" };

    /// <summary>The paste box. Not for a Claude Code login: pasting this PC's own folder login would make two refreshers share one login.</summary>
    public static bool PasteOffered(Account? account) => account is not { IsLocal: true };

    /// <summary>What a folder row shows, left to right; `status` null = still being read.</summary>
    public static IReadOnlyList<RowAction> RowActions(LoginStatus? status, bool added) => added ? [RowAction.Added] : status switch
    {
        null => [RowAction.Spinner],
        LoginStatus.Live => [RowAction.Add],
        LoginStatus.Stale => [RowAction.Add, RowAction.SignIn],  // an idle /login profile and a setup-token profile look the same
        _ => [RowAction.SignIn],
    };

    /// <summary>Already monitored: same folder, or a Claude account under the same login email.</summary>
    public static bool IsAdded(ClaudeProfile profile, IReadOnlyList<Account> accounts, IReadOnlyDictionary<Guid, string> accountEmails) =>
        accounts.Any(a => a.Provider == Provider.Claude && (a.LocalPath is { } path && Paths.Same(path, profile.Path)
            || profile.Email is { } email && new[] { a.Name, a.LoginEmail, accountEmails.GetValueOrDefault(a.Id) }.Any(e => email.Equals(e, StringComparison.OrdinalIgnoreCase))));

    public static Account NewLocalAccount(ClaudeProfile profile) => new() { Name = profile.Email ?? Paths.Name(profile.Path), Kind = new AccountKind.Local(profile.Path) };

    /// <summary>A plain add, unless own logins with an unknown email exist and the folder has an email to name in the question.</summary>
    public static AddPlan PlanAdd(ClaudeProfile profile, IReadOnlyList<Account> accounts)
    {
        var account = NewLocalAccount(profile);
        var unclaimed = SignInFlow.UnclaimedOwnLogins(accounts);
        return profile.Email is null || unclaimed.Count == 0 ? new AddPlan.Add(account) : new AddPlan.AskWhich(account, unclaimed.Select(a => a.Id).ToSeq());
    }

    /// <summary>The list after the answer; null = Cancel. An existing own login keeps its login and only learns the folder's email.</summary>
    public static IReadOnlyList<Account>? ApplyAdd(AddPlan plan, AccountChoice choice, IReadOnlyList<Account> accounts, string? email) => (plan, choice) switch
    {
        (_, AccountChoice.Cancel) => null,
        (AddPlan.AskWhich, AccountChoice.Existing e) => [.. accounts.Select(a => a.Id == e.Id ? a with { LoginEmail = email } : a)],
        _ => [.. accounts, plan.Account],
    };

    public static ConvertPlan PlanConvert(LoginStatus status) => status == LoginStatus.None ? new ConvertPlan.Refuse() : new ConvertPlan.Confirm(status == LoginStatus.Stale);

    /// <summary>Only a good read says the folder's login works.</summary>
    public static bool ConvertAfterProbe(AccountState state) => state is AccountState.Ok;

    /// <summary>The account moved to the folder (same id and settings).</summary>
    public static Account Converted(Account account, string path) => account with { Kind = new AccountKind.Local(path) };

    /// <summary>The list after a pasted login is saved: a new own login, or that account turned into an own login (its stored login is the one read).</summary>
    public static IReadOnlyList<Account> SavedList(Guid? replaced, Guid id, IReadOnlyList<Account> accounts) => replaced is null
        ? [.. accounts, new Account { Id = id, Name = "Claude Account (other computer)", Kind = new AccountKind.Remote() }]
        : [.. accounts.Select(a => a.Id == id ? a with { Kind = new AccountKind.Remote() } : a)];
}
