using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>Starts Claude Code for a sign-in. The Windows one is `Platform/Secrets/ProcessStarter`.</summary>
public interface IProcessStarter
{
    /// <summary>
    /// Runs `exe` without a window, with exactly this environment, its input kept open (claude waits at "Paste code here" instead of reading the
    /// end), and gives everything it prints to `output`, in pieces, on any thread. Throws when it cannot be started.
    /// </summary>
    IRunningProcess Start(string exe, IReadOnlyList<string> arguments, IReadOnlyDictionary<string, string> environment, Action<string> output);
}

/// <summary>Disposing ends it, like <see cref="Stop"/>. What it started itself, the browser, lives on.</summary>
public interface IRunningProcess : IDisposable
{
    /// <summary>The exit code.</summary>
    Task<int> Exited { get; }
    void Stop();
}

public enum SignInFault
{
    ClaudeNotFound,
    Cancelled,
    TimedOut,
    Exited,
    /// <summary>claude ended without leaving a usable login behind.</summary>
    NoLogin,
    /// <summary>Signed in as someone other than the expected email.</summary>
    WrongAccount,
    /// <summary>Signed in, but the email can't be read to check it.</summary>
    UnknownAccount,
}

/// <summary>`Email`: who signed in, for WrongAccount. Not in the exception's text.</summary>
public sealed class SignInException(SignInFault fault, int exitCode = 0, string? email = null) : Exception(fault.ToString())
{
    public SignInFault Fault { get; } = fault;
    public int ExitCode { get; } = exitCode;
    public string? Email { get; } = email;
}

/// <param name="Login">`{"claudeAiOauth": …}` only, ready for `CredentialStore.Store`.</param>
public sealed record SignInResult(JsonObject Login, string? Email)
{
    public override string ToString() => "sign-in";
}

/// <summary>
/// Signs a Claude account in for Agents Monitor's own use: runs Claude Code's `claude auth login` in a throwaway folder (the browser does the
/// sign-in), takes the resulting login, then deletes the folder. Agents Monitor is then the only user of that login and renews it itself: the
/// setup for profiles that run on a `setup-token` or API key, whose own `/login` nothing keeps fresh.
/// </summary>
/// <param name="opener">
/// Opens the sign-in page (this app, started with the address). Claude Code would start the browser itself, and the browser, and what it opens
/// later, would keep `CLAUDE_CONFIG_DIR` of the throwaway folder. null: Claude Code's own way.
/// </param>
public sealed class ClaudeSignIn(AppHome home, LoginFiles files, IProcessStarter starter, TimeProvider clock, string? opener = null)
{
    internal static readonly TimeSpan LeftoverAge = TimeSpan.FromMinutes(20);
    private readonly string root = home.File("sign-in");

