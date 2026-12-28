using System.Diagnostics;
using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;
using AgentsMonitor.Platform;
using PadinaDesign;

namespace AgentsMonitor.App;

/// <summary>
/// The app around its screens: tray, panel, Settings, pop-ups, and what `AppDelegate` starts. All on the window's thread. Making one shows
/// nothing and starts nothing (tests and pictures stop there); <see cref="Begin"/> does.
/// </summary>
internal sealed class Shell : IAlertChannels
{
    private const string ShownKey = "didShowPanel";
    private static readonly Uri Repository = new("https://github.com/roypadina/AgentsMonitor");

    private readonly ShellKeys names;
    private readonly Log log;
    private StatusTray? tray;
    private PDPanelWindow? panel;
    private SettingsWindow? settings;
    private NotificationCentre? notifications;
    private Quiet? quiet;
    private Action? whenReady;
    private bool ready;
    private Task? ending;
    private readonly List<Task> unfinished = [];

    public Shell(Backend backend, Log log)
    {
        (Backend, this.log) = (backend, log);
        names = StartOptions.Names(backend.Home);
        Alerts = new(() => Store.Settings, this, backend.Ntfy, e => log.Error("alert", e));
        StartWithWindows = new(keys: StartOptions.SignInNames(backend.Home, names));
        Popups = new(Store, this);
    }

    /// <summary>The parts behind the store: sign-ins, secrets, folders.</summary>
    public Backend Backend { get; }
    public AppStore Store => Backend.Store;
    /// <summary>The time for every countdown on the screen.</summary>
    public TimeProvider Clock => Backend.Clock;
    public Popups Popups { get; }
    /// <summary>Sends an alert to the channels its account has on (Send Test Alert too).</summary>
    public AlertDelivery Alerts { get; }
    public StartWithWindows StartWithWindows { get; }
    public NotificationCentre Notifications => notifications ??= new(names);
    public Quiet Quiet => quiet ??= new();

    // Start and end

    /// <param name="silent">Windows started the app at sign-in: nothing opens.</param>
    public async Task Begin(bool silent)
    {
        tray = new(Store, this, TogglePanel);
        if (silent) _ = ShowIconAgain();
        Store.OnAlerts = (alerts, account) =>
        {
            var allowed = alerts.Where(Store.Settings.Allows).ToSeq();
            if (allowed.Count > 0) Alerts.Deliver(allowed, account);
        };
        Notifications.Clicked += OpenPanel;
        Store.OnFault = e => log.Error("store", e);
        Store.OnBlocked = () => MessageBox.Show($"Agents Monitor can't read its saved accounts yet. Another program may be using the files, or the disk is full:\n\n{Backend.Home.Data}\n\nIt goes on trying.",
            names.AppName, MessageBoxButton.OK, MessageBoxImage.Warning);
        _ = Quiet;  // it has to see the screen being locked
        Attempt("notifications", () => Notifications.Register(AppIcon.File));
        Attempt("start with Windows", StartWithWindows.FollowMove);
        _ = Watch("leftovers", Backend.SweepLeftovers());

        await Store.Start();
        if (ending is not null) return;
        ready = true;
        // Posted: a window that can't be drawn then ends in the log, not this start and every later one.
        if (whenReady is { } wanted) _ = Dispatcher.CurrentDispatcher.BeginInvoke(wanted);
        // Windows hides new tray icons, so the first time the panel shows itself.
        else if (!silent && Json.Bool(Kept(ShownKey)) != true) _ = Dispatcher.CurrentDispatcher.BeginInvoke(() => ShowPanel(firstStart: true));
        if (!silent) Keep(ShownKey, true);
    }

    /// <summary>The icon and the windows go at once; the program ends when everything is saved.</summary>
    public async void Quit()
    {
        await End();
        Application.Current?.Shutdown();
    }

    /// <summary>Windows is signing out or shutting down and gives a few seconds: the files are saved before this returns.</summary>
    public void EndNow()
    {
        var saved = new DispatcherFrame();
        var patience = new DispatcherTimer(TimeSpan.FromSeconds(4), DispatcherPriority.Normal, (_, _) => saved.Continue = false, Dispatcher.CurrentDispatcher);
        async void Wait()
        {
            await End();
            saved.Continue = false;
        }
        Wait();
        if (saved.Continue) Dispatcher.PushFrame(saved);
        patience.Stop();
    }

    private async Task ShowIconAgain()
    {
        await Task.Delay(TimeSpan.FromSeconds(30));
        tray?.ShowAgain();
    }

    /// <summary>The app does not end before this has: something typed is still being saved.</summary>
    public void WaitFor(Task work) => unfinished.Add(work);

