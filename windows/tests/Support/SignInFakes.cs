using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests;

/// <summary>Made-up sign-ins and profile folders.</summary>
public static class Made
{
    public static string Login(string access = "qa-fake-access", string refresh = "qa-fake-refresh", double? expiresAt = 1, bool mcp = false)
    {
        var oauth = new JsonObject { ["accessToken"] = access, ["refreshToken"] = refresh };
        if (expiresAt is { } at) oauth["expiresAt"] = at;
        var root = new JsonObject { ["claudeAiOauth"] = oauth };
        if (mcp) root["mcpOAuth"] = McpServers();
        return root.ToJsonString();
    }

    private static JsonObject McpServers() => new() { ["srv"] = new JsonObject { ["accessToken"] = "qa-fake-mcp" } };
    public static string McpOnly() => new JsonObject { ["mcpOAuth"] = McpServers() }.ToJsonString();
    public static string Profile(string email) => new JsonObject { ["oauthAccount"] = new JsonObject { ["emailAddress"] = email } }.ToJsonString();

    /// <summary>A file written some time ago: a younger one is left to settle, which would slow every test down.</summary>
    public static string File(string path, string text)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        System.IO.File.WriteAllText(path, text);
        System.IO.File.SetLastWriteTimeUtc(path, DateTime.UtcNow.AddMinutes(-1));
        return path;
    }

    /// <summary>The field shape: 1 Claude Code login, 6 own logins with plain names and no `loginEmail`, 1 Codex login.</summary>
    public static List<Account> RealShape(string home) =>
    [
        new() { Name = "me@example.com", Kind = new AccountKind.Local(Path.Combine(home, ".claude")) },
        .. Enumerable.Range(1, 6).Select(n => new Account { Name = $"acct#{n}", Kind = new AccountKind.Remote() }),
        new() { Name = "codex@example.com", Kind = new AccountKind.Remote(), Provider = Provider.Codex },
    ];

    /// <summary>Every file below `folder`, with its content and time of writing.</summary>
    public static string Picture(string folder) => string.Join("\n", Directory.GetFileSystemEntries(folder, "*", SearchOption.AllDirectories)
        .Order(StringComparer.Ordinal).Select(p => Directory.Exists(p) ? p
            : $"{p} {System.IO.File.GetLastWriteTimeUtc(p).Ticks} {Convert.ToBase64String(System.IO.File.ReadAllBytes(p))}"));
}

/// <summary>The fake `claude` program, copied to a folder of its own with what it shall do.</summary>
public sealed record FakeClaude
{
    public string? Email { get; init; } = "me@example.com";  // null: leaves no .claude.json
    public string? Login { get; init; } = Made.Login();        // null: leaves no sign-in
    public string? RawProfile { get; init; }
    public int Exit { get; init; }
    public double Sleep { get; init; }
    public int Addresses { get; init; } = 1;

    /// <summary>`bin\claude.exe`; what it saw goes to `outDir`.</summary>
    public string Write(string bin, string outDir)
    {
        Directory.CreateDirectory(bin);
        var built = Built();
        foreach (var file in Directory.GetFiles(built))
        {
            var name = Path.GetFileName(file);
            var to = Path.Combine(bin, name is "FakeClaude" or "FakeClaude.exe" ? "claude.exe" : name);
            if (!System.IO.File.Exists(to)) System.IO.File.Copy(file, to);
        }
        var plan = new JsonObject
        {
            ["out"] = outDir, ["login"] = Login, ["profile"] = RawProfile ?? (Email is null ? null : Made.Profile(Email)),
            ["exit"] = Exit, ["sleep"] = Sleep, ["addresses"] = Addresses,
        };
        System.IO.File.WriteAllText(Path.Combine(bin, "fake.json"), plan.ToJsonString());
        return Path.Combine(bin, "claude.exe");
    }

    /// <summary>tests\FakeClaude\bin\[configuration]\net10.0, seen from a test project's own output folder.</summary>
    private static string Built()
    {
        var output = new DirectoryInfo(Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory));
        var built = Path.Combine(output.Parent!.Parent!.Parent!.Parent!.FullName, "FakeClaude", "bin", output.Parent.Name, "net10.0");
        return Directory.Exists(built) ? built : throw new InvalidOperationException("HARNESS: build tests/FakeClaude first: " + built);
    }
}

