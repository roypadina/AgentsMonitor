using System.Diagnostics;
using System.Runtime.InteropServices;
using AgentsMonitor.Tests;
using Windows.Data.Xml.Dom;

namespace AgentsMonitor.Platform.Tests;

public sealed class ShellTests : IDisposable
{
    private const string Exe = @"C:\Users\First Last\Apps\Agents Monitor\AgentsMonitor.exe";
    private readonly MadeUpKeys made = new();
    public void Dispose() => made.Dispose();

    [Fact]
    public void StartWithWindowsOnAndOff()
    {
        var start = new StartWithWindows(Exe, made.Keys);
        Assert.Equal(SignInStart.Off, start.State);
        start.TurnOff();
        start.TurnOn();
        Assert.Equal(SignInStart.On, start.State);
        Assert.Equal($"\"{Exe}\" --at-sign-in", made.Get(ShellKeys.Run, "Example"));
        start.TurnOff();
        Assert.Equal(SignInStart.Off, start.State);
        Assert.Null(made.Get(ShellKeys.Run, "Example"));
    }

    [Fact]
    public void AMovedAppTakesItsEntryAlongButNeverMakesOne()
    {
        var start = new StartWithWindows(Exe, made.Keys);
        start.FollowMove();
        Assert.Equal(SignInStart.Off, start.State);
        new StartWithWindows(@"C:\Old\AgentsMonitor.exe", made.Keys).TurnOn();
        Assert.Equal(SignInStart.Off, start.State);
        start.FollowMove();
        Assert.Equal(SignInStart.On, start.State);
    }

    [Fact]
    public void TaskManagersSwitchIsReadAndLeftAlone()
    {
        byte[] off = [3, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8];
        made.Set(ShellKeys.RunSwitches, "Example", off);
        var start = new StartWithWindows(Exe, made.Keys);
        Assert.Equal(SignInStart.Off, start.State);
        start.TurnOn();
        Assert.Equal(SignInStart.SwitchedOffInTaskManager, start.State);
        Assert.Equal(off, made.Get(ShellKeys.RunSwitches, "Example"));
        made.Set(ShellKeys.RunSwitches, "Example", new byte[] { 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 });
        Assert.Equal(SignInStart.On, start.State);
    }

    [Fact]
    public void NotificationsAreRegisteredAndRemoved() => Sta.Run(() =>
    {
        using var centre = new NotificationCentre(made.Keys);
        centre.Register(@"C:\Apps\icon.png");
        Assert.Equal("Example", made.Get(made.Keys.AppEntry, "DisplayName"));
        Assert.Equal(@"C:\Apps\icon.png", made.Get(made.Keys.AppEntry, "IconUri"));
        Assert.Equal(made.Keys.ClickClass, Guid.Parse((string)made.Get(made.Keys.AppEntry, "CustomActivator")!));
        centre.Unregister();
        Assert.Null(made.Get(made.Keys.AppEntry, "DisplayName"));
        centre.Unregister();  // nothing there: fine
    });

    [Fact]
    public void TextOfANotificationStaysText()
    {
        const string title = "</text><audio src=\"x\"/> & \"Work\" <b>", body = "95% used · שלום 🙂";
        var again = new XmlDocument();
        again.LoadXml(NotificationCentre.Content(title, body, "id&1").GetXml());
        var texts = again.GetElementsByTagName("text");
        Assert.Equal(2u, texts.Length);
        Assert.Equal((title, body), (texts[0].InnerText, texts[1].InnerText));
        Assert.Equal("id&1", again.DocumentElement.GetAttribute("launch"));
        Assert.Empty(again.GetElementsByTagName("audio"));
    }

    [Fact]
    public void OneEntryPerAccountAndLimit()
    {
        Guid one = Guid.NewGuid(), two = Guid.NewGuid();
        static Alert Alert(Guid account, string limit, string body = "80% used") => new(account, "Work", limit, "Work — limit", body, AlertLevel.Warning);
        var place = NotificationCentre.Place(Alert(one, new string('x', 200)));
        Assert.Equal(place, NotificationCentre.Place(Alert(one, new string('x', 200), "95% used")));
        Assert.NotEqual(place, NotificationCentre.Place(Alert(two, new string('x', 200))));
        Assert.NotEqual(place, NotificationCentre.Place(Alert(one, new string('x', 201))));
        Assert.True(place.Tag.Length <= 64 && place.Group.Length <= 64);
    }

