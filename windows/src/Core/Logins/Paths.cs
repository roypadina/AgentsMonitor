using System.Security.Cryptography;
using System.Text;

namespace AgentsMonitor;

/// <summary>Folder paths as text, by Windows' rules, so that the same path always means the same account.</summary>
public static class Paths
{
    /// <summary>The sentence for a folder that <see cref="InWsl"/> refuses.</summary>
    public const string WslRefusal = "Agents Monitor can't read profile folders inside WSL (Linux). Choose a folder on this PC.";

    /// <summary>The same folder: upper and lower case, slashes and a slash at the end make no difference.</summary>
    public static bool Same(string a, string b) => string.Equals(Normal(a), Normal(b), StringComparison.OrdinalIgnoreCase);

    /// <summary>Every read there would keep the Linux machine awake.</summary>
    public static bool InWsl(string path)
    {
        var p = Normal(path) + "\\";
        return p.StartsWith(@"\\wsl$\", StringComparison.OrdinalIgnoreCase) || p.StartsWith(@"\\wsl.localhost\", StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>As <see cref="InWsl"/>, also for a folder on this PC that is a link into it. Looks at the disk.</summary>
    public static bool LeadsToWsl(string path)
    {
        try { return InWsl(path) || new DirectoryInfo(path).ResolveLinkTarget(true) is { } target && InWsl(target.FullName); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }

    /// <summary>"~\.claude" for a folder in the user's home, else the path as it is.</summary>
    public static string Short(string path, AppHome home)
    {
        string p = Normal(path), h = Normal(home.UserHome);
        return p.Equals(h, StringComparison.OrdinalIgnoreCase) ? "~" : p.StartsWith(h + "\\", StringComparison.OrdinalIgnoreCase) ? "~" + p[h.Length..] : path;
    }

    /// <summary>The last folder's name.</summary>
    public static string Name(string path) => Normal(path) is var p ? p[(p.LastIndexOf('\\') + 1)..] : "";

    /// <summary>Directly in the user's home folder.</summary>
    internal static bool InHome(string path, AppHome home) => Normal(path) is var p && Same(p[..Math.Max(0, p.LastIndexOf('\\'))], home.UserHome);

    /// <summary>The same 8 hex digits for the same folder.</summary>
    internal static string Hash(string path) => HashOf(Normal(path).ToUpperInvariant())[..8];

    internal static string HashOf(string text) => Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(text)));

    private static string Normal(string path) => path.Replace('/', '\\').TrimEnd('\\');
}
