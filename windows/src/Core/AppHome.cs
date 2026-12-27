namespace AgentsMonitor;

/// <summary>
/// Where the app looks and where it keeps its things. `MadeUp` = a test's folders. Everything that reads a sign-in, writes a file or asks a
/// server other than the real ones gets this object; nothing else asks the system where the user's home is.
/// </summary>
public sealed class AppHome
{
    /// <summary>The user's home folder: `.claude`, `.codex` and the like are in it.</summary>
    public string UserHome { get; }
    /// <summary>The app's own data.</summary>
    public string Data { get; }
    public bool MadeUp { get; }

    private AppHome(string userHome, string data, bool madeUp) => (UserHome, Data, MadeUp) = (Path.GetFullPath(userHome), Path.GetFullPath(data), madeUp);

    /// <summary>The real ones. Windows only: on a Mac this code runs as a test, and the Mac app has its own folders.</summary>
    public static AppHome Real()
    {
        if (!OperatingSystem.IsWindows()) throw new InvalidOperationException("Outside Windows this code runs on made-up folders only.");
        return new(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AgentsMonitor"), false);
    }

    /// <summary>A made-up home below `folder`, which must lie in the system's temp folder.</summary>
    public static AppHome Test(string folder)
    {
        var temp = Path.TrimEndingDirectorySeparator(Path.GetFullPath(Path.GetTempPath())) + Path.DirectorySeparatorChar;
        var full = Path.GetFullPath(folder);
        if (!full.StartsWith(temp, StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException("A made-up home must be in the temp folder.");
        return new(Path.Combine(full, "home"), Path.Combine(full, "data"), true);
    }

    public string File(params string[] parts) => Path.Combine([Data, .. parts]);
}

/// <summary>The servers. Others than the real ones only with a made-up home, so that no setting can ever send a real token elsewhere.</summary>
public sealed record Endpoints
{
    public Uri ClaudeUsage { get; }
    public Uri ClaudeToken { get; }
    public Uri CodexUsage { get; }
    /// <summary>With a slash at the end.</summary>
    public Uri OpenRouter { get; }
    /// <summary>With a slash at the end.</summary>
    public Uri AnthropicAdmin { get; }

    public static readonly Endpoints Real = new("https://api.anthropic.com/api/oauth/usage?cedar_ember=1", "https://platform.claude.com/v1/oauth/token",
        "https://chatgpt.com/backend-api/codex/usage", "https://openrouter.ai/api/v1/", "https://api.anthropic.com/v1/organizations/");

    private Endpoints(string claudeUsage, string claudeToken, string codexUsage, string openRouter, string anthropicAdmin) =>
        (ClaudeUsage, ClaudeToken, CodexUsage, OpenRouter, AnthropicAdmin) = (new(claudeUsage), new(claudeToken), new(codexUsage), new(openRouter), new(anthropicAdmin));

    /// <summary>All services on one stand-in server on this computer.</summary>
    public static Endpoints Test(AppHome home, Uri server)
    {
        if (!home.MadeUp || !server.IsLoopback) throw new InvalidOperationException("Other servers are for tests on a made-up home only.");
        string At(string path) => new Uri(server, path).AbsoluteUri;
        return new(At("claude/usage?cedar_ember=1"), At("claude/token"), At("codex/usage"), At("openrouter/"), At("anthropic/"));
    }
}

/// <summary>
/// The app's own secrets, by the names the Mac app uses in the Keychain ("AgentsMonitor-account-ID"). Calls block: never on the window's thread.
/// </summary>
public interface ISecretStore
{
    /// <summary>Throws <see cref="CredentialException"/>: NotFound, or Denied when it is there but cannot be decrypted.</summary>
    byte[] Read(string name);
    /// <summary>Whole or not at all, and on the disk when it returns. Throws BadPayload when it could not be saved.</summary>
    void Write(string name, ReadOnlySpan<byte> secret);
    /// <summary>true only when nothing is left of it.</summary>
    bool Delete(string name);
}
