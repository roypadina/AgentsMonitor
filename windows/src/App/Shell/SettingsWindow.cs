using System.Globalization;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Input;
using PadinaDesign;

namespace AgentsMonitor.App;

/// <summary>`SettingsWindow.swift`: made when it opens, gone when it closes, so its pages do no work meanwhile. Page and place are kept.</summary>
internal sealed class SettingsWindow : PDWindow
{
    public const string PageKey = "settingsTab", PlaceKey = "settingsWindow";

    private readonly PDSettings pages;
    // For Alt+Left and Alt+Right.
    private readonly List<string> visited = [];
    private int at = -1;
    private bool moving;

    public SettingsWindow(AppStore store, Shell shell) : base("Agents Monitor Settings", new FrameworkElement(), 860, 700)
    {
        Content = pages = new PDSettings(Pages(store, shell), Json.Str(shell.Kept(PageKey)) ?? "", page =>
        {
            shell.Keep(PageKey, page);
            if (moving) return;
            visited.RemoveRange(at + 1, visited.Count - at - 1);
            visited.Add(page);
            at++;
        });
        if (Place.Read(shell.Kept(PlaceKey)) is { } place) place.Restore(this);
        Closing += (_, _) => { if (Place.Of(this) is { } last) shell.Keep(PlaceKey, last.Write()); };
        shell.Shortcuts(this);
        PreviewKeyDown += (_, e) =>
        {
            // With Alt held down Windows calls it a system key.
            if (Keyboard.Modifiers != ModifierKeys.Alt || e.SystemKey is not (Key.Left or Key.Right)) return;
            e.Handled = true;
            Move(e.SystemKey == Key.Left ? -1 : 1);
        };
    }

    public static IReadOnlyList<PDPage> Pages(AppStore store, Shell shell) =>
    [
        new("Accounts", PDGlyph.People, () => AccountsPage.Build(store, shell)),
        new("OpenRouter", "\uEA3C", () => OpenRouterPage.Build(store, shell)),  // MergeCall: two lines that become one
        new("Anthropic API", "\uE8C7", () => AnthropicPage.Build(store, shell)),  // PaymentCard
        new("API Keys", "\uE8D7", () => ApiKeysPage.Build(store, shell)),  // Permissions: a key
        new("Alerts", PDGlyph.Bell, () => AlertsPage.Build(store, shell)),
        new("Alert Style", "\uE81E", () => AlertStylePage.Build(store, shell)),  // MapLayers
        new("Appearance", "\uE771", () => AppearancePage.Build(store, shell)),  // Personalize: a brush
        new("General", PDGlyph.Gear, () => GeneralPage.Build(store, shell)),
        new("About", PDGlyph.Info, () => AboutPage.Build(store, shell)),
    ];

    /// <summary>The page the window is on.</summary>
    public string Open => pages.Open;

    /// <summary>The page that is open already stays as it is, with what was typed there.</summary>
    public void Go(string page)
    {
        if (page != pages.Open) pages.Go(page);
    }

    private void Move(int by)
    {
        if (at + by < 0 || at + by >= visited.Count) return;
        at += by;
        moving = true;
        pages.Go(visited[at]);
        moving = false;
    }

    /// <summary>Where a window was: "left top width height", and whether it filled the screen.</summary>
    internal sealed record Place(Rect Bounds, bool Maximized)
    {
        public static Place? Of(Window window) => window.RestoreBounds is { IsEmpty: false } bounds ? new(bounds, window.WindowState == WindowState.Maximized) : null;

        public JsonObject Write() => new() { ["bounds"] = Bounds.ToString(CultureInfo.InvariantCulture), ["maximized"] = Maximized };

        public static Place? Read(JsonNode? n)
        {
            if (Json.Str(n, "bounds") is not { } text) return null;
            try { return Rect.Parse(text) is { Width: > 0, Height: > 0 } bounds ? new(bounds, Json.Bool(n, "maximized") == true) : null; }
            catch (Exception e) when (e is FormatException or InvalidOperationException or ArgumentException) { return null; }
        }

        public void Restore(Window window)
        {
            (window.Width, window.Height) = (Math.Max(Bounds.Width, window.MinWidth), Math.Max(Bounds.Height, window.MinHeight));
            // The screen it was on may be gone: then it opens in the middle of the one that is there.
            var screens = new Rect(SystemParameters.VirtualScreenLeft, SystemParameters.VirtualScreenTop, SystemParameters.VirtualScreenWidth, SystemParameters.VirtualScreenHeight);
            if (screens.Contains(new Rect(Bounds.Left, Bounds.Top, Math.Min(200, Bounds.Width), 32)))
            {
                window.WindowStartupLocation = WindowStartupLocation.Manual;
                (window.Left, window.Top) = (Bounds.Left, Bounds.Top);
            }
            if (Maximized) window.WindowState = WindowState.Maximized;
        }
    }
}
