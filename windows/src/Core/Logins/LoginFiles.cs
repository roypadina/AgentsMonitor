using System.Collections.Concurrent;
using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>
/// The only code that opens files of Claude Code and Codex (`.credentials.json`, `auth.json`, `.claude.json`). Only reading, with all sharing
/// allowed, one read, closed at once: held open the normal .NET way, Claude Code loses the sign-in it has just renewed, without a word.
/// </summary>
public sealed class LoginFiles(AppHome home, TimeProvider clock)
{
    private static readonly TimeSpan Settled = TimeSpan.FromSeconds(2), Patience = TimeSpan.FromSeconds(5);
    private const int Again = 3;

    private sealed record Stamp(DateTime Made, DateTime Written, long Size);
    /// <summary>What the last read gave: `Value`, or `Fault` BadPayload or Denied.</summary>
    private sealed record Seen(Stamp? Stamp, object? Value, CredentialFault? Fault);
    private readonly ConcurrentDictionary<string, Seen> seen = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>
    /// What `pick` takes out of the file; null when there is no file. The file is opened only when it changed since the last call (`fresh`: always),
    /// and only what `pick` took is kept. Waits while a program is writing. Throws <see cref="CredentialException"/>: Denied or BadPayload.
    /// One file always gets the same `pick`.
    /// </summary>
    public Task<T?> Read<T>(string path, Func<JsonObject, T?> pick, bool fresh, CancellationToken stop) where T : class => Task.Run(async () =>
    {
        Guard(path);
        seen.TryGetValue(path, out var last);
        var until = clock.GetUtcNow() + Patience;
        // A file that could not be opened last time gets one try, not the whole wait at every poll.
        for (var bad = last?.Fault == CredentialFault.Denied ? Again : 0; ; await Task.Delay(Settled, clock, stop))
        {
            CredentialFault fault;
            Stamp? stamp = null;
            try
            {
                while ((stamp = Look(path)) is not null)
                {
                    if (!fresh && last is { Fault: not CredentialFault.Denied } && last.Stamp == stamp)
                        return last.Fault is { } known ? throw new CredentialException(known) : (T?)last.Value;
                    var age = (clock.GetUtcNow() - stamp.Written).Duration();
                    if (age >= Settled || clock.GetUtcNow() >= until) break;
                    await Task.Delay(Settled - age, clock, stop);
                }
                if (stamp is null)
                {
                    if (last is null) return null;
                    fault = CredentialFault.NotFound;  // it was there: maybe about to be put back
                }
                else
                {
                    var root = Json.Parse(Open(path)) as JsonObject;
                    if (root is not null && Look(path) == stamp)
                    {
                        var value = pick(root);
                        seen[path] = new(stamp, value, null);
                        return value;
                    }
                    fault = CredentialFault.BadPayload;
                }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { fault = CredentialFault.Denied; }
            if (++bad <= Again) continue;
            if (fault == CredentialFault.NotFound)
            {
                seen.TryRemove(path, out _);
                return null;
            }
            seen[path] = new(stamp, null, fault);
            throw new CredentialException(fault);
        }
    }, stop);

    /// <summary>The next read opens the file, changed or not.</summary>
    public void Forget(string path) => seen.TryRemove(path, out _);

    /// <summary>A file whose writer has ended (the throwaway folder of a sign-in): read now, nothing kept. null when it is not there or no JSON object.</summary>
    public JsonObject? ReadNow(string path)
    {
        Guard(path);
        for (var tries = 1; ; tries++)
        {
            try { return Json.Parse(Open(path)) as JsonObject; }
            catch (Exception e) when (e is FileNotFoundException or DirectoryNotFoundException) { return null; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                if (tries == 20) return null;
                Thread.Sleep(100);  // a virus scanner looks at the new file; a finished sign-in must not be thrown away for that
            }
        }
    }

    /// <summary>null when there is no such file; an error (no access, drive gone) throws, so it never looks like "signed out".</summary>
    private static Stamp? Look(string path)
    {
        var f = new FileInfo(path);
        // Windows also says "no such file" when the whole drive is gone.
        if (f.Attributes == (FileAttributes)(-1) && Path.GetPathRoot(path) is { Length: > 0 } drive && !Directory.Exists(drive)) throw new IOException("drive not there");
        // A link's own size and time never change. Asked only for links: `LinkTarget` opens the file.
        if (f.Attributes != (FileAttributes)(-1) && f.Attributes.HasFlag(FileAttributes.ReparsePoint) && f.LinkTarget is not null && f.ResolveLinkTarget(true) is FileInfo target) f = target;
        return f.Attributes == (FileAttributes)(-1) || f.Attributes.HasFlag(FileAttributes.Directory) ? null : new(f.CreationTimeUtc, f.LastWriteTimeUtc, f.Length);
    }

    private static byte[] Open(string path)
    {
        using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 1);
        using var all = new MemoryStream();
        file.CopyTo(all);
        return all.ToArray();
    }

    private void Guard(string path)
    {
        if (home.MadeUp && !Path.GetFullPath(path).StartsWith(Path.GetFullPath(Path.GetTempPath()), StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("With a made-up home only sign-ins in the temp folder are read.");
    }
}

/// <summary>What the app needs of a sign-in file of Claude Code or Codex. Never the refresh token: that one is theirs.</summary>
/// <param name="Token">Empty for a login that was signed out.</param>
/// <param name="ExpiresAt">As it is in the file, seconds or milliseconds.</param>
/// <param name="Fault">Why there is no token in a file that can be read.</param>
public sealed record LocalLogin(string Token, double? ExpiresAt = null, string? AccountId = null, string? Email = null, CredentialFault? Fault = null)
{
    public override string ToString() => "login";

    /// <summary>`.credentials.json`. A file that holds only MCP logins is no login.</summary>
    public static LocalLogin Claude(JsonObject root) => Json.Obj(root, "claudeAiOauth") is var oauth && Json.Str(oauth, "accessToken") is { } token
        ? new(token, Json.Num(oauth, "expiresAt")) : new("", Fault: CredentialFault.NotFound);

    public bool Expired(DateTimeOffset now) => ExpiresAt is { } raw && Json.Epoch(now) >= CredentialStore.ExpiresAtSeconds(raw);
}