    [Fact]
    public void AClickArrivesOnceOnTheWindowsThread() => Sta.Run(async () =>
    {
        using var centre = new NotificationCentre(made.Keys);
        var thread = Environment.CurrentManagedThreadId;
        var clicks = new List<int>();
        centre.Clicked += () => clicks.Add(Environment.CurrentManagedThreadId);
        Activate("first");
        Activate("first");
        Activate("second");
        await Task.Delay(100);
        Assert.Equal([thread, thread], clicks);
    });

    // As Windows calls it: by the class, through the interface's fourth entry.
    private unsafe void Activate(string launch)
    {
        const int any = 1 | 4;  // CLSCTX_INPROC_SERVER, CLSCTX_LOCAL_SERVER
        Marshal.ThrowExceptionForHR(CoCreateInstance(made.Keys.ClickClass, 0, any, new Guid("53E31837-6600-4A81-9395-75CFFE746F94"), out var callback));
        fixed (char* app = made.Keys.AppId, id = launch)
            Assert.Equal(0, ((delegate* unmanaged[Stdcall]<nint, char*, char*, nint, uint, int>)(*(void***)callback)[3])(callback, app, id, 0, 0));
        Marshal.Release(callback);
    }

    [DllImport("ole32.dll")]
    private static extern int CoCreateInstance(in Guid id, nint outer, int context, in Guid wanted, out nint made);

    /// <summary>Windows is another program: it must find the class although the registry has no entry for it.</summary>
    [Fact]
    public void AnotherProgramFindsTheClickClass() => Sta.Run(async () =>
    {
        using var centre = new NotificationCentre(made.Keys);
        var script = $"try {{ [void][Activator]::CreateInstance([Type]::GetTypeFromCLSID('{made.Keys.ClickClass}')); exit 0 }} catch {{ Write-Output $_.Exception.Message; exit 3 }}";
        using var other = Process.Start(new ProcessStartInfo("powershell.exe") { ArgumentList = { "-NoProfile", "-NonInteractive", "-Command", script }, RedirectStandardOutput = true, UseShellExecute = false, CreateNoWindow = true })!;
        var said = await other.StandardOutput.ReadToEndAsync();
        await other.WaitForExitAsync();
        Assert.True(other.ExitCode == 0, said);
    });

    [Fact]
    public void ASecondStartIsHeardEachTime() => Sta.Run(async () =>
    {
        Assert.False(SecondStart.Tell(TimeSpan.Zero, made.Keys));
        var early = Task.Run(() => SecondStart.Tell(TimeSpan.FromSeconds(10), made.Keys));  // while the first is still starting
        await Task.Delay(200);
        var heard = 0;
        using (new SecondStart(() => heard++, made.Keys))
        {
            Assert.True(await early);
            await Until(() => heard == 1);
            Assert.True(SecondStart.Tell(TimeSpan.Zero, made.Keys));
            await Until(() => heard == 2);
        }
        Assert.False(SecondStart.Tell(TimeSpan.Zero, made.Keys));
    });

    private static async Task Until(Func<bool> done)
    {
        for (var i = 0; i < 100 && !done(); i++) await Task.Delay(50);
        Assert.True(done());
    }

    [Theory]
    [InlineData(1, false)]  // locked or a screen saver
    [InlineData(2, false)]  // a full-screen app
    [InlineData(3, false)]
    [InlineData(4, false)]
    [InlineData(5, true)]
    [InlineData(6, false)]
    [InlineData(7, false)]
    public void OnlyOneStateWelcomesAPopUp(int state, bool welcome)
    {
        Assert.Equal(welcome, Quiet.Welcome(0, state));
        Assert.True(Quiet.Welcome(-1, state));
    }

    [Fact]
    public void QuietAsksWindows() => Sta.Run(() =>
    {
        using var quiet = new Quiet();
        _ = quiet.PopUpWelcome;  // whatever this PC does now: the call itself must work
    });
}
