using System.Runtime.InteropServices;
using System.Windows.Interop;
using System.Windows.Threading;

namespace AgentsMonitor.Platform;

/// <summary>
/// The size in pixels and the taskbar colours to draw the tray icon for. Create it on the window's thread; <see cref="Changed"/> comes there.
/// After Explorer restarts, NotifyIcon (inside PDTray) puts its icon back by itself, but the old picture: a new size or colour comes from here.
/// </summary>
public sealed partial class TrayMetrics : IDisposable
{
    private readonly ShellKeys keys;
    // Never shown. Not a message-only window: those get no broadcasts.
    private readonly HwndSource window = new(new HwndSourceParameters("Agents Monitor tray") { WindowStyle = unchecked((int)0x80000000), ExtendedWindowStyle = 0x80, Width = 1, Height = 1 });
    private readonly DispatcherTimer settled = new() { Interval = TimeSpan.FromMilliseconds(300) };
    private readonly int taskbarCreated = (int)RegisterWindowMessage("TaskbarCreated");

    public TrayMetrics(ShellKeys? keys = null)
    {
        this.keys = keys ?? ShellKeys.Real;
        (Size, Look) = (ReadSize(), TaskbarLook.Read(this.keys));
        settled.Tick += (_, _) => Read();
        window.AddHook(Hook);
    }

    public int Size { get; private set; }
    public TaskbarLook Look { get; private set; }

    /// <summary>Size or Look is another one now: draw the icon again.</summary>
    public event Action? Changed;

    // One change sends many messages, some before the registry or the taskbar has the new value: read once, when they stop.
    private nint Hook(nint hwnd, int message, nint w, nint l, ref bool handled)
    {
        const int time = 0x1E, colours = 0x15, setting = 0x1A, display = 0x7E, dpi = 0x2E0, theme = 0x31A, accent = 0x320;
        if (message is colours or setting or display or dpi or theme or accent || message == taskbarCreated)
        {
            settled.Stop();
            settled.Start();
        }
        if (message is time or setting)
        {
            // .NET keeps the time zone and the 12 or 24 hours of the start.
            TimeZoneInfo.ClearCachedData();
            System.Globalization.CultureInfo.CurrentCulture.ClearCachedData();
            Changed?.Invoke();
        }
        return 0;
    }

    private void Read()
    {
        settled.Stop();
        var now = (ReadSize(), TaskbarLook.Read(keys));
        if (now == (Size, Look)) return;
        (Size, Look) = now;
        Changed?.Invoke();
    }

    private static int ReadSize()
    {
        var dpi = GetDpiForWindow(FindWindow("Shell_TrayWnd", null));  // the main taskbar: the notification area is there
        return GetSystemMetricsForDpi(49, dpi != 0 ? dpi : GetDpiForSystem());  // SM_CXSMICON
    }

    public void Dispose()
    {
        settled.Stop();
        window.Dispose();
    }

    [LibraryImport("user32.dll", EntryPoint = "RegisterWindowMessageW", StringMarshalling = StringMarshalling.Utf16)]
    private static partial uint RegisterWindowMessage(string name);

    [LibraryImport("user32.dll", EntryPoint = "FindWindowW", StringMarshalling = StringMarshalling.Utf16)]
    private static partial nint FindWindow(string kind, string? title);

    [LibraryImport("user32.dll")]
    private static partial uint GetDpiForWindow(nint window);

    [LibraryImport("user32.dll")]
    private static partial uint GetDpiForSystem();

    [LibraryImport("user32.dll")]
    private static partial int GetSystemMetricsForDpi(int index, uint dpi);
}
