using System.Runtime.InteropServices;
using System.Windows.Threading;
using Microsoft.Win32;

namespace AgentsMonitor.Platform;

/// <summary>Whether a pop-up is welcome now. Create it on the window's thread and dispose it: Windows' events would keep it alive.</summary>
public sealed partial class Quiet : IDisposable
{
    private readonly Dispatcher window = Dispatcher.CurrentDispatcher;
    private bool locked;
    private bool last;

    public Quiet()
    {
        last = PopUpWelcome;
        SystemEvents.SessionSwitch += SessionSwitched;
        SystemEvents.UserPreferenceChanged += PreferenceChanged;
    }

    /// <summary>false in a full-screen app, a presentation, a screen saver, a locked or left session, and the first hour of a new Windows account. Ask right before showing.</summary>
    public bool PopUpWelcome => !locked && Welcome(SHQueryUserNotificationState(out var state), state);

    /// <summary>The session was locked or unlocked, or presentation settings changed. Windows tells nobody when a full-screen app starts or ends.</summary>
    public event Action? Changed;

    /// <summary>An answer Windows does not give must not silence alerts.</summary>
    internal static bool Welcome(int result, int state) => result < 0 || state == 5;  // QUNS_ACCEPTS_NOTIFICATIONS

    private void SessionSwitched(object? sender, SessionSwitchEventArgs e) => window.BeginInvoke(() =>
    {
        if (e.Reason == SessionSwitchReason.SessionLock) locked = true;
        else if (e.Reason == SessionSwitchReason.SessionUnlock) locked = false;
        last = PopUpWelcome;
        Changed?.Invoke();
    });

    // Comes with every WM_SETTINGCHANGE, which Windows also sends for presentation settings.
    private void PreferenceChanged(object? sender, UserPreferenceChangedEventArgs e) => window.BeginInvoke(() =>
    {
        var now = PopUpWelcome;
        if (now == last) return;
        last = now;
        Changed?.Invoke();
    });

    public void Dispose()
    {
        SystemEvents.SessionSwitch -= SessionSwitched;
        SystemEvents.UserPreferenceChanged -= PreferenceChanged;
    }

    [LibraryImport("shell32.dll")]
    private static partial int SHQueryUserNotificationState(out int state);
}
