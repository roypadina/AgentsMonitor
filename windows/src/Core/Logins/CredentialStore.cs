// OAuth refresh-grant endpoint/params and writeback-merge logic adapted from
// Claude-Usage-Tracker's ClaudeCodeSyncService (docs/reference-ccsync.swift, vendored
// copy), MIT License:
//
//   Copyright (c) Claude-Usage-Tracker contributors
//   Permission is hereby granted, free of charge, to any person obtaining a copy of
//   this software and associated documentation files, to deal in the Software without
//   restriction, including without limitation the rights to use, copy, modify, merge,
//   publish, distribute, sublicense, and/or sell copies of the Software, subject to
//   inclusion of this notice in all copies or substantial portions of the Software.
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.

using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Text.Json.Nodes;

namespace AgentsMonitor;

/// <summary>
/// Local vs own policy. Local sign-ins belong to Claude Code and Codex and are never renewed here: that would consume their single-use refresh
/// token and force them to sign in again. Own logins are ours: we renew them and save the new one before it is used.
/// Only one running copy may do that: take the <see cref="InstanceLock"/> first.
/// </summary>
public sealed class CredentialStore(ClaudeProfiles profiles, ISecretStore secrets, Endpoints endpoints, TimeProvider clock) : ICredentials
{
    private const string ClientId = "9d1c250a-e61b-44d9-88ed-5944d1962f5e";
    private static readonly TimeSpan Leeway = TimeSpan.FromSeconds(60), Patience = TimeSpan.FromSeconds(5), Look = TimeSpan.FromSeconds(0.5);
    /// <summary>A caller waits `CallerWait`. The request itself goes on longer: once the server has renewed, its answer is the only copy of the new login.</summary>
    private static readonly TimeSpan CallerWait = TimeSpan.FromSeconds(10), TimeOut = TimeSpan.FromSeconds(60);

    /// <summary>One own login. Its gate is held for renewing, replacing and removing.</summary>
    private sealed class Own
    {
        public readonly SemaphoreSlim Gate = new(1, 1);
        /// <summary>A renewed login that could not be saved yet: the only copy, the one on the disk is used up.</summary>
        public byte[]? Unsaved;
        /// <summary>The refresh token the server refused, as a hash, and its answer.</summary>
        public (string Hash, int Status)? Refused;
        /// <summary>The access token handed out last, and the one the login got when the server had refused it before its time.</summary>
        public string? Given, RenewedEarly;
        /// <summary>How long a token renewed by this run lasts, by a timer nobody sets: the saved end time is the server's, the PC's clock may be wrong.</summary>
        public (string Token, long From, TimeSpan For)? Lasts;
    }

    private readonly ConcurrentDictionary<Guid, Own> own = [];
    /// <summary>Per folder the token handed out last, and the login whose renewal was waited for in vain.</summary>
    private readonly ConcurrentDictionary<string, string> given = new(StringComparer.OrdinalIgnoreCase);
    private readonly ConcurrentDictionary<string, LocalLogin> waited = new(StringComparer.OrdinalIgnoreCase);