/// <summary>Starts a program on any system. The app's own starter is Windows only; its tests are in tests/Windows.</summary>
public sealed class PlainStarter : IProcessStarter
{
    public IRunningProcess Start(string exe, IReadOnlyList<string> arguments, IReadOnlyDictionary<string, string> environment, Action<string> output)
    {
        var info = new ProcessStartInfo(exe)
        {
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            UseShellExecute = false, CreateNoWindow = true, StandardOutputEncoding = Encoding.UTF8,
        };
        foreach (var a in arguments) info.ArgumentList.Add(a);
        info.Environment.Clear();
        foreach (var (k, v) in environment) info.Environment[k] = v;
        var process = new Process { StartInfo = info };
        process.OutputDataReceived += (_, e) => { if (e.Data is not null) output(e.Data + "\n"); };
        process.ErrorDataReceived += (_, e) => { if (e.Data is not null) output(e.Data + "\n"); };
        process.Start();
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
        return new Running(process);
    }

    private sealed class Running(Process process) : IRunningProcess
    {
        public Task<int> Exited { get; } = process.WaitForExitAsync().ContinueWith(_ => process.ExitCode, TaskScheduler.Default);
        public void Stop()
        {
            try { process.Kill(); }
            catch (InvalidOperationException) { }  // ended already
        }
        public void Dispose() => Stop();
    }
}

/// <summary>Stands in for the app's account list.</summary>
public sealed class TestList : IAccountList
{
    public List<Account> List { get; set; } = [];
    public IReadOnlyList<Account> Accounts => List;
    public int Refreshes { get; private set; }
    public AccountState ProbeAnswer { get; set; } = new AccountState.Idle();
    public List<Account> Probed { get; } = [];
    public Action? OnProbe { get; set; }
    public Task SetAccounts(IReadOnlyList<Account> list, IReadOnlyCollection<Guid> changed) { List = [.. list]; return Task.CompletedTask; }
    public Task Refresh() { Refreshes++; return Task.CompletedTask; }
    public Task<AccountState> Probe(Account account) { Probed.Add(account); OnProbe?.Invoke(); return Task.FromResult(ProbeAnswer); }
}

/// <summary>Answers the questions as told and keeps what was asked.</summary>
public sealed class TestQuestions : IQuestions
{
    /// <summary>The place to pick in the list, from the offered options; null = Cancel.</summary>
    public Func<IReadOnlyList<string>, int?> Pick { get; set; } = _ => 0;
    public bool Answer { get; set; } = true;
    public bool InFront { get; set; }
    public List<(string Title, IReadOnlyList<string> Options)> Choices { get; } = [];
    public List<(string Title, string Text)> Asked { get; } = [];
    public List<(string Title, string Text)> Told { get; } = [];
    public Task<int?> Choose(string title, string text, IReadOnlyList<string> options) { Choices.Add((title, options)); return Task.FromResult(Pick(options)); }
    public Task<bool> Ask(string title, string text, string yes, bool danger) { Asked.Add((title, text)); return Task.FromResult(Answer); }
    public Task Tell(string title, string text) { Told.Add((title, text)); return Task.CompletedTask; }
}

/// <summary>`MemorySecrets` that keeps what was written and deleted.</summary>
public sealed class RecordingSecrets : ISecretStore
{
    public MemorySecrets Inner { get; } = new();
    public List<(string Name, byte[] Secret)> Written { get; } = [];
    public List<string> Deleted { get; } = [];
    public Action? OnWrite { get; set; }
    /// <summary>The disk is full from the moment the server has renewed: a login with this text can't be saved.</summary>
    public string? Refuses { get; set; }
    public byte[] Read(string name) => Inner.Read(name);
    public void Write(string name, ReadOnlySpan<byte> secret) {
        if (Refuses is { } no && System.Text.Encoding.UTF8.GetString(secret).Contains(no)) throw new CredentialException(CredentialFault.BadPayload);
        Inner.Write(name, secret); Written.Add((name, secret.ToArray())); OnWrite?.Invoke(); }
    public bool Delete(string name) { Deleted.Add(name); return Inner.Delete(name); }
}

