using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Windows.Threading;

namespace AgentsMonitor.Platform;

/// <summary>
/// Lets the running copy know that the user started the app again. Who is the running copy is not decided here: it holds the lock file.
/// Create it on the window's thread, as early as possible; <paramref name="again"/> runs on that thread.
/// </summary>
public sealed partial class SecondStart : IDisposable
{
    private readonly EventWaitHandle signal;
    private readonly RegisteredWaitHandle wait;

    public SecondStart(Action again, ShellKeys? keys = null)
    {
        var window = Dispatcher.CurrentDispatcher;  // not SynchronizationContext.Current: WPF sets that only once the app runs
        using var me = WindowsIdentity.GetCurrent();
        var onlyMe = new EventWaitHandleSecurity();
        onlyMe.AddAccessRule(new EventWaitHandleAccessRule(me.User!, EventWaitHandleRights.FullControl, AccessControlType.Allow));
        signal = EventWaitHandleAcl.Create(false, EventResetMode.AutoReset, Name(keys, me), out _, onlyMe);
        wait = ThreadPool.RegisterWaitForSingleObject(signal, (_, _) => window.BeginInvoke(again), null, Timeout.Infinite, executeOnlyOnce: false);
    }

    /// <summary>For the second start, before it ends. The running copy may itself still be starting, so this waits up to <paramref name="patience"/>. false: nobody heard it.</summary>
    public static bool Tell(TimeSpan patience, ShellKeys? keys = null)
    {
        // Windows lets only the program the user just started bring a window to the front. Pass that on.
        AllowSetForegroundWindow(uint.MaxValue);
        using var me = WindowsIdentity.GetCurrent();
        var clock = Stopwatch.StartNew();
        while (true)
        {
            try
            {
                if (EventWaitHandle.TryOpenExisting(Name(keys, me), out var signal))
                    using (signal) return signal.Set();
            }
            catch (UnauthorizedAccessException) { return false; }  // the running copy was started as administrator
            if (clock.Elapsed >= patience) return false;
            Thread.Sleep(100);
        }
    }

    public void Dispose()
    {
        wait.Unregister(null);
        signal.Dispose();
    }

    // "Local\" is this Windows session; two users in one session ("Run as") differ by their id.
    private static string Name(ShellKeys? keys, WindowsIdentity me) => $@"{((keys ?? ShellKeys.Real).AllSessions ? "Global" : "Local")}\{(keys ?? ShellKeys.Real).SecondStart}-{me.User}";

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool AllowSetForegroundWindow(uint process);
}
