using System.ComponentModel;
using System.Diagnostics;

namespace AgentsMonitor;

internal sealed class GeminiRunner
{
    private static readonly TimeSpan HoldGood = TimeSpan.FromMinutes(10);
    private static readonly TimeSpan HoldFailed = TimeSpan.FromMinutes(2);
    private static readonly TimeSpan Timeout = TimeSpan.FromSeconds(30);
    private const int MaxOutput = 1_000_000;

    private readonly TimeProvider time;
    private readonly Func<Task<GeminiResult>> run;
    private readonly Lock gate = new();
    private (DateTimeOffset At, GeminiResult Result)? last;
    private Task<GeminiResult>? running;

    public GeminiRunner(AppHome home, TimeProvider time) : this(time, () => Ask(home, time)) { }

    internal GeminiRunner(TimeProvider time, Func<Task<GeminiResult>> run) => (this.time, this.run) = (time, run);

    public Task<GeminiResult> Usage(bool fresh, CancellationToken stop)
    {
        stop.ThrowIfCancellationRequested();
        lock (gate)
        {
            if (running is null && !fresh && last is { } saved
                && time.GetUtcNow() - saved.At is var age && age >= TimeSpan.Zero  // the clock was set back
                && age < (saved.Result.Fault is null ? HoldGood : HoldFailed))
                return Task.FromResult(saved.Result);

            // A canceled caller stops waiting without interrupting the answer other callers share.
            return (running ??= Task.Run(RunAndRemember)).WaitAsync(stop);
        }
    }

    private async Task<GeminiResult> RunAndRemember()
    {
        GeminiResult? result = null;
        try
        {
            result = await run();
            return result;
        }
        finally
        {
            lock (gate)
            {
                if (result is not null) last = (time.GetUtcNow(), result);
                running = null;
            }
        }
    }

    private static string LocalAppData(AppHome home) => home.MadeUp
        ? Path.Combine(home.UserHome, "AppData", "Local")
        : Path.GetDirectoryName(home.Data)!;

