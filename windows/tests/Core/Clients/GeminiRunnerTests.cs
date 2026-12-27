using System.Diagnostics;
using System.Globalization;

namespace AgentsMonitor.Tests;

public sealed class GeminiRunnerTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 20, 12, 0, 0, TimeSpan.Zero);
    private static CancellationToken Stop => TestContext.Current.CancellationToken;

    [Theory]
    [InlineData(true, 10)]
    [InlineData(false, 2)]
    public async Task WaitsFromCompletionAndFreshSkipsTheWait(bool good, int minutes)
    {
        var clock = new TestClock(Now);
        var calls = 0;
        var result = new GeminiResult(null, good ? null : GeminiFault.Failed);
        var runner = new GeminiRunner(clock, () =>
        {
            Interlocked.Increment(ref calls);
            clock.Advance(TimeSpan.FromSeconds(15));
            return Task.FromResult(result);
        });

        Assert.Same(result, await runner.Usage(false, Stop));
        clock.Advance(TimeSpan.FromMinutes(minutes) - TimeSpan.FromTicks(1));
        Assert.Same(result, await runner.Usage(false, Stop));
        Assert.Equal(1, calls);
        clock.Advance(TimeSpan.FromTicks(1));
        Assert.Same(result, await runner.Usage(false, Stop));
        Assert.Equal(2, calls);
        Assert.Same(result, await runner.Usage(true, Stop));
        Assert.Equal(3, calls);
    }

    [Fact]
    public async Task AnAnswerFromAClockThatWasAheadIsAskedAgain()
    {
        var clock = new TestClock(Now.AddDays(3));
        var calls = 0;
        var runner = new GeminiRunner(clock, () =>
        {
            Interlocked.Increment(ref calls);
            return Task.FromResult(new GeminiResult(null, null));
        });

        await runner.Usage(false, Stop);
        clock.Set(Now);
        await runner.Usage(false, Stop);
        Assert.Equal(2, calls);
    }

    [Fact]
    public async Task FreshCallSharesAnInFlightRun()
    {
        var clock = new TestClock(Now);
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource<GeminiResult>(TaskCreationOptions.RunContinuationsAsynchronously);
        var calls = 0;
        var runner = new GeminiRunner(clock, () =>
        {
            Interlocked.Increment(ref calls);
            started.TrySetResult();
            return release.Task;
        });

        using var canceled = new CancellationTokenSource();
        var first = runner.Usage(false, canceled.Token);
        await started.Task.WaitAsync(Stop);
        var second = runner.Usage(true, Stop);
        await canceled.CancelAsync();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => first);
        var result = new GeminiResult(null, GeminiFault.SignedOut);
        release.SetResult(result);
        Assert.Same(result, await second);
        Assert.Equal(1, calls);
    }

    [Fact]
    public void SearchesOnlyTheThreePlacesInOrder()
    {
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var first = Tool(home, "AppData", "Local", "agy", "bin", "agy.exe");
        var second = Tool(home, "AppData", "Local", "Microsoft", "WinGet", "Links", "agy.exe");
        var third = Tool(home, ".local", "bin", "agy.exe");
        File.WriteAllText(Tool(home, "agy.exe"), "");
        File.WriteAllText(Path.ChangeExtension(first, ".cmd"), "");
        Assert.Null(GeminiRunner.ToolPath(home));

        File.WriteAllText(third, "user");
        File.WriteAllText(second, "winget");
        File.WriteAllText(first, "local");
        Assert.Equal("local", File.ReadAllText(Assert.IsType<string>(GeminiRunner.ToolPath(home))));
        File.Delete(first);
        Assert.Equal("winget", File.ReadAllText(Assert.IsType<string>(GeminiRunner.ToolPath(home))));
        File.Delete(second);
        Assert.Equal("user", File.ReadAllText(Assert.IsType<string>(GeminiRunner.ToolPath(home))));
    }

    [Fact]
    public void RefusesLinkedCopiesAndLinkedCommandScripts()
    {
        // Creating links may require privileges on Windows.
        if (OperatingSystem.IsWindows()) return;
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var first = Tool(home, "AppData", "Local", "agy", "bin", "agy.exe");
        var second = Tool(home, "AppData", "Local", "Microsoft", "WinGet", "Links", "agy.exe");
        var third = Tool(home, ".local", "bin", "agy.exe");
        var program = Tool(home, "Programs", "Antigravity", "bin", "agy.exe");
        var command = Tool(home, "Tools", "agy.cmd");
        File.WriteAllText(command, "");
        File.WriteAllText(program, "");

        var linkedFolder = Path.Combine(home.UserHome, "Tools", "linked");
        Directory.CreateSymbolicLink(linkedFolder, Path.GetDirectoryName(program)!);
        File.CreateSymbolicLink(first, Path.Combine(linkedFolder, "agy.exe"));
        File.CreateSymbolicLink(second, command);
        Assert.Null(GeminiRunner.ToolPath(home));

        var standalone = Tool(home, "Tools", "agy.exe");
        File.WriteAllText(standalone, "standalone");
        File.CreateSymbolicLink(third, standalone);
        Assert.Equal("standalone", File.ReadAllText(Assert.IsType<string>(GeminiRunner.ToolPath(home))));
    }

    [Fact]
    public async Task StandInReceivesOnlyTheUsageCommand()
    {
        if (OperatingSystem.IsWindows()) return;
        using var dirs = new TestDirs();
        var home = dirs.Home();
        StandIn(home, """
            [ "$#" = 2 ] && [ "$1" = usage ] && [ "$2" = --json ] || exit 1
            [ "$AGY_CLI_DISABLE_AUTO_UPDATE" = true ] && [ "${PATH%%:*}" = "${0%/*}" ] || exit 1
            [ "$USERNAME" = Work ] && [ "$(pwd -P)" = "$(cd "$TEMP" && pwd -P)" ] || exit 1
            [ -z "$HOME" ] || exit 1
            for item in .[!.]* ..?* *; do
                [ ! -e "$item" ] || exit 1
            done
            if read -r input; then exit 1; fi
            printf 'Authentication required' >&2
            exit 1
            """);

        var runner = new GeminiRunner(home, new TestClock(Now));
        Assert.Equal(GeminiFault.SignedOut, (await runner.Usage(false, Stop)).Fault);
    }

    [Fact]
    public async Task StandInIsStoppedAtTheOutputLimit()
    {
        if (OperatingSystem.IsWindows()) return;
        using var dirs = new TestDirs();
        var home = dirs.Home();
        StandIn(home, """
            /bin/sleep 30 &
            echo $! > "$USERPROFILE/child"
            /bin/dd if=/dev/zero bs=550000 count=1 2>/dev/null
            /bin/dd if=/dev/zero bs=550000 count=1 >&2 2>/dev/null
            wait
            """);

        var runner = new GeminiRunner(home, new TestClock(Now));
        var result = await runner.Usage(false, Stop).WaitAsync(TimeSpan.FromSeconds(10), Stop);
        Assert.Equal(GeminiFault.Unreadable, result.Fault);
        await ChildEnded(home);
    }

    [Fact]
    public async Task StandInIsStoppedAtTheDeadline()
    {
        if (OperatingSystem.IsWindows()) return;
        using var dirs = new TestDirs();
        var home = dirs.Home();
        var ready = Path.Combine(home.UserHome, "ready");
        StandIn(home, """
            /bin/sleep 30 &
            echo $! > "$USERPROFILE/child"
            : > "$USERPROFILE/ready"
            wait
            """);
        var clock = new TestClock(Now);
        var runner = new GeminiRunner(home, clock);
        var result = runner.Usage(false, Stop);
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(Stop);
        limit.CancelAfter(TimeSpan.FromSeconds(10));
        while (!File.Exists(ready)) await Task.Delay(10, limit.Token);

        clock.Advance(TimeSpan.FromSeconds(30));
        Assert.Equal(GeminiFault.TimedOut, (await result.WaitAsync(limit.Token)).Fault);
        await ChildEnded(home);
    }

    /// <summary>The process the tool started is gone too, not only the tool.</summary>
    private static async Task ChildEnded(AppHome home)
    {
        var id = int.Parse(File.ReadAllText(Path.Combine(home.UserHome, "child")), CultureInfo.InvariantCulture);
        for (var i = 0; i < 100; i++)
        {
            try
            {
                using var child = Process.GetProcessById(id);
                if (child.HasExited) return;
            }
            catch (ArgumentException) { return; }
            await Task.Delay(10, Stop);
        }
        Assert.Fail("the tool's child process is still running");
    }

    private static string Tool(AppHome home, params string[] parts)
    {
        var tool = Path.Combine([home.UserHome, .. parts]);
        Directory.CreateDirectory(Path.GetDirectoryName(tool)!);
        return tool;
    }

    [System.Runtime.Versioning.UnsupportedOSPlatform("windows")]
    private static void StandIn(AppHome home, string script)
    {
        var tool = Tool(home, "AppData", "Local", "agy", "bin", "agy.exe");
        File.WriteAllText(tool, "#!/bin/sh\n" + script + "\n");
        File.SetUnixFileMode(tool, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
    }
}
