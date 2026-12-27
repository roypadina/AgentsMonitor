using System.Runtime.ExceptionServices;
using System.Windows.Threading;

namespace AgentsMonitor.Tests;

/// <summary>Runs a test on a thread like the app's window thread: WPF's parts work, and what is posted to the thread runs while the test awaits.</summary>
public static class Sta
{
    public static void Run(Action test) => Run(() => { test(); return Task.CompletedTask; });

    public static void Run(Func<Task> test)
    {
        Exception? failed = null;
        var thread = new Thread(() =>
        {
            var window = Dispatcher.CurrentDispatcher;
            var frame = new DispatcherFrame();
            window.InvokeAsync(async () =>
            {
                try { await test(); }
                catch (Exception e) { failed = e; }
                finally { frame.Continue = false; }
            });
            Dispatcher.PushFrame(frame);
            window.InvokeShutdown();
        }) { IsBackground = true };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        if (failed is not null) ExceptionDispatchInfo.Throw(failed);
    }
}
