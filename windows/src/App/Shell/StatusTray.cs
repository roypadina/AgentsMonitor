using System.Windows;
using AgentsMonitor.Platform;
using PadinaDesign;

namespace AgentsMonitor.App;

/// <summary>The tray icon: `MenuBarLabel.swift` and the menu of `StatusMenu.swift`.</summary>
internal sealed class StatusTray : IDisposable
{
    private readonly AppStore store;
    private readonly Shell shell;
    private readonly TrayMetrics metrics = new();
    private readonly PDTray tray;
    private (Platform.TrayIcon Icon, int Size, TaskbarLook Look) drawn;
    private System.Drawing.Icon icon;
    private string tip = "";

    public StatusTray(AppStore store, Shell shell, Action click)
    {
        (this.store, this.shell) = (store, shell);
        drawn = Now().Drawing;
        icon = TrayIconRenderer.Draw(drawn.Icon, drawn.Size, drawn.Look);
        tray = new(icon, click, () => Menu(shell));
        Update();
        store.Changed += Update;
        metrics.Changed += Update;
    }

    /// <summary>A click on the icon that closed the panel must not open it again.</summary>
    /// <summary>Windows may have been too busy at sign-in to take the icon.</summary>
    public void ShowAgain() => tray.ShowAgain();

    public void PanelClosed() => tray.PanelClosed = DateTime.UtcNow;

    public static PDMenuEntry?[] Menu(Shell shell) =>
    [
        new("Settings…", () => shell.OpenSettings(), "Ctrl+,"),
        new("About Agents Monitor", shell.About),
        new("Report a Bug…", shell.ReportBug),
        null,
        new("Quit Agents Monitor", shell.Quit, "Ctrl+Q"),
    ];

    /// <summary>What the icon says, also for the preview in Settings, Appearance.</summary>
    public static Platform.TrayIcon Drawing(TrayModel model, Look look)
    {
        var said = TrayModel.Icon(model, look);
        return new(said.Number, said.Number is { } n ? look.Level(n) : 0, said.Marks.Select(m => new Platform.TrayMark(m.Percent, m.Level)).ToSeq(),
            Glyph: said.Number is null && said.Marks.Count == 0);
    }

    /// <summary>The mark colours of `Look.MarkColor`. One colour until a limit is near for Mono; a Gradient has the same three steps here: a mark is only 2 to 5 pixels wide.</summary>
    public static TaskbarLook Colours(TaskbarLook taskbar, Look look) =>
        look.MarkColor == MarkColor.Mono ? taskbar with { Levels = [taskbar.Ink, taskbar.Levels[1], taskbar.Levels[2]] } : taskbar;

    public static TrayModel Model(AppStore store, DateTimeOffset now) =>
        TrayModel.MenuBarModel(store.Accounts, store.States, store.Settings, now, store.OpenRouterTrayTexts);

    private ((Platform.TrayIcon, int, TaskbarLook) Drawing, string Tip) Now()
    {
        var look = store.Settings.Look;
        var model = Model(store, shell.Clock.GetUtcNow());
        return ((Drawing(model, look), metrics.Size, Colours(metrics.Look, look)),
            TrayModel.Tip(model, look, store.TrayAccounts.Select(a => store.States.GetValueOrDefault(a.Id)).OfType<AccountState>()));
    }

    private void Update()
    {
        var now = Now();
        // A screen reader says it again when it is set again.
        if (now.Tip != tip) tray.Tip = tip = now.Tip;
        if (now.Drawing == drawn) return;
        drawn = now.Drawing;
        var next = TrayIconRenderer.Draw(drawn.Icon, drawn.Size, drawn.Look);
        tray.Icon = next;
        icon.Dispose();  // only now: the tray went on using it
        icon = next;
    }

    public void Dispose()
    {
        store.Changed -= Update;
        metrics.Changed -= Update;
        tray.Dispose();
        metrics.Dispose();
        icon.Dispose();
    }
}
