using System.IO;
using System.Windows;
using System.Windows.Threading;
using AgentsMonitor.App;
using PadinaDesign;

namespace AgentsMonitor.Tests;

/// <summary>All pictures and tests of screens share one application and its window thread, one at a time: WPF allows one application per process.</summary>
internal static class WpfHost
{
    private static readonly Lazy<Task<Dispatcher>> Host = new(Start);
    private static readonly SemaphoreSlim Turn = new(1, 1);

    public static Task Run(Action action) => Run(() =>
    {
        action();
        return Task.CompletedTask;
    });

    public static async Task Run(Func<Task> action)
    {
        var window = await Host.Value;
        await Turn.WaitAsync();
        try { await window.InvokeAsync(action).Task.Unwrap(); }
        finally { Turn.Release(); }
    }

    /// <summary>Draws a page to `NAME-light.png` and `NAME-dark.png` in SCREENS_DIR, scale 2, without a window. Made anew for each. `height` 0: as high as it is.</summary>
    public static void Save(string name, Func<FrameworkElement> page, double width, double height = 0)
    {
        var folder = Environment.GetEnvironmentVariable("SCREENS_DIR") ?? Path.Combine(Path.GetTempPath(), "agents-monitor-screens");
        Directory.CreateDirectory(folder);
        foreach (var dark in new[] { false, true })
        {
            PDLook.Use(dark);
            PDPicture.Save(page(), Path.Combine(folder, $"{name}-{(dark ? "dark" : "light")}.png"), width, height);
        }
        PDLook.Use(false);
    }

    /// <summary>Lets everything run that is waiting on the window's thread.</summary>
    public static Task Settle() => Dispatcher.CurrentDispatcher.InvokeAsync(() => { }, DispatcherPriority.ApplicationIdle).Task;

    private static Task<Dispatcher> Start()
    {
        var ready = new TaskCompletionSource<Dispatcher>(TaskCreationOptions.RunContinuationsAsynchronously);
        var thread = new Thread(() =>
        {
            try
            {
                var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                PDLook.Start(app, "Agents Monitor", icon: AppIcon.Picture(), dark: false);
                ready.SetResult(app.Dispatcher);
                Dispatcher.Run();
            }
            catch (Exception error) { ready.TrySetException(error); }
        }) { IsBackground = true, Name = "WPF pictures" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        return ready.Task;
    }
}
