using System.Windows;
using System.Windows.Threading;
using AgentsMonitor.Platform;
using PadinaDesign;

namespace AgentsMonitor.App;

internal static class Program
{
    private const string Name = "Agents Monitor";
#if DEBUG
    private const bool DebugBuild = true;
#else
    private const bool DebugBuild = false;
#endif

    /// <summary>0: ended or handed over to the running copy. 1: could not start. 2: the arguments make no sense.</summary>
    [STAThread]
    private static int Main(string[] args)
    {
        if (SignInPage.Address(args) is { } address)
        {
            SignInPage.Open(address);
            return 0;
        }
        StartOptions options;
        try { options = StartOptions.Read(args, DebugBuild); }
        catch (Exception e) when (e is ArgumentException or InvalidOperationException) { return Refuse(e.Message, 2); }

        InstanceLock? only;
        try { only = InstanceLock.TryTake(options.Home); }
        catch (Exception e) when (e is System.IO.IOException or UnauthorizedAccessException) { return Refuse($"Agents Monitor can't write to its folder {options.Home.Data}.", 1); }
        var names = StartOptions.Names(options.Home);
        if (only is null)
        {
            if (options.AtSignIn) return 0;
            // The running copy opens Settings. One that is just ending may take a minute to save a login: then this start takes its place.
            var patience = System.Diagnostics.Stopwatch.StartNew();
            while (!SecondStart.Tell(TimeSpan.FromSeconds(1), names))
            {
                if (patience.Elapsed > TimeSpan.FromSeconds(70)) return Refuse("Agents Monitor is already running, maybe in another Windows session of yours.", 1);
                try { only = InstanceLock.TryTake(options.Home); }
                catch (Exception e) when (e is System.IO.IOException or UnauthorizedAccessException) { }
                if (only is not null) break;
            }
            if (only is null) return 0;
        }
        using (only) return Run(options, names);
    }

    private static int Run(StartOptions options, ShellKeys names)
    {
        var log = new Log(options.Home);
        AppDomain.CurrentDomain.UnhandledException += (_, e) => { if (e.ExceptionObject is Exception error) log.Error("end", error); };
        TaskScheduler.UnobservedTaskException += (_, e) => log.Error("task", e.Exception);

        Shell? shell = null;
        var again = new SecondStart(() => shell?.OpenSettings(), names);
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        // One broken part must not end the alerts: the click is lost, the app goes on.
        app.DispatcherUnhandledException += (_, e) =>
        {
            log.Error("window", e.Exception);
            e.Handled = true;
        };
        app.SessionEnding += (_, _) => shell?.EndNow();
        // Not before Run: only then the thread has the context the store and every await need.
        app.Startup += async (_, _) =>
        {
            try
            {
                PDLook.Start(app, Name, icon: AppIcon.Picture());
                shell = new(new Backend(options.Home, options.Endpoints, new DpapiSecretStore(options.Home), new Questions(), TimeProvider.System, log), log);
                shell.Ending += again.Dispose;
                await shell.Begin(silent: options.AtSignIn);
            }
            catch (Exception e)
            {
                // Without its saved state the app must not go on: it would write an empty one over it.
                log.Error("start", e);
                shell?.EndNow();  // takes the icon away
                Refuse($"Agents Monitor can't start. What went wrong is in {options.Home.File("log")}.", 1);
                app.Shutdown(1);
            }
        };
        using var quit = new SecondStart(() => shell?.Quit(), StartOptions.QuitNames(names));
        return app.Run();
    }

    private static int Refuse(string words, int code)
    {
        MessageBox.Show(words, Name, MessageBoxButton.OK, MessageBoxImage.Error);
        return code;
    }
}
