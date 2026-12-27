namespace AgentsMonitor;

/// <summary>`UsageClient.fetch` with a shared file: one request per folder and `SharedUsageCache.MinAge`, for every program that uses the cache.</summary>
public sealed class FolderUsageCache(AppHome home, TimeProvider clock) : IUsageCache
{
    private static readonly TimeSpan Look = TimeSpan.FromSeconds(0.5);

    public async Task<UsageSnapshot> Through(string folder, string? owner, Func<Task<UsageReply>> ask, CancellationToken stop)
    {
        var file = SharedUsageCache.File(folder, home);
        for (var i = 0; i < 20; i++)  // up to 10 s while another reader's request is under way
        {
            switch (SharedUsageCache.Decide(SharedUsageCache.Read(file, owner), clock.GetUtcNow()))
            {
                case SharedUsageCache.Decision.Use use: return UsageSnapshot.DecodeClaude(System.Text.Encoding.UTF8.GetBytes(use.Body), clock.GetUtcNow());
                case SharedUsageCache.Decision.Throttled: throw new UsageException(UsageFault.RateLimited);
            }
            if (SharedUsageCache.TryLock(file, clock.GetUtcNow()))
            {
                try { return await Ask(file, owner, ask); }
                finally { SharedUsageCache.Unlock(file); }
            }
            await Task.Delay(Look, clock, stop);
        }
        throw new UsageException(UsageFault.RateLimited);
    }

    private async Task<UsageSnapshot> Ask(string file, string? owner, Func<Task<UsageReply>> ask)
    {
        var reply = await ask();
        var now = clock.GetUtcNow();
        if (reply.Status == 429)
            SharedUsageCache.Write((SharedUsageCache.Read(file, owner) ?? new(Owner: owner)) with
                { ThrottledUntil = Json.Epoch(now + (reply.RetryAfter ?? SharedUsageCache.DefaultRetryAfter)) }, file);
        var snapshot = UsageSnapshot.DecodeClaude(Http.CheckedBody(reply, forbidden: false), now);
        SharedUsageCache.Write(new(Json.Epoch(now), System.Text.Encoding.UTF8.GetString(reply.Body), 0, owner), file);
        return snapshot;
    }

    /// <summary>The last cached answer of who is signed in there now, however old.</summary>
    public UsageSnapshot? Last(string folder, string? email)
    {
        var owner = email is null ? null : CredentialStore.OwnerOf(email);
        if (SharedUsageCache.Read(SharedUsageCache.File(folder, home), owner) is not { Body: { } body, FetchedAt: { } at }) return null;
        try { return UsageSnapshot.DecodeClaude(System.Text.Encoding.UTF8.GetBytes(body), DateTimeOffset.UnixEpoch.AddSeconds(at)); }
        catch (UsageException) { return null; }
    }
}