/// <summary>Everything of the sign-in code on one made-up home.</summary>
public sealed class LoginApp : IDisposable
{
    private readonly TestDirs dirs = new();
    public AppHome Home { get; }
    public LoginFiles Files { get; }
    public ClaudeProfiles Profiles { get; }
    public RecordingSecrets Secrets { get; } = new();
    public TestList List { get; } = new();
    public TestQuestions Questions { get; } = new();
    public ClaudeSignIn SignIn { get; }
    public CredentialStore Credentials { get; }

    public LoginApp(Uri? server = null)
    {
        Home = dirs.Home();
        Files = new(Home, TimeProvider.System);
        Profiles = new(Home, Files, TimeProvider.System);
        SignIn = new(Home, Files, new PlainStarter(), TimeProvider.System);
        // Port 9 ("discard"): nothing listens, so a request that should not happen fails instead of leaving the computer.
        Credentials = new(Profiles, Secrets, Endpoints.Test(Home, server ?? new Uri("http://127.0.0.1:9/")), TimeProvider.System);
    }

    public SignInFlow Flow() => new(SignIn, Credentials, List, Questions);
    public AccountChanges Changes() => new(Home, Files, Profiles, Credentials, List, Questions, (_, state) => state is AccountState.NeedsReauth ? "Login token expired" : null);

    /// <summary>The fake where `SignIn.FindClaude` looks first. Returns the folder with what it saw.</summary>
    public string Install(FakeClaude fake)
    {
        var seen = dirs.New();
        fake.Write(Path.Combine(Home.UserHome, ".local", "bin"), seen);
        return seen;
    }

    public string In(params string[] parts) => Path.Combine([Home.UserHome, .. parts]);
    public string SignInFolder => Home.File("sign-in");
    public string[] Leftovers() => Directory.Exists(SignInFolder) ? Directory.GetFileSystemEntries(SignInFolder).Select(p => Path.GetFileName(p)).ToArray() : [];
    public void Dispose() => dirs.Dispose();
}

/// <summary>A token server on this computer: answers each renewal with the next of `Answers` (status, body).</summary>
public sealed class TokenServer : IDisposable
{
    private readonly TcpListener listener = new(IPAddress.Loopback, 0);
    public List<string> Requests { get; } = [];
    public Queue<(int Status, string Body)> Answers { get; } = new();
    public Uri Address { get; }
    /// <summary>Answers with the time, as a real server does.</summary>
    public bool Dated { get; set; }

    public TokenServer()
    {
        listener.Start();
        Address = new($"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}/");
        _ = Serve();
    }

    private async Task Serve()
    {
        try
        {
            while (true)
            {
                using var client = await listener.AcceptTcpClientAsync();
                var stream = client.GetStream();
                var got = new StringBuilder();
                var buffer = new byte[4096];
                int head, length = 0;
                while (true)
                {
                    var n = await stream.ReadAsync(buffer);
                    got.Append(Encoding.ASCII.GetString(buffer, 0, n));
                    var text = got.ToString();
                    head = text.IndexOf("\r\n\r\n", StringComparison.Ordinal);
                    if (n == 0) break;
                    if (head < 0) continue;
                    var line = text[..head].Split("\r\n").FirstOrDefault(l => l.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase));
                    length = line is null ? 0 : int.Parse(line[15..]);
                    if (text.Length >= head + 4 + length) break;
                }
                lock (Requests) Requests.Add(got.ToString()[(head + 4)..]);
                var (status, body) = Answers.Count > 0 ? Answers.Dequeue() : (500, "");
                if (status == 0) continue;  // hang up without an answer
                var reply = $"HTTP/1.1 {status} x\r\nContent-Type: application/json{(Dated ? $"\r\nDate: {DateTimeOffset.UtcNow:R}" : "")}\r\nContent-Length: {Encoding.UTF8.GetByteCount(body)}\r\nConnection: close\r\n\r\n{body}";
                await stream.WriteAsync(Encoding.UTF8.GetBytes(reply));
            }
        }
        catch (Exception e) when (e is SocketException or ObjectDisposedException or IOException) { }
    }

    public void Dispose() => listener.Stop();
}
