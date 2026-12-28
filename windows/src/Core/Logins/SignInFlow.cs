namespace AgentsMonitor;

/// <summary>
/// The questions around accounts, as message boxes that come to the front: a sign-in ends with the browser in front. The words come from here;
/// the app only draws them.
/// </summary>
public interface IQuestions
{
    /// <summary>A list to pick from, the first one selected, "Continue" and "Cancel". The picked place, null = Cancel. Names can repeat.</summary>
    Task<int?> Choose(string title, string text, IReadOnlyList<string> options);
    /// <summary>`yes` is the button that does it, beside "Cancel". `danger`: it can't be undone, so Enter cancels.</summary>
    Task<bool> Ask(string title, string text, string yes, bool danger = false);
    /// <summary>Only "OK".</summary>
    Task Tell(string title, string text);
    /// <summary>Whether Agents Monitor is the app in front.</summary>
    bool InFront { get; }
}

/// <summary>The user's answer to the "which account" question.</summary>
public abstract record AccountChoice
{
    public sealed record Cancel : AccountChoice;
    public sealed record NewAccount : AccountChoice;
    public sealed record Existing(Guid Id) : AccountChoice;
    private AccountChoice() { }
}

/// <summary>What a finished sign-in does to the account list.</summary>
public abstract record SignInPlan
{
    public sealed record Append(Account Account) : SignInPlan;
    public sealed record Replace(Guid Id, string? LoginEmail) : SignInPlan;
    public sealed record ConfirmThenReplace(Guid Id, string? LoginEmail, string AccountName) : SignInPlan;
    /// <summary>Ask whether the login is the new account or one of the candidates'; resolved before anything is stored.</summary>
    public sealed record AskWhich(Account Account, Seq<Guid> Candidates) : SignInPlan;
    private SignInPlan() { }

    public Guid AccountId => this switch
    {
        Append a => a.Account.Id,
        AskWhich a => a.Account.Id,
        Replace r => r.Id,
        ConfirmThenReplace r => r.Id,
        _ => throw new InvalidOperationException(),
    };
}

/// <summary>
/// One in-app sign-in: `claude auth login` in a throwaway folder (<see cref="ClaudeSignIn"/>), then the login is stored as the account's own. Runs
/// on even when the sheet that started it closes (the panel hides as soon as the browser comes forward), so the account still gets its login.
/// On the window's thread.
/// </summary>
public sealed class SignInFlow(ClaudeSignIn signIn, CredentialStore credentials, IAccountList list, IQuestions questions)
{
    private static readonly TimeSpan Longest = TimeSpan.FromMinutes(10);
    private CancellationTokenSource cancel = new();

    public bool Running { get; private set; }
    /// <summary>Claude Code has opened its page in the browser.</summary>
    public bool Started { get; private set; }
    public string? Error { get; private set; }
    /// <summary>How many status rows show this flow now (0 while a sheet is idle with no error).</summary>
    public int Viewers { get; set; }
    /// <summary>One of the above changed.</summary>
    public event Action? Changed;