    /// <summary>The app is ending. A start from now on must become a copy of its own.</summary>
    public event Action? Ending;

    private Task End() => ending ??= Finish();

    private async Task Finish()
    {
        Ending?.Invoke();
        ClosePanel();
        Popups.CloseAll();
        settings?.Close();
        // Also a sheet that was opened from the panel. What the quit itself has to say comes after this.
        foreach (var open in Application.Current?.Windows.OfType<PDWindow>().Where(w => w.IsVisible).ToArray() ?? []) open.Close();
        tray?.Dispose();
        tray = null;
        notifications?.Dispose();
        quiet?.Dispose();
        await Watch("save", Task.WhenAny(Task.WhenAll(unfinished), Task.Delay(TimeSpan.FromSeconds(3))));
        await Watch("quit", Backend.Stop());
        Backend.Dispose();
    }

    // What the screens call

    /// <param name="page">A page's title ("OpenRouter"); null: the one that was open last.</param>
    public void OpenSettings(string? page = null)
    {
        if (!Ready(() => OpenSettings(page))) return;
        ClosePanel();
        if (settings is null)
        {
            settings = new(Store, this);
            settings.Closed += (_, _) => settings = null;
        }
        if (page is not null) settings.Go(page);
        settings.Bring();
    }

    public void ClosePanel() => panel?.Close();

    /// <summary>In the user's browser. https only: some addresses come from a server.</summary>
    public void OpenAddress(Uri address)
    {
        if (address is not { IsAbsoluteUri: true, Scheme: "https" }) return;
        Attempt("browser", () => Process.Start(new ProcessStartInfo(address.AbsoluteUri) { UseShellExecute = true })?.Dispose());
    }

    public void SignInAgain(Guid accountId)
    {
        ClosePanel();
        SignInAgainSheet.Show(Store, this, accountId);
    }

    public void ReportBug() => OpenAddress(new(Repository + "/issues"));
    public void About() => OpenSettings("About");

    public async void Refresh()
    {
        await Store.Refresh();
        await Store.RefreshAnthropicSpendNow();
    }

    /// <summary>What a screen remembers between starts, in `state.json` under `app`.</summary>
    public JsonNode? Kept(string key) => Json.At(JsonNode.Parse(Store.App.GetRawText()), key);

    public void Keep(string key, JsonNode? value)
    {
        if (JsonNode.DeepEquals(Kept(key), value)) return;
        var all = JsonNode.Parse(Store.App.GetRawText())!.AsObject();
        all[key] = value;
        Store.App = JsonSerializer.SerializeToElement(all);
        _ = Watch("save", Store.Save());
    }

    /// <summary>Ctrl+R, Ctrl+Comma and Ctrl+Q, as in the Mac's panel and menu.</summary>
    public void Shortcuts(Window window) => window.PreviewKeyDown += (_, e) =>
    {
        if (Keyboard.Modifiers != ModifierKeys.Control) return;
        Action? run = e.Key switch { Key.R => Refresh, Key.OemComma => () => OpenSettings(), Key.Q => Quit, _ => null };
        if (run is null) return;
        e.Handled = true;
        run();
    };

    // Alerts

    void IAlertChannels.PopUp(Alert alert, bool sound) => Popups.PopUp(alert, sound);
    void IAlertChannels.Notify(Alert alert, bool banner) => Notifications.Show(alert, banner);

    // Panel

    private void TogglePanel()
    {
        if (panel is not null) ClosePanel();
        else OpenPanel();
    }

    private void OpenPanel()
    {
        if (Ready(OpenPanel)) ShowPanel(firstStart: false);
    }

    private void ShowPanel(bool firstStart)
    {
        ClosePanel();
        // The cards take 700 at most, as on the Mac, and scroll; the rest is the header's.
        var window = panel = new PDPanelWindow(Store.Settings.Look.PopoverWidth, 860) { Fits = true, Content = new PanelView(Store, this, new PanelState { FirstStart = firstStart }) };
        Shortcuts(window);
        window.Closed += (_, _) =>
        {
            tray?.PanelClosed();
            if (panel == window) panel = null;
        };
        window.ShowAtTray();
    }

    // Before the saved state is there a screen would show, and keep, an empty one: the last wish waits.
    private bool Ready(Action wish)
    {
        if (!ready && ending is null) whenReady = wish;
        return ready && ending is null;
    }

    private void Attempt(string part, Action action)
    {
        try { action(); }
        // Registry, shell or browser said no: that part is missing, the app goes on.
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException or System.ComponentModel.Win32Exception) { log.Error(part, e); }
    }

    private async Task Watch(string part, Task task)
    {
        try { await task; }
        catch (Exception e) { log.Error(part, e); }
    }
}
