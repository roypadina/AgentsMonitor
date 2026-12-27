using System.Text.Json.Nodes;
using static AgentsMonitor.Tests.Vectors.Dumps;

namespace AgentsMonitor.Tests.Vectors;

/// <summary>`words.json`, the account sheets' decisions (package 1d: `AccountChanges`, `SignInFlow`).</summary>
public class SheetVectorTests
{
    private static List<Account> Accounts(VectorCase c) => Inputs.Accounts(Json.At(c.In, "accounts"));
    private static Account Account_(VectorCase c) => Account.Read(Json.At(c.In, "account"))!;
    private static Dictionary<Guid, string> Emails(VectorCase c) =>
        Json.Obj(c.In, "accountEmails")!.ToDictionary(p => Guid.Parse(p.Key), p => Json.Str(p.Value)!);
    private static ClaudeProfile Profile(VectorCase c) => new(Json.Str(Json.At(c.In, "profile"), "path")!, Json.Str(Json.At(c.In, "profile"), "email"));

    private static AccountChoice? Choice(VectorCase c) => Json.At(c.In, "choice") is not { } n ? null : Json.Str(n, "kind") switch
    {
        "newAccount" => new AccountChoice.NewAccount(),
        "cancel" => new AccountChoice.Cancel(),
        _ => new AccountChoice.Existing(Guid.Parse(Json.Str(n, "id")!)),
    };

    /// <summary>A new account's id is made up on each side: the case names one for it.</summary>
    private static JsonNode Written(VectorCase c, Account account)
    {
        var o = account.Write();
        var given = Accounts(c).Select(a => a.Id).ToHashSet();
        if (!given.Contains(account.Id)) o["id"] = c.S("generatedId");
        return o;
    }

    private static JsonObject SignPlan(VectorCase c, SignInPlan plan) => plan switch
    {
        SignInPlan.Append a => O(("kind", "append"), ("account", Written(c, a.Account))),
        SignInPlan.Replace r => O(("kind", "replace"), ("id", Json.Id(r.Id)), ("loginEmail", r.LoginEmail)),
        SignInPlan.ConfirmThenReplace r => O(("kind", "confirmThenReplace"), ("id", Json.Id(r.Id)), ("loginEmail", r.LoginEmail), ("accountName", r.AccountName)),
        SignInPlan.AskWhich a => O(("kind", "askWhich"), ("account", Written(c, a.Account)), ("candidates", A(a.Candidates, Json.Id))),
        _ => throw new ArgumentException(plan.ToString()),
    };

    private static Exception Error(VectorCase c) => c.S("error").Split(':') switch
    {
        ["cancelled"] => new SignInException(SignInFault.Cancelled),
        ["claudeNotFound"] => new SignInException(SignInFault.ClaudeNotFound),
        ["timedOut"] => new SignInException(SignInFault.TimedOut),
        ["exited", var code] => new SignInException(SignInFault.Exited, int.Parse(code)),
        ["noLogin"] => new SignInException(SignInFault.NoLogin),
        ["unknownAccount"] => new SignInException(SignInFault.UnknownAccount),
        ["other error"] => new IOException(c.S("localizedDescription")),
        _ => new SignInException(SignInFault.WrongAccount, email: Json.Str(c.In, "resultEmail")),
    };

    [Fact]
    public void EveryCase() => VectorFile.Run("words", c =>
    {
        WindowsWords.MapSentences(c.Out);
        switch (c.Operation)
        {
            case "rowActions":
                LoginStatus? status = Json.Str(c.In, "status") switch { "live" => LoginStatus.Live, "stale" => LoginStatus.Stale, "none" => LoginStatus.None, _ => null };
                return A(AccountChanges.RowActions(status, c.B("added")), r => r switch { RowAction.SignIn => "signIn", _ => r.ToString().ToLowerInvariant() });
            case "isAdded":
                return V(AccountChanges.IsAdded(Profile(c), Accounts(c), Emails(c)));
            case "addPlanAndApply":
            {
                var plan = AccountChanges.PlanAdd(Profile(c), Accounts(c));
                var planned = plan switch
                {
                    AddPlan.AskWhich a => O(("kind", "askWhich"), ("account", Written(c, a.Account)), ("candidates", A(a.Candidates, Json.Id))),
                    _ => O(("kind", "add"), ("account", Written(c, plan.Account))),
                };
                var applied = AccountChanges.ApplyAdd(plan, Choice(c)!, Accounts(c), Profile(c).Email);
                return O(("plan", planned), ("accounts", applied is null ? null : A(applied, a => Written(c, a))));
            }
            case "convertPlan":
            {
                LoginStatus given = c.S("status") switch { "live" => LoginStatus.Live, "stale" => LoginStatus.Stale, _ => LoginStatus.None };
                return AccountChanges.PlanConvert(given) is ConvertPlan.Confirm k
                    ? O(("kind", "confirm"), ("staleWarning", k.StaleWarning)) : O(("kind", "refuse"));
            }
            case "converted":
                return AccountChanges.Converted(Account_(c), c.S("path")).Write();
            case "signInPlanResolveApply":
            {
                var accounts = Accounts(c);
                Guid? id = Json.Str(c.In, "accountId") is { } s ? Guid.Parse(s) : null;
                var result = Json.Str(c.In, "resultEmail");
                var plan = SignInFlow.Plan(id, Json.Str(c.In, "expectedEmail"), result, c.S("fallbackName"), accounts);
                var resolved = Choice(c) is { } choice ? SignInFlow.Resolve(plan, choice, result) : plan;
                return O(("plan", SignPlan(c, plan)), ("resolved", resolved is null ? null : SignPlan(c, resolved)),
                    ("accounts", resolved is null ? null : A(SignInFlow.Apply(resolved, accounts), a => Written(c, a))));
            }
            case "expectedEmail":
                return O(("expectedEmail", SignInFlow.ExpectedEmail(Account_(c))), ("signInAgainExpectedEmail", SignInFlow.SignInAgainExpectedEmail(Account_(c), Emails(c))));
            case "unclaimedOwnLogins":
                return A(SignInFlow.UnclaimedOwnLogins(Accounts(c)), a => Json.Id(a.Id));
            case "signInMessage":
                return O(("message", SignInFlow.Message(Error(c), Json.Str(c.In, "expectedEmail"))));
            default: throw new ArgumentException(c.Operation);
        }
    }, skip: c => c.Name == "sign-in message other error" ? "here without the system's text, which can name a folder (PORTING.md)" : null,
        only: c => WordsVectorTests.SheetOperations.Contains(c.Operation));
}
