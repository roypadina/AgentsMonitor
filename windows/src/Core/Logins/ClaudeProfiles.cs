using System.Collections.Concurrent;

namespace AgentsMonitor;

/// <summary>The profile folders of Claude Code and Codex on this PC, who is signed in there, and whether Claude Code keeps the login fresh.</summary>
public sealed class ClaudeProfiles(AppHome home, LoginFiles files, TimeProvider clock)
{
    /// <summary>A program that swaps logins may write the email a while after the login.</summary>
    private static readonly TimeSpan StillSwapping = TimeSpan.FromMinutes(5);
    private readonly ConcurrentDictionary<string, (LocalLogin? Login, string? Email, DateTimeOffset Since)> emails = new(StringComparer.OrdinalIgnoreCase);

    internal static string LoginFile(string configDir) => Path.Combine(configDir, ".credentials.json");

    internal Task<LocalLogin?> Login(string configDir, bool fresh, CancellationToken stop) => files.Read(LoginFile(configDir), LocalLogin.Claude, fresh, stop);
    internal Task<LocalLogin?> CodexLogin(string configDir, bool fresh, CancellationToken stop) =>
        files.Read(Path.Combine(configDir, CodexAuthFile.FileName), CodexAuthFile.Pick, fresh, stop);

    /// <summary>`~\.claude` plus every `~\.claude-*` folder Claude Code has used (it holds a `.claude.json`).</summary>
    public Task<ClaudeProfile[]> Discover() => Task.Run(() => Task.WhenAll(Folders(".claude")
        .Where(p => Same(p, ".claude") || Paths.Name(p).StartsWith(".claude-", StringComparison.OrdinalIgnoreCase) && File.Exists(Path.Combine(p, ".claude.json")))
        .Select(Profile)));

    /// <summary>The folder the user has told Claude Code to use, wherever it is. With a made-up home only one in it.</summary>
    internal IEnumerable<string> Chosen() => new[] { EnvironmentVariableTarget.Process, EnvironmentVariableTarget.User }
        .Select(t => Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR", t)?.Trim().Trim('"')).OfType<string>()
        .Where(p => Path.IsPathFullyQualified(p) && (!home.MadeUp || Paths.InHome(p, home)));

    public async Task<ClaudeProfile> Profile(string configDir) => new(configDir, await Email(configDir, look: true));

    /// <summary>
    /// The email signed in in this folder: `.claude.json` in it (the default folder may keep it in `~\.claude.json` instead). That file is big and
    /// rewritten all the time, so it is read again only after the sign-in file changed, or when a person is about to see the email (`look`).
    /// </summary>
    public async Task<string?> Email(string configDir, bool look = false, CancellationToken stop = default)
    {
        LocalLogin? login = null;
        try { login = await Login(configDir, false, stop); } catch (CredentialException) { }
        var now = clock.GetUtcNow();
        var since = now;
        if (emails.TryGetValue(configDir, out var known) && known.Login == login)
        {
            if (!look && now - known.Since >= StillSwapping) return known.Email;
            since = known.Since;
        }
        string[] places = Same(configDir, ".claude") ? [configDir, home.UserHome] : [configDir];
        try
        {
            string? email = null;
            foreach (var place in places)
                email ??= await files.Read(Path.Combine(place, ".claude.json"), root => Json.Str(Json.Obj(root, "oauthAccount"), "emailAddress"), false, stop);
            emails[configDir] = (login, email, since);
            return email;
        }
        catch (CredentialException) { return null; }
    }

    /// <summary>Own login: its remembered email; Claude Code login: its folder's email; none for the rest.</summary>
    public async Task<Dictionary<Guid, string>> Emails(IReadOnlyList<Account> accounts)
    {
        var claude = accounts.Where(a => a.Provider == Provider.Claude).ToArray();
        var found = await Task.WhenAll(claude.Select(a => a.LocalPath is { } path ? Email(path) : Task.FromResult(a.LoginEmail)));
        return claude.Zip(found).Where(p => p.Second is not null).ToDictionary(p => p.First.Id, p => p.Second!);
    }

    /// <summary>An expired token means Claude Code isn't refreshing this login (a setup-token or API-key profile, or one not opened in hours).</summary>
    public async Task<LoginStatus> Status(string configDir)
    {
        try { return StatusOf(await Login(configDir, false, default), clock.GetUtcNow()); }
        // Can't read it: offer both, like a login we can't vouch for, not "no login here".
        catch (CredentialException) { return LoginStatus.Stale; }
    }

    public static LoginStatus StatusOf(LocalLogin? login, DateTimeOffset now) =>
        login is null or { Token: "" } ? LoginStatus.None : login.Expired(now) ? LoginStatus.Stale : LoginStatus.Live;

    // First run

    /// <summary>Every sign-in on this PC, Claude first. A folder counts once it holds a sign-in file (Codex: with a ChatGPT login).</summary>
    public async Task<IReadOnlyList<Account>> DiscoverAccounts()
    {
        var claude = await Task.Run(() => Task.WhenAll(Folders(".claude").Where(p => File.Exists(LoginFile(p))).Select(async p =>
            new Account { Name = await Email(p) ?? PlainName(p), Kind = new AccountKind.Local(p) })));
        var codex = await Task.Run(() => Task.WhenAll(Folders(".codex").Select(CodexAccount)));
        return [.. claude, .. codex.OfType<Account>()];
    }

    /// <summary>null when the folder holds no readable ChatGPT login.</summary>
    public async Task<Account?> CodexAccount(string configDir)
    {
        try
        {
            return await CodexLogin(configDir, false, default) is { Fault: null } login
                ? new Account { Name = login.Email ?? PlainName(configDir), Kind = new AccountKind.Local(configDir), Provider = Provider.Codex } : null;
        }
        catch (CredentialException) { return null; }
    }

    /// <summary>The one Gemini account: Google's tool has one sign-in per Windows user. Only added by hand, because reading it runs that tool.</summary>
    public Account GeminiAccount() => new()
    {
        Name = "Gemini", Kind = new AccountKind.Local(Path.Combine(home.UserHome, ".gemini", "antigravity-cli")), Provider = Provider.Gemini,
    };

    /// <summary>`~\.claude`, then `~\.claude…` by name. Folders only: files such as `.claude.json` share the beginning.</summary>
    private IEnumerable<string> Folders(string prefix)
    {
        try
        {
            return Directory.GetDirectories(home.UserHome).Where(p => Path.GetFileName(p).StartsWith(prefix, StringComparison.OrdinalIgnoreCase) && !Paths.LeadsToWsl(p))
                .OrderBy(p => !Same(p, prefix)).ThenBy(Path.GetFileName, StringComparer.Ordinal);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return []; }
    }

    private bool Same(string path, string name) => Paths.Same(path, Path.Combine(home.UserHome, name));

    /// <summary>".claude" reads better as "claude".</summary>
    private static string PlainName(string path) => Paths.Name(path) is ['.', .. var rest] ? rest : Paths.Name(path);
}
