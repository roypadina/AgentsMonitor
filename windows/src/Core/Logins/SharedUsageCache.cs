using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>
/// One usage-endpoint read per Claude account, cached on disk so that polls (and any second process polling the same account) reuse a recent
/// answer. The endpoint rate-limits per account and each extra caller lengthens the 429 window, so there is one file per profile folder:
///
///     %LOCALAPPDATA%\AgentsMonitor\cache\[folder name].usage.json
///     {"fetched_at": [epoch s], "body": "[raw 200 response]", "throttled_until": [epoch s], "owner": "[hash]"}
///
/// A body younger than `MinAge` is reused instead of fetched, unless one of its limits has started again since; a 429 parks every reader until
/// `Retry-After` has passed. The calls block.
/// </summary>
public static class SharedUsageCache
{
    public static readonly TimeSpan MinAge = TimeSpan.FromSeconds(180), DefaultRetryAfter = TimeSpan.FromSeconds(900);
    private static readonly TimeSpan LockStale = TimeSpan.FromSeconds(30);

    /// <param name="FetchedAt">Seconds since 1970, as `ThrottledUntil`.</param>
    /// <param name="Owner"><see cref="Credential.Owner"/> of the request; not on the Mac, which ignores it.</param>
    public sealed record Entry(double? FetchedAt = null, string? Body = null, double? ThrottledUntil = null, string? Owner = null);

    public abstract record Decision
    {
        /// <summary>The cached body is good enough.</summary>
        public sealed record Use(string Body) : Decision;
        /// <summary>Parked by a 429: the cached body is all there is, however old.</summary>
        public sealed record LastKnown : Decision;
        /// <summary>Parked by a 429 and nothing cached.</summary>
        public sealed record Throttled : Decision;
        public sealed record Fetch : Decision;
        private Decision() { }
    }

    /// <summary>A folder outside the home folder gets a hash in its name, so that two folders with the same last name don't share a file.</summary>
    public static string File(string configDir, AppHome home) =>
        home.File("cache", Paths.Name(configDir) + (Paths.InHome(configDir, home) ? "" : "-" + Paths.Hash(configDir)) + ".usage.json");

    public static Decision Decide(Entry? entry, DateTimeOffset now)
    {
        var t = Json.Epoch(now);
        // Further ahead than any 429 parks: written while the clock was wrong.
        if (entry?.ThrottledUntil is { } until && t < until && until - t <= Http.MaxRetryAfter.TotalSeconds) return entry.Body is null ? new Decision.Throttled() : new Decision.LastKnown();
        return entry?.Body is { } body && t - (entry.FetchedAt ?? 0) is var age && age < MinAge.TotalSeconds && age > -MinAge.TotalSeconds  // from the future: the clock was set back
            && !StartedAgain(entry, now) ? new Decision.Use(body) : new Decision.Fetch();
    }

    /// <summary>A limit's reset time has passed since the body was fetched: its number is the ended window's.</summary>
    private static bool StartedAgain(Entry entry, DateTimeOffset now) => Snapshot(entry)?.Limits.Any(l => l.ResetsAt <= now) == true;

    /// <summary>The cached answer as of its own time; null when it can't be read.</summary>
    internal static UsageSnapshot? Snapshot(Entry entry)
    {
        if (entry is not { Body: { } body, FetchedAt: { } at }) return null;
        try { return UsageSnapshot.DecodeClaude(System.Text.Encoding.UTF8.GetBytes(body), DateTimeOffset.UnixEpoch.AddSeconds(at)); }
        catch (UsageException) { return null; }
    }

    /// <summary>What is cached for this owner; null when the file is another account's: the folder has another sign-in now.</summary>
    public static Entry? Read(string file, string? owner) => Read(file) is { } e && e.Owner == owner ? e : null;

    /// <summary>What is cached, whoever it belongs to.</summary>
    public static Entry? Read(string file)
    {
        byte[] bytes;
        try
        {
            using var f = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var all = new MemoryStream();
            f.CopyTo(all);
            bytes = all.ToArray();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
        if (Json.Parse(bytes) is not JsonObject root) return null;
        var entry = new Entry(Json.NumberOnly(Json.At(root, "fetched_at")), Json.Str(root, "body"), Json.NumberOnly(Json.At(root, "throttled_until")), Json.Str(root, "owner"));
        // A field of another type: not our file format.
        return Json.At(root, "fetched_at") is not null && entry.FetchedAt is null || Json.At(root, "body") is not null && entry.Body is null
            || Json.At(root, "throttled_until") is not null && entry.ThrottledUntil is null ? null : entry;
    }

    /// <summary>Whole or not at all. Fails quietly: then the next poll asks the server again.</summary>
    public static void Write(Entry entry, string file)
    {
        var root = new JsonObject();
        if (entry.FetchedAt is { } at) root["fetched_at"] = at;
        if (entry.Body is { } body) root["body"] = body;
        if (entry.ThrottledUntil is { } until) root["throttled_until"] = until;
        if (entry.Owner is { } owner) root["owner"] = owner;
        var tmp = $"{file}.{Environment.ProcessId}";
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            System.IO.File.WriteAllBytes(tmp, Json.Bytes(root));
            for (var tries = 1; ; tries++)
            {
                try { System.IO.File.Move(tmp, file, true); return; }
                catch (Exception e) when (tries < 5 && e is (IOException or UnauthorizedAccessException)) { Thread.Sleep(50); }  // a reader that does not share
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Drop(() => System.IO.File.Delete(tmp)); }
    }

    /// <summary>
    /// The Mac's lock: a folder that only one can make; one older than `LockStale` belongs to a reader that died mid-request and is broken.
    /// .NET's CreateDirectory is content with a folder that is there, so an own empty folder is renamed to the lock's name: on Windows that
    /// fails, in one step, when the name is taken, whoever made it; and a program that makes the folder directly fails on ours.
    /// </summary>
    public static bool TryLock(string file, DateTimeOffset now)
    {
        var name = LockOf(file);
        if (Make(name)) return true;
        try
        {
            if (!Directory.Exists(name) || (now - Directory.GetLastWriteTimeUtc(name)).Duration() <= LockStale) return false;
            Directory.Delete(name, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
        return Make(name);
    }

    public static void Unlock(string file) => Drop(() => Directory.Delete(LockOf(file), true));

    private static bool Make(string name)
    {
        var mine = $"{name}.{Guid.NewGuid():N}";
        try
        {
            Directory.CreateDirectory(mine);
            Directory.Move(mine, name);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            Drop(() => Directory.Delete(mine));
            return false;
        }
    }

    private static string LockOf(string file) => Path.ChangeExtension(file, "lock");

    private static void Drop(Action delete)
    {
        try { delete(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