    /// <summary>`accountId` null = add a new account; otherwise replace that account's own login. Ends with the sign-in and never throws; `done` = it worked.</summary>
    public async Task Start(string? expectedEmail, Guid? accountId, string fallbackName = "Claude Account", Action? done = null)
    {
        if (Running) return;
        (Running, Started, Error, cancel) = (true, false, null, new());
        Changed?.Invoke();
        var stop = cancel.Token;
        try
        {
            if (await Task.Run(signIn.FindClaude) is not { } claude)
            {
                Error = @"Claude Code isn't installed where Agents Monitor can find it (~\.local\bin\claude.exe). Install Claude Code, then try again.";
                return;
            }
            IProgress<bool> started = new Progress<bool>(_ => { Started = true; Changed?.Invoke(); });
            var result = await signIn.Run(claude, expectedEmail, Longest, () => started.Report(true), stop);
            if (stop.IsCancellationRequested) return;  // cancelled while its files were read
            var plan = Plan(accountId, expectedEmail, result.Email, fallbackName, list.Accounts);
            // Answered before the removal guards below, so they test the account that was picked.
            if (plan is SignInPlan.AskWhich which)
            {
                var candidates = list.Accounts.Where(a => which.Candidates.Contains(a.Id)).ToArray();
                if (Resolve(plan, await ChooseAccount(questions, result.Email, candidates, adding: false), result.Email) is not { } resolved) return;
                plan = resolved;
            }
            // No email to check against (an older own login): the user confirms who signed in.
            if (plan is SignInPlan.ConfirmThenReplace confirm && !await questions.Ask($"Signed In as {result.Email ?? "an unknown account"}",
                $"Use this login for “{confirm.AccountName}”? If that's the wrong account, cancel, sign out of claude.ai in your browser, and try again.", "Use This Login")) return;
            if (stop.IsCancellationRequested) return;
            // A replaced account may have been removed while the browser step ran: store nothing for it.
            var id = plan.AccountId;
            bool Exists() => plan is SignInPlan.Append || list.Accounts.Any(a => a.Id == id);
            if (!Exists()) return;
            await credentials.Store(result.Login, id, replacing: plan is not SignInPlan.Append);
            if (!Exists())  // removed while the login was being stored
            {
                await credentials.Remove(id);
                return;
            }
            var listed = await list.Keep(Apply(plan, list.Accounts), [id]);
            done?.Invoke();
            if (!listed) await questions.Tell(AccountListRules.NotSaved, AccountListRules.NotSavedText);
            await list.Refresh();
        }
        catch (Exception e)
        {
            if (Message(e, expectedEmail) is not { } message) return;
            Error = message;
            Changed?.Invoke();
            if (ShouldReport(Viewers, questions.InFront)) await questions.Tell("Sign-in didn't finish", message);
        }
        finally
        {
            Running = false;
            Changed?.Invoke();
        }
    }

    /// <summary>Also for the sheet's own Cancel, before it closes: then the sign-in can't finish, or raise an alert, after the sheet is gone. Closing the panel alone lets it finish.</summary>
    public void Cancel() => cancel.Cancel();

    /// <summary>The failure is shown in the sheet only while one is open and in front; otherwise it needs an alert.</summary>
    internal static bool ShouldReport(int viewers, bool inFront) => viewers <= 0 || !inFront;

    /// <summary>"A new account" (selected) and each candidate by name.</summary>
    internal static async Task<AccountChoice> ChooseAccount(IQuestions questions, string? email, IReadOnlyList<Account> candidates, bool adding) =>
        await questions.Choose(adding ? $"Add {email ?? "this folder"}" : $"Signed In as {email ?? "an unknown account"}",
            "Is this a new account, or the login of an account Agents Monitor already has? "
                + (adding ? "Picking an existing account records this email on it and adds nothing." : "Picking an existing account replaces its login."),
            ["A new account", .. candidates.Select(a => a.Name)]) switch
        {
            null => new AccountChoice.Cancel(),
            > 0 and { } i when i <= candidates.Count => new AccountChoice.Existing(candidates[i - 1].Id),
            _ => new AccountChoice.NewAccount(),
        };

    /// <summary>The answer turned into the plan that is stored. null = Cancel: store nothing.</summary>
    public static SignInPlan? Resolve(SignInPlan plan, AccountChoice choice, string? resultEmail) => (plan, choice) switch
    {
        (not SignInPlan.AskWhich, _) => plan,
        (SignInPlan.AskWhich a, AccountChoice.NewAccount) => new SignInPlan.Append(a.Account),
        (_, AccountChoice.Existing e) => new SignInPlan.Replace(e.Id, resultEmail),
        _ => null,
    };