    internal static string? ToolPath(AppHome home)
    {
        var local = LocalAppData(home);
        string[] candidates =
        [
            Path.Combine(local, "agy", "bin", "agy.exe"),
            Path.Combine(local, "Microsoft", "WinGet", "Links", "agy.exe"),
            Path.Combine(home.UserHome, ".local", "bin", "agy.exe"),
        ];

        foreach (var path in candidates)
        {
            if (!File.Exists(path)) continue;
            try
            {
                var resolved = Resolve(path);
                if (resolved is not null && Path.GetFileName(resolved).Equals("agy.exe", StringComparison.OrdinalIgnoreCase)
                    && File.Exists(resolved) && !InProgramFolder(resolved))
                    return resolved;
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
        return null;
    }

    private static string? Resolve(string path, int links = 0)
    {
        var parent = Path.GetDirectoryName(path);
        if (parent is null) return path;
        if (links == 40) return null;

        var resolvedParent = Resolve(parent, links);
        if (resolvedParent is null || InProgramFolder(resolvedParent)) return null;
        var candidate = Path.Combine(resolvedParent, Path.GetFileName(path));
        FileSystemInfo entry = Directory.Exists(candidate) ? new DirectoryInfo(candidate) : new FileInfo(candidate);
        return entry.ResolveLinkTarget(returnFinalTarget: false) is { } target ? Resolve(target.FullName, links + 1) : candidate;
    }

    private static bool InProgramFolder(string path) =>
        path.Split(Path.DirectorySeparatorChar).Any(part =>
            part.Equals("Antigravity", StringComparison.OrdinalIgnoreCase)
            || part.Equals("Gemini", StringComparison.OrdinalIgnoreCase)
            || part.Equals("Antigravity.app", StringComparison.OrdinalIgnoreCase)
            || part.Equals("Gemini.app", StringComparison.OrdinalIgnoreCase));

    private static async Task<GeminiResult> Ask(AppHome home, TimeProvider time)
    {
        var tool = ToolPath(home);
        if (tool is null) return GeminiFault.ToolMissing;

        try
        {
            var work = Directory.CreateTempSubdirectory("agentsmonitor-gemini-");
            try { return await Run(tool, work.FullName, home, time); }
            finally
            {
                try { work.Delete(recursive: true); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
        catch (Win32Exception) { return GeminiFault.Failed; }
        catch (IOException) { return GeminiFault.Failed; }
        catch (UnauthorizedAccessException) { return GeminiFault.Failed; }
    }

    private static async Task<GeminiResult> Run(string tool, string work, AppHome home, TimeProvider time)
    {
        var start = new ProcessStartInfo(tool)
        {
            WorkingDirectory = work,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        start.ArgumentList.Add("usage");
        start.ArgumentList.Add("--json");
        SetEnvironment(start, tool, work, home);

        using var deadline = new CancellationTokenSource(Timeout, time);
        var stop = deadline.Token;
        var tooBig = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var process = Process.Start(start);
        if (process is null) return GeminiFault.Failed;

        using var stdout = process.StandardOutput;
        using var stderr = process.StandardError;
        var bytes = 0;
        try
        {
            process.StandardInput.Close();
            var output = Capture(stdout.BaseStream);
            var errors = Capture(stderr.BaseStream);
            await Task.WhenAny(process.WaitForExitAsync(), tooBig.Task).WaitAsync(stop);
            // A child the tool leaves running can keep the pipes open. What the tool itself said is there by now.
            if (!tooBig.Task.IsCompleted) await Task.WhenAny(Task.WhenAll(output.Done, errors.Done), Task.Delay(TimeSpan.FromSeconds(1)));
            if (tooBig.Task.IsCompleted) return GeminiFault.Unreadable;
            return Gemini.Read(process.ExitCode, output.Bytes, errors.Bytes, time.GetUtcNow());
        }
        catch (OperationCanceledException) when (stop.IsCancellationRequested)
        {
            return GeminiFault.TimedOut;
        }
        finally
        {
            try
            {
                if (stop.IsCancellationRequested || tooBig.Task.IsCompleted || !process.HasExited)
                {
                    process.Kill(entireProcessTree: true);
                    // A process Windows cannot end must not keep Gemini from ever being asked again.
                    await process.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(5));
                }
            }
            catch (InvalidOperationException) { }
            catch (Win32Exception) { }
            catch (AggregateException) { }
            catch (TimeoutException) { }
        }

        Captured Capture(Stream stream)
        {
            var captured = new Captured();
            captured.Done = Read();
            return captured;

            async Task Read()
            {
                var buffer = new byte[8192];
                try
                {
                    int read;
                    while ((read = await stream.ReadAsync(buffer, stop)) != 0)
                    {
                        if (Interlocked.Add(ref bytes, read) > MaxOutput)
                        {
                            tooBig.TrySetResult();
                            break;
                        }
                        captured.Add(buffer.AsSpan(0, read));
                    }
                }
                catch (Exception e) when (e is IOException or ObjectDisposedException or OperationCanceledException) { }
            }
        }
    }

    private sealed class Captured
    {
        private readonly MemoryStream said = new();
        public Task Done = Task.CompletedTask;
        public byte[] Bytes { get { lock (said) return said.ToArray(); } }
        public void Add(ReadOnlySpan<byte> more) { lock (said) said.Write(more); }
    }

    private static void SetEnvironment(ProcessStartInfo start, string tool, string work, AppHome home)
    {
        start.Environment.Clear();
        string[] allowed =
        [
            "SystemRoot", "SystemDrive", "USERPROFILE", "HOMEDRIVE", "HOMEPATH", "USERNAME",
            "APPDATA", "LOCALAPPDATA", "ProgramData", "TEMP", "TMP", "ComSpec", "PATHEXT",
        ];
        foreach (var name in allowed)
            if (Environment.GetEnvironmentVariable(name) is { } value)
                start.Environment[name] = value;

        if (home.MadeUp)
        {
            start.Environment["USERPROFILE"] = home.UserHome;
            start.Environment["HOMEDRIVE"] = Path.GetPathRoot(home.UserHome)!.TrimEnd(Path.DirectorySeparatorChar);
            start.Environment["HOMEPATH"] = home.UserHome[start.Environment["HOMEDRIVE"]!.Length..];
            start.Environment["USERNAME"] = "Work";
            start.Environment["APPDATA"] = Path.Combine(home.UserHome, "AppData", "Roaming");
            start.Environment["LOCALAPPDATA"] = LocalAppData(home);
            start.Environment["ProgramData"] = home.Data;
            start.Environment["TEMP"] = work;
            start.Environment["TMP"] = work;
        }

        var system = Environment.SystemDirectory;
        var toolFolder = Path.GetDirectoryName(tool)!;
        start.Environment["PATH"] = system.Length == 0 ? toolFolder : toolFolder + Path.PathSeparator + system;
        start.Environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true";
    }
}