    /// <summary>
    /// Claude Code's program: its known places first, then the npm package's own, PATH last. Only a real .exe, never a .cmd: that would run
    /// through the command shell, where an email address could become a command. With a made-up home only what is in it.
    /// </summary>
    public string? FindClaude() => home.MadeUp ? FindClaude(null, null)
        : FindClaude(Environment.GetEnvironmentVariable("PATH"), Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData));

    internal string? FindClaude(string? path, string? appData)
    {
        // WindowsApps holds the Claude desktop app's alias of the same name.
        var folders = (path ?? "").Split(Path.PathSeparator).Select(f => f.Trim().Trim('"')).Where(f => Path.IsPathFullyQualified(f) && Paths.Name(f) != "WindowsApps").ToArray();
        List<string> places = [Path.Combine(home.UserHome, ".local", "bin", "claude.exe"), Path.Combine(home.UserHome, ".claude", "local", "claude.exe")];
        var chip = RuntimeInformation.OSArchitecture == Architecture.Arm64 ? "arm64" : "x64";
        foreach (var npm in folders.Where(f => File.Exists(Path.Combine(f, "claude.cmd"))).Prepend(appData is null ? null : Path.Combine(appData, "npm")).OfType<string>())
        {
            var package = Path.Combine(npm, "node_modules", "@anthropic-ai", "claude-code");
            places.Add(Path.Combine(package, "bin", "claude.exe"));
            places.Add(Path.Combine(package, "node_modules", "@anthropic-ai", $"claude-code-win32-{chip}", "claude.exe"));
        }
        // A package manager's launcher comes last: it starts the real program outside our reach, so Cancel could not end that.
        places.AddRange(folders.Select(f => Path.Combine(f, "claude.exe")).OrderBy(p => File.Exists(Path.ChangeExtension(p, ".shim")) || File.Exists(Path.ChangeExtension(p, ".bunx"))));
        return places.FirstOrDefault(File.Exists);
    }

    /// <summary>
    /// Runs the sign-in; `started` is called once, on any thread, when claude has opened its page. `expectedEmail`, when known, is filled in on the
    /// page and checked after. Throws <see cref="SignInException"/>.
    /// </summary>
    public Task<SignInResult> Run(string claude, string? expectedEmail, TimeSpan timeout, Action started, CancellationToken cancel) => Task.Run(async () =>
    {
        SweepLeftovers(LeftoverAge);
        var dir = Path.Combine(root, Json.Id(Guid.NewGuid()));
        Directory.CreateDirectory(dir);
        try
        {
            var code = await RunClaude(claude, dir, expectedEmail, timeout, started, cancel);
            if (code != 0) throw new SignInException(SignInFault.Exited, code);
            var login = CredentialStore.LoginOnly(files.ReadNow(ClaudeProfiles.LoginFile(dir))) ?? throw new SignInException(SignInFault.NoLogin);
            var email = Json.Str(Json.Obj(files.ReadNow(Path.Combine(dir, ".claude.json")), "oauthAccount"), "emailAddress");
            if (expectedEmail is not null && email is null) throw new SignInException(SignInFault.UnknownAccount);
            if (expectedEmail is not null && !email!.Equals(expectedEmail, StringComparison.OrdinalIgnoreCase)) throw new SignInException(SignInFault.WrongAccount, email: email);
            return new SignInResult(login, email);
        }
        finally { Discard(dir); }
    });

    private async Task<int> RunClaude(string claude, string dir, string? email, TimeSpan timeout, Action started, CancellationToken cancel)
    {
        if (cancel.IsCancellationRequested) throw new SignInException(SignInFault.Cancelled);
        var said = new StringBuilder();
        var opened = false;
        void Output(string text)
        {
            lock (said)
            {
                if (opened) return;
                said.Append(text);
                if (SignInUrl(said.ToString()) is null) return;
                opened = true;
            }
            started();
        }

        IRunningProcess process;
        try { process = starter.Start(claude, ["auth", "login", "--claudeai", .. email is null ? [] : new[] { "--email", email }], CleanEnvironment(claude, dir), Output); }
        catch (Exception) { throw new SignInException(SignInFault.ClaudeNotFound); }
        using (process)
        {
            using var over = new CancellationTokenSource(timeout, clock);
            using var either = CancellationTokenSource.CreateLinkedTokenSource(over.Token, cancel);
            int? code = null;
            try { code = await process.Exited.WaitAsync(either.Token); }
            catch (OperationCanceledException)
            {
                process.Stop();
                await Task.WhenAny(process.Exited, Task.Delay(TimeSpan.FromSeconds(5), clock));  // its folder is deleted next
            }
            if (cancel.IsCancellationRequested) throw new SignInException(SignInFault.Cancelled);
            return code ?? throw new SignInException(SignInFault.TimedOut);
        }
    }

    /// <summary>No inherited token, API key or profile folder can steer the login.</summary>
    internal Dictionary<string, string> CleanEnvironment(string claude, string dir)
    {
        var clean = new Dictionary<string, string>();
        foreach (var name in new[] { "SystemRoot", "SystemDrive", "HOMEDRIVE", "HOMEPATH", "USERNAME", "APPDATA", "LOCALAPPDATA", "ProgramData", "ProgramFiles", "TEMP", "TMP", "ComSpec", "PATHEXT" })
            if (Environment.GetEnvironmentVariable(name) is { Length: > 0 } value) clean[name] = value;
        if (home.MadeUp)
        {
            clean.Remove("HOMEDRIVE");
            clean.Remove("HOMEPATH");
            clean["APPDATA"] = Path.Combine(home.UserHome, "AppData", "Roaming");
            clean["LOCALAPPDATA"] = Path.Combine(home.UserHome, "AppData", "Local");
        }
        clean["USERPROFILE"] = home.UserHome;
        var system = Environment.SystemDirectory;
        string[] path = system == "" ? [] : [system, Path.GetDirectoryName(system)!, Path.Combine(system, "Wbem"), Path.Combine(system, "WindowsPowerShell", "v1.0")];
        clean["PATH"] = string.Join(Path.PathSeparator, path.Prepend(Path.GetDirectoryName(claude)));
        clean["CLAUDE_CONFIG_DIR"] = dir;
        if (opener is not null) clean["BROWSER"] = opener;
        return clean;
    }

    /// <summary>The first `https://…/oauth/authorize…` address claude printed. Never shown: it leads to a page that asks for a code.</summary>
    internal static string? SignInUrl(string text) =>
        text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).FirstOrDefault(w => w.StartsWith("https://", StringComparison.Ordinal) && w.Contains("/oauth/authorize", StringComparison.Ordinal));

    private static void Discard(string dir)
    {
        // Just after its end Windows may still hold a file of the program. What stays goes with the next sweep.
        for (var tries = 1; Directory.Exists(dir) && tries <= 10; tries++)
        {
            try { Directory.Delete(dir, true); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Thread.Sleep(100); }
        }
    }

    /// <summary>
    /// A sign-in cut short by a quit or crash leaves its folder behind, maybe with a login in it: so this also runs at the app's start, for
    /// all of them (`age` zero; the app holds its lock, no sign-in of it can be running). Before a sign-in only folders older than the longest
    /// one go: a newer one belongs to another sheet. Blocks.
    /// </summary>
    public void SweepLeftovers(TimeSpan age = default)
    {
        if (!Directory.Exists(root)) return;
        foreach (var dir in Directory.GetDirectories(root))
            if (Guid.TryParseExact(Path.GetFileName(dir), "D", out _) && (age == default || clock.GetUtcNow() - Directory.GetCreationTimeUtc(dir) > age)) Discard(dir);
    }
}