    /// <summary>`accountId` null = a new own login; else that account's login is replaced, after a question when no email was expected (the browser may have signed in as anyone).</summary>
    public static SignInPlan Plan(Guid? accountId, string? expectedEmail, string? resultEmail, string fallbackName, IReadOnlyList<Account> accounts)
    {
        if (accountId is { } id)
            return expectedEmail is null && accounts.FirstOrDefault(a => a.Id == id) is { } known
                ? new SignInPlan.ConfirmThenReplace(id, resultEmail, known.Name) : new SignInPlan.Replace(id, resultEmail);
        var account = new Account { Name = resultEmail ?? fallbackName, Kind = new AccountKind.Remote(), LoginEmail = resultEmail };
        if (resultEmail is null) return new SignInPlan.Append(account);
        // An own login that already has this email gets the new login instead of a duplicate account.
        // When the user did not name the account (nothing expected), they decide: it may be a second organization.
        var match = accounts.FirstOrDefault(a => a is { Provider: Provider.Claude, Kind: AccountKind.Remote } && resultEmail.Equals(ExpectedEmail(a), StringComparison.OrdinalIgnoreCase));
        if (match is not null && expectedEmail is not null) return new SignInPlan.Replace(match.Id, resultEmail);
        // Own logins whose email nobody knows may be this very login: ask instead of adding a twin.
        var candidates = (match is null ? [] : new[] { match }).Concat(UnclaimedOwnLogins(accounts)).Select(a => a.Id).ToSeq();
        return candidates.Count == 0 ? new SignInPlan.Append(account) : new SignInPlan.AskWhich(account, candidates);
    }

    public static IReadOnlyList<Account> Apply(SignInPlan plan, IReadOnlyList<Account> accounts)
    {
        // A Claude Code login that signs in becomes an own login: only those read the stored login.
        IReadOnlyList<Account> Replaced(Guid id, string? email) => [.. accounts.Select(a => a.Id == id ? a with { LoginEmail = email ?? a.LoginEmail, Kind = new AccountKind.Remote() } : a)];
        return plan switch
        {
            SignInPlan.Append a => [.. accounts, a.Account],
            SignInPlan.AskWhich a => [.. accounts, a.Account],  // resolved before; append is the safe fallback
            SignInPlan.Replace r => Replaced(r.Id, r.LoginEmail),
            SignInPlan.ConfirmThenReplace r => Replaced(r.Id, r.LoginEmail),
            _ => accounts,
        };
    }

    /// <summary>Own Claude logins whose email is not known (no `LoginEmail`, name not an email): any of them may be a given login.</summary>
    public static IReadOnlyList<Account> UnclaimedOwnLogins(IReadOnlyList<Account> accounts) =>
        [.. accounts.Where(a => a is { Provider: Provider.Claude, Kind: AccountKind.Remote } && ExpectedEmail(a) is null)];

    /// <summary>The right-click "Sign In Again…": every Claude account (Codex has no browser sign-in here).</summary>
    public static bool OffersSignInAgainInMenu(Account account) => account.Provider == Provider.Claude;

    /// <summary>Who "Sign In Again…" expects: the email the app knows for the account (an own login's, or a Claude Code login's folder email), else as `ExpectedEmail`.</summary>
    public static string? SignInAgainExpectedEmail(Account account, IReadOnlyDictionary<Guid, string> accountEmails) =>
        accountEmails.GetValueOrDefault(account.Id) ?? ExpectedEmail(account);

    /// <summary>The remembered email, else a name that is an email, else nobody.</summary>
    public static string? ExpectedEmail(Account account) => account.LoginEmail ?? (account.Name.Contains('@') ? account.Name : null);

    /// <summary>null for a cancel.</summary>
    public static string? Message(Exception error, string? expected) => error switch
    {
        SignInException e => e.Fault switch
        {
            SignInFault.Cancelled => null,
            SignInFault.ClaudeNotFound => "Couldn't start Claude Code for the sign-in.",
            SignInFault.TimedOut => "The sign-in took longer than 10 minutes, so it was stopped. Try again.",
            SignInFault.WrongAccount => $"You signed in as {e.Email}, not {expected ?? "the expected account"}. Nothing was saved. Sign out of claude.ai in your browser first (or switch accounts there), then try again.",
            SignInFault.UnknownAccount => "Couldn't tell which account you signed in as, so nothing was saved. Try again.",
            _ => "The sign-in didn't finish, so nothing was saved. Try again.",
        },
        CredentialException => "Couldn't save the login: its file can't be written",
        _ => "Couldn't save the login. Try again.",
    };
}