    // Redirects off: a refresh token never follows to another address.
    private readonly HttpClient http = new(new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false, PooledConnectionLifetime = TimeSpan.FromMinutes(5) })
    {
        Timeout = Timeout.InfiniteTimeSpan,  // `TimeOut`, by the clock
        DefaultRequestHeaders = { UserAgent = { new ProductInfoHeaderValue("AgentsMonitor", typeof(CredentialStore).Assembly.GetName().Version?.ToString(3)) } },
    };

    /// <summary>The name of an account's own login among the app's secrets.</summary>
    public static string SecretName(Guid accountId) => "AgentsMonitor-account-" + Json.Id(accountId);

    /// <summary>
    /// As the interface says. A renewal that did not come through (no answer, 5xx, 429) throws a <see cref="UsageException"/>, so that it reads as a
    /// failed check and is tried again at the next poll; RefreshFailed means the login is used up.
    /// </summary>
    public Task<Credential> For(Account account, bool after401, CancellationToken stop) => Task.Run(() => (account.Provider, account.Kind) switch
    {
        (Provider.Claude, AccountKind.Local l) => Local(l.ConfigDirPath, profiles.Login, after401, stop),
        (Provider.Codex, AccountKind.Local l) => Local(l.ConfigDirPath, profiles.CodexLogin, after401, stop),
        // A renewal that has begun goes on to its end when the caller stops waiting: its answer is the only copy of the new login.
        (Provider.Claude, AccountKind.Remote) => Waiting(OwnLogin(account.Id, after401, stop), stop),
        _ => throw new CredentialException(CredentialFault.NotFound),
    }, stop);

    private async Task<Credential> Local(string configDir, Func<string, bool, CancellationToken, Task<LocalLogin?>> read, bool after401, CancellationToken stop)
    {
        var until = clock.GetUtcNow() + Patience;
        given.TryGetValue(configDir, out var refused);
        for (var fresh = after401; ; fresh = false)
        {
            var login = await read(configDir, fresh, stop) ?? throw new CredentialException(CredentialFault.NotFound);
            if (login.Fault is { } fault) throw new CredentialException(fault);
            // Never send a token we know is dead: the endpoint answers expired tokens with 429 (not 401), which reads as "throttled" forever.
            var usable = login.Token != "" && !login.Expired(clock.GetUtcNow());
            // The file's owner may be writing a new one just now. Waited for once per expired login, not at every poll.
            var wait = after401 ? login.Token == refused : !usable && !(waited.TryGetValue(configDir, out var w) && w == login);
            if (wait && clock.GetUtcNow() < until)
            {
                await Task.Delay(Look, clock, stop);
                continue;
            }
            if (!usable)
            {
                waited[configDir] = login;
                throw new UsageException(UsageFault.Unauthorized);
            }
            given[configDir] = login.Token;
            var owner = login.AccountId ?? login.Email ?? await profiles.Email(configDir, stop: stop) ?? "token " + login.Token;  // unknown is not the same as another unknown one
            return new(login.Token, login.AccountId, OwnerOf(owner));
        }
    }

    private async Task<Credential> Waiting(Task<Credential> login, CancellationToken stop)
    {
        try { return await login.WaitAsync(CallerWait, clock, stop); }
        catch (TimeoutException) { throw new UsageException(UsageFault.Transport, detail: "timed out"); }
    }

    private async Task<Credential> OwnLogin(Guid id, bool after401, CancellationToken stop)
    {
        var o = own.GetOrAdd(id, _ => new());
        await o.Gate.WaitAsync(stop);
        try
        {
            SaveLate(id, o);
            var data = o.Unsaved ?? secrets.Read(SecretName(id));
            if (Field(data, "accessToken") is not { } token) throw new CredentialException(CredentialFault.BadPayload);
            // Renewed while the clock ran ahead, a login claims to last longer than it does. The server's word counts, once per login.
            var early = after401 && token == o.Given && token != o.RenewedEarly;
            // No expiry info in the login = assume valid.
            var valid = o.Lasts is { } l && l.Token == token ? clock.GetElapsedTime(l.From) < l.For - Leeway
                : Json.Num(OAuth(data), "expiresAt") is not { } raw || Json.Epoch(clock.GetUtcNow() + Leeway) < ExpiresAtSeconds(raw);
            if (!early && valid)
            {
                o.Given = token;
                return new(token);
            }

            if (Field(data, "refreshToken") is not { Length: > 0 } refresh) throw new CredentialException(CredentialFault.RefreshFailed, -1);
            var hash = Paths.HashOf(refresh);
            if (o.Refused is { } no && no.Hash == hash) throw new CredentialException(CredentialFault.RefreshFailed, no.Status);
            stop.ThrowIfCancellationRequested();  // the last moment: from the request on it goes to its end
            // A disk that takes the login as it is will take the new one. If not, better an old login that still works than a new one lost.
            if (o.Unsaved is null) secrets.Write(SecretName(id), data);
            RefreshResponse answer;
            try { answer = await Renew(refresh); }
            catch (CredentialException e) { o.Refused = (hash, e.Status); throw; }
            // From here on the old refresh token is used up: `Unsaved` before the write, so that nothing that goes wrong there loses the new one.
            o.Unsaved = MergeCredentials(data, answer, answer.At ?? clock.GetUtcNow());
            SaveLate(id, o);
            o.Given = answer.AccessToken;
            o.Lasts = (answer.AccessToken, clock.GetTimestamp(), TimeSpan.FromSeconds(Math.Clamp(answer.ExpiresIn, 0, 1e9)));
            if (early) o.RenewedEarly = answer.AccessToken;
            return new(answer.AccessToken);
        }
        finally { o.Gate.Release(); }
    }

    private void SaveLate(Guid id, Own o)
    {
        if (o.Unsaved is null) return;
        try
        {
            secrets.Write(SecretName(id), o.Unsaved);
            o.Unsaved = null;
        }
        catch (CredentialException) { }  // tried again at the next call; until then it is used from memory
    }

    /// <summary>
    /// Saves a login as the account's own: only its `claudeAiOauth`, never what else is in the pasted text. Throws BadPayload, with nothing
    /// overwritten, when it has no access token, when it could not renew itself but would replace a login (`replacing`), or when it cannot be saved.
    /// </summary>
    public Task Store(JsonObject login, Guid accountId, bool replacing) => Task.Run(async () =>
    {
        var data = Json.Bytes(new JsonObject { ["claudeAiOauth"] = Json.Obj(login, "claudeAiOauth")?.DeepClone() });
        if (Field(data, "accessToken") is not { Length: > 0 } || replacing && Field(data, "refreshToken") is not { Length: > 0 })
            throw new CredentialException(CredentialFault.BadPayload);
        var o = own.GetOrAdd(accountId, _ => new());
        await o.Gate.WaitAsync();
        try
        {
            secrets.Write(SecretName(accountId), data);
            (o.Unsaved, o.Refused, o.Given, o.RenewedEarly) = (null, null, null, null);
        }
        finally { o.Gate.Release(); }
    });

    /// <summary>Which of these accounts already has this login (by the token that renews it, else the access token).</summary>
    internal Task<Guid?> HolderOf(JsonObject login, IEnumerable<Guid> accounts) => Task.Run(() =>
    {
        var given = Json.Obj(login, "claudeAiOauth");
        var field = Json.Str(given, "refreshToken") is { Length: > 0 } ? "refreshToken" : "accessToken";
        var token = Json.Str(given, field);
        foreach (var id in accounts.ToArray())
        {
            try { if (Field(own.GetValueOrDefault(id)?.Unsaved ?? secrets.Read(SecretName(id)), field) == token) return id; }
            catch (CredentialException) { }  // can't be read: nothing to compare with
        }
        return (Guid?)null;
    });

    /// <summary>Deletes the account's own login; true when nothing is left. The account list without the account is saved before this.</summary>
    public Task<bool> Remove(Guid accountId) => Task.Run(async () =>
    {
        var o = own.GetOrAdd(accountId, _ => new());
        await o.Gate.WaitAsync();
        try
        {
            o.Unsaved = null;
            return secrets.Delete(SecretName(accountId));
        }
        finally { o.Gate.Release(); }
    });

    /// <summary>Ends when no renewal is under way, after one more try to save what could not be saved. Quitting waits for it: a renewal cut short can cost the login.</summary>
    public Task Finish() => Task.Run(() => Task.WhenAll(own.Select(async p =>
    {
        await p.Value.Gate.WaitAsync();
        try { SaveLate(p.Key, p.Value); }
        finally { p.Value.Gate.Release(); }
    })));

    // Network

    /// <param name="At">When the server gave the answer, by its own clock.</param>
    internal sealed record RefreshResponse(string AccessToken, string? RefreshToken, double ExpiresIn, DateTimeOffset? At = null)
    {
        public override string ToString() => "answer";
    }

    /// <summary>CredentialException = the server refused the token. Everything else says nothing about it.</summary>
    private async Task<RefreshResponse> Renew(string refreshToken)
    {
        using var body = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["grant_type"] = "refresh_token", ["refresh_token"] = refreshToken,
            ["client_id"] = ClientId,  // the one the sign-in was made with: `ClaudeSignIn` passes no other on
        });
        using var limit = new CancellationTokenSource(TimeOut, clock);
        int status;
        byte[] bytes;
        DateTimeOffset? at;
        try
        {
            using var response = await http.PostAsync(endpoints.ClaudeToken, body, limit.Token);
            status = (int)response.StatusCode;
            at = response.Headers.Date;
            bytes = await response.Content.ReadAsByteArrayAsync(limit.Token);
        }
        catch (Exception e) when (e is HttpRequestException or IOException or OperationCanceledException) { throw Unreachable(e); }
        switch (status)
        {
            case 200:
                var root = Json.Parse(bytes);
                // Without a usable end time the login counts for an hour: renewing it at every check would risk it.
                return Json.Str(root, "access_token") is { Length: > 0 } access
                    ? new(access, Json.Str(root, "refresh_token") is { Length: > 0 } next ? next : null, Json.Num(root, "expires_in") is { } seconds and >= 1 ? seconds : 3600, at)
                    : throw new UsageException(UsageFault.Decode, status, "renewal");  // a hotel's sign-in page, for one
            case 429: throw new UsageException(UsageFault.RateLimited, status);
            // Only these two are the server's word on the login, and only in its own words. A 403, or a page instead of JSON, may be a firewall's.
            case 400 or 401 when Json.At(Json.Parse(bytes), "error") is not null: throw new CredentialException(CredentialFault.RefreshFailed, status);
            default: throw new UsageException(UsageFault.Http, status);
        }
    }

    /// <summary>A failed request as a short reason ("timed out").</summary>
    internal static UsageException Unreachable(Exception e) => new(UsageFault.Transport, detail: e is OperationCanceledException ? "timed out"
        : (e as HttpRequestException)?.HttpRequestError switch
        {
            HttpRequestError.NameResolutionError => "server not found",
            HttpRequestError.ConnectionError => "connection refused",
            HttpRequestError.SecureConnectionError => "secure connection failed",
            _ => "connection lost",
        });

    // Pure helpers

    /// <summary><see cref="Credential.Owner"/> for an account id or email.</summary>
    internal static string OwnerOf(string who) => Paths.HashOf(who.ToLowerInvariant())[..16];

    /// <summary>Accepts an `expiresAt` in either milliseconds or seconds and returns seconds since 1970.</summary>
    internal static double ExpiresAtSeconds(double raw) => raw > 1e12 ? raw / 1000 : raw;

    /// <summary>The login with the renewed tokens, every other field kept. `expiresAt` is written in milliseconds (how Claude Code persists it).</summary>
    internal static byte[]? MergeCredentials(byte[] login, RefreshResponse refreshed, DateTimeOffset now)
    {
        if (Json.Parse(login) is not JsonObject root || Json.Obj(root, "claudeAiOauth") is not { } oauth) return null;
        oauth["accessToken"] = refreshed.AccessToken;
        if (refreshed.RefreshToken is { } next) oauth["refreshToken"] = next;
        oauth["expiresAt"] = now.ToUnixTimeMilliseconds() + (long)refreshed.ExpiresIn * 1000;
        return Json.Bytes(root);
    }

    /// <summary>Keeps only `claudeAiOauth` (the file may also hold MCP logins) and insists on both tokens.</summary>
    internal static JsonObject? LoginOnly(JsonObject? login) =>
        Json.Obj(login, "claudeAiOauth") is { } oauth && Json.Str(oauth, "accessToken") is { Length: > 0 } && Json.Str(oauth, "refreshToken") is { Length: > 0 }
            ? new() { ["claudeAiOauth"] = oauth.DeepClone() } : null;

    private static JsonObject? OAuth(byte[] login) => Json.Obj(Json.Parse(login), "claudeAiOauth");
    private static string? Field(byte[] login, string key) => Json.Str(OAuth(login), key);
}
