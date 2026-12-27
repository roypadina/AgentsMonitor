using System.IO;
using AgentsMonitor.App;
using AgentsMonitor.Platform;

namespace AgentsMonitor.Tests;

public sealed class StartTests : IDisposable
{
    private readonly TestDirs dirs = new();
    public void Dispose() => dirs.Dispose();

    [Fact]
    public void ADebugBuildRefusesTheRealHome()
    {
        Assert.Throws<ArgumentException>(() => StartOptions.Read([], debugBuild: true));
        Assert.Throws<ArgumentException>(() => StartOptions.Read(["--at-sign-in"], debugBuild: true));
        Assert.False(StartOptions.Read(["--real-home"], debugBuild: true).Home.MadeUp);
        Assert.False(StartOptions.Read([], debugBuild: false).Home.MadeUp);
    }

    [Fact]
    public void AnotherServerOnlyWithAMadeUpHome()
    {
        var home = dirs.New();
        Assert.Throws<ArgumentException>(() => StartOptions.Read(["--server", "http://127.0.0.1:8080/"], debugBuild: false));
        Assert.Throws<ArgumentException>(() => StartOptions.Read(["--real-home", "--server", "http://127.0.0.1:8080/"], debugBuild: true));
        Assert.Throws<InvalidOperationException>(() => StartOptions.Read(["--home", home, "--server", "https://example.com/"], debugBuild: true));
        var options = StartOptions.Read(["--home", home, "--server", "http://127.0.0.1:8080/", "--at-sign-in"], debugBuild: true);
        Assert.True(options.Home.MadeUp && options.AtSignIn);
        Assert.Equal("127.0.0.1", options.Endpoints.ClaudeUsage.Host);
        Assert.Same(Endpoints.Real, StartOptions.Read(["--home", home], debugBuild: true).Endpoints);
    }

    [Fact]
    public void ArgumentsThatMakeNoSenseStopTheStart()
    {
        Assert.Throws<ArgumentException>(() => StartOptions.Read(["--hom", dirs.New()], debugBuild: false));
        Assert.Throws<ArgumentException>(() => StartOptions.Read(["--home"], debugBuild: false));
        Assert.Throws<ArgumentException>(() => StartOptions.Read(["--home", dirs.New(), "--real-home"], debugBuild: true));
        Assert.Throws<InvalidOperationException>(() => StartOptions.Read(["--home", Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)], debugBuild: true));
    }

    [Fact]
    public void ACopyOnAMadeUpHomeHasItsOwnNames()
    {
        var (one, two) = (StartOptions.Names(dirs.Home()), StartOptions.Names(dirs.Home()));
        Assert.Equal(3, new[] { ShellKeys.Real, one, two }.Select(k => k.SecondStart).Distinct().Count());
        Assert.NotEqual(ShellKeys.Real.AppId, one.AppId);
        Assert.NotEqual(ShellKeys.Real.ClickClass, one.ClickClass);
        Assert.Equal(ShellKeys.Real, StartOptions.Names(AppHome.Real()));
        // The name in install.ps1 and uninstall.ps1.
        Assert.Equal("AgentsMonitor-quit", StartOptions.QuitNames(ShellKeys.Real).SecondStart);
        Assert.NotEqual(one.SecondStart, StartOptions.QuitNames(one).SecondStart);
    }

    [Fact]
    public void TheSecondStartGetsNoLockAndReachesTheFirst()
    {
        var home = dirs.Home();
        var names = StartOptions.Names(home);
        using var first = InstanceLock.TryTake(home);
        Assert.NotNull(first);
        Assert.Null(InstanceLock.TryTake(home));
        Sta.Run(async () =>
        {
            var told = new TaskCompletionSource();
            using var again = new SecondStart(told.SetResult, names);
            using var quit = new SecondStart(() => Assert.Fail("a second start is no quit"), StartOptions.QuitNames(names));
            Assert.True(await Task.Run(() => SecondStart.Tell(TimeSpan.FromSeconds(1), names)));
            await told.Task.WaitAsync(TimeSpan.FromSeconds(5));
        });
    }

    [Fact]
    public void TheSignInPagesAddressMayComeInQuotationMarks()
    {
        const string page = "https://claude.ai/oauth/authorize?code=true";
        Assert.Equal(page, SignInPage.Address([page]));
        Assert.Equal(page, SignInPage.Address(["\"" + page + "\""]));
        Assert.Null(SignInPage.Address(["\"--at-sign-in\""]));
    }

    [Fact]
    public void TheLogHoldsNoTextOfAnError()
    {
        var home = dirs.Home();
        var log = new Log(home);
        try { throw new InvalidOperationException("client@example.com", new IOException(@"C:\Users\someone")); }
        catch (Exception e) { log.Error("window", e); }
        var text = File.ReadAllText(home.File("log", "agents-monitor.log"));
        Assert.Contains("window | System.InvalidOperationException", text);
        Assert.Contains("System.IO.IOException", text);
        Assert.Contains(nameof(TheLogHoldsNoTextOfAnError), text);
        Assert.DoesNotContain("example.com", text);
        Assert.DoesNotContain("someone", text);
    }
}
