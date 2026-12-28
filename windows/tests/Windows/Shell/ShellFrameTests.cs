using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using AgentsMonitor.App;
using AgentsMonitor.Platform;
using PadinaDesign;

namespace AgentsMonitor.Tests;

public sealed class ShellFrameTests
{
    public static TheoryData<string> SceneNames()
    {
        using var file = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "vectors", "scenes.json")));
        return [.. file.RootElement.GetProperty("scenes").EnumerateObject().Select(s => s.Name)];
    }

    [Theory, MemberData(nameof(SceneNames))]
    public Task EverySceneLoads(string name) => WpfHost.Run(() =>
    {
        using var scene = Scenes.Load(name);
        Assert.Equal(scene.Store.Accounts.Count, scene.Store.States.Count);
    });

    [Fact]
    public Task TheTrayMenu() => WpfHost.Run(() =>
    {
        using var scene = Scenes.Load();
        Assert.Equal(["Settings…", "About Agents Monitor", "Report a Bug…", null, "Quit Agents Monitor"], StatusTray.Menu(scene.Shell).Select(e => e?.Title));
        Assert.All(StatusTray.Menu(scene.Shell), e => Assert.True(e is null or { Enabled: true, Run: not null }));
    });

    [Fact]
    public Task ThePagesInTheMacsOrder() => WpfHost.Run(() =>
    {
        using var scene = Scenes.Load();
        var pages = SettingsWindow.Pages(scene.Store, scene.Shell);
        Assert.Equal(["Accounts", "OpenRouter", "Anthropic API", "API Keys", "Alerts", "Alert Style", "Appearance", "General", "About"], pages.Select(p => p.Title));
        Assert.All(pages, p => Assert.NotNull(p.Content()));
    });

    [Fact]
    public Task TheTrayIconSaysWhatTheModelSays() => WpfHost.Run(() =>
    {
        using var scene = Scenes.Load("main");
        var look = scene.Store.Settings.Look;
        var icon = StatusTray.Drawing(StatusTray.Model(scene.Store, Scenes.Now), look);
        // Client needs a sign-in and has no mark. The fuller of session and week counts.
        Assert.Equal([64, 93, 100, 37, 53], icon.Marks.Select(m => m.Percent));
        Assert.Equal([0, 1, 2, 0, 0], icon.Marks.Select(m => m.Level));
        Assert.Equal((37, 0, false), (icon.Number, icon.NumberLevel, icon.Glyph));

        using var none = Scenes.Load();
        Assert.True(StatusTray.Drawing(StatusTray.Model(none.Store, Scenes.Now), look).Glyph);

        Assert.Equal(TaskbarLook.Dark.Levels, StatusTray.Colours(TaskbarLook.Dark, look).Levels);
        Assert.Equal(TaskbarLook.Dark.Ink, StatusTray.Colours(TaskbarLook.Dark, look with { MarkColor = MarkColor.Mono }).Levels[0]);
    });

    [Fact]
    public Task ScreensRememberThroughTheStore() => WpfHost.Run(() =>
    {
        using var scene = Scenes.Load();
        Assert.Null(scene.Shell.Kept("settingsTab"));
        scene.Shell.Keep("settingsTab", "Alerts");
        scene.Shell.Keep("other", true);
        Assert.Equal("Alerts", Json.Str(scene.Shell.Kept("settingsTab")));
        Assert.True(Json.Bool(scene.Shell.Kept("other")));
    });

    [Fact]
    public void AWindowsPlaceIsReadBack()
    {
        var place = new SettingsWindow.Place(new Rect(-1200.5, 40, 900, 700), Maximized: true);
        Assert.Equal(place, SettingsWindow.Place.Read(place.Write()));
        Assert.Null(SettingsWindow.Place.Read(null));
        Assert.Null(SettingsWindow.Place.Read(Json.Parse("""{"bounds":"1,2"}""")));
        Assert.Null(SettingsWindow.Place.Read(Json.Parse("""{"bounds":"Empty"}""")));
    }

    [Fact]
    public Task LiveBuildsAgainOnlyForAnotherSnapshot() => WpfHost.Run(async () =>
    {
        using var scene = Scenes.Load();
        var built = 0;
        var live = new Live<int>(scene.Store, () => scene.Store.Settings.PollSeconds, _ => new Border { Tag = ++built });
        using var shown = Hidden(live);
        await WpfHost.Settle();
        Assert.Equal(1, built);
        scene.Store.Settings = scene.Store.Settings with { SoundEnabled = false };
        await WpfHost.Settle();
        Assert.Equal(1, built);
        scene.Store.Settings = scene.Store.Settings with { PollSeconds = 60 };
        await WpfHost.Settle();
        Assert.Equal(2, built);
    });

    [Fact]
    public Task LiveWaitsWhileTheUserTypes() => WpfHost.Run(async () =>
    {
        using var scene = Scenes.Load();
        var live = new Live<int>(scene.Store, () => scene.Store.Settings.PollSeconds, _ => new TextBox());
        var elsewhere = new Button();
        using var shown = Hidden(new StackPanel { Children = { live, elsewhere } });
        await WpfHost.Settle();
        var field = Assert.IsType<TextBox>(live.Content);
        var window = FocusManager.GetFocusScope(live);
        FocusManager.SetFocusedElement(window, field);
        field.Text = "half a na";
        scene.Store.Settings = scene.Store.Settings with { PollSeconds = 60 };
        await WpfHost.Settle();
        Assert.Same(field, live.Content);
        FocusManager.SetFocusedElement(window, elsewhere);
        await WpfHost.Settle();
        Assert.NotSame(field, live.Content);
    });

    [Fact]
    public Task LiveGoesOnWhenThePastedKeyWasTaken() => WpfHost.Run(async () =>
    {
        using var scene = Scenes.Load();
        var live = new Live<int>(scene.Store, () => scene.Store.Settings.PollSeconds, _ => new PasswordBox());
        using var shown = Hidden(live);
        await WpfHost.Settle();
        var field = Assert.IsType<PasswordBox>(live.Content);
        FocusManager.SetFocusedElement(FocusManager.GetFocusScope(live), field);
        field.Password = "made-up";
        scene.Store.Settings = scene.Store.Settings with { PollSeconds = 60 };
        await WpfHost.Settle();
        Assert.Same(field, live.Content);
        field.Clear();  // the keyboard's focus stays in it
        await WpfHost.Settle();
        Assert.NotSame(field, live.Content);
    });

    [Fact]
    public Task TheWheelOverAShortListMovesThePage() => WpfHost.Run(async () =>
    {
        var list = KeySettingsControls.List("Keys");
        var rows = Enumerable.Range(0, 3).Select(i => KeySettingsControls.Item($"key {i}", new TextBlock { Text = $"key {i}" }, 30)).ToArray();
        foreach (var row in rows) list.Items.Add(row);
        var page = new ScrollViewer { Height = 100, Content = new StackPanel { Children = { list, new Border { Height = 600 } } } };
        using var shown = Hidden(page);
        await WpfHost.Settle();
        var turn = new MouseWheelEventArgs(Mouse.PrimaryDevice, 0, -120) { RoutedEvent = UIElement.PreviewMouseWheelEvent };
        rows[1].RaiseEvent(turn);
        await WpfHost.Settle();
        Assert.True(page.VerticalOffset > 0);
    });

    [Fact]
    public Task EveryRowOfTheKeyTableBelongsToItsKeyAlsoAfterScrolling() => WpfHost.Run(async () =>
    {
        using var scene = Scenes.Load();
        var table = new ApiKeysTable(scene.Store) { Width = 700, Height = 300 };
        table.Set(Enumerable.Range(100, 80).Select(i => new ApiKeyRow(new(KeyProvider.OpenRouter, $"h{i}"), $"key {i}", "…" + i, Placement.More, true)).ToSeq());
        using var shown = Hidden(table);
        await WpfHost.Settle();
        var grid = LiveFocus.Descendants(table).OfType<DataGrid>().Single();
        foreach (var at in new[] { 79, 40, 0, 60 })
        {
            grid.ScrollIntoView(grid.Items[at]);
            await WpfHost.Settle();
            var rows = LiveFocus.Descendants(grid).OfType<DataGridRow>().Where(r => r.IsVisible).ToArray();
            Assert.NotEmpty(rows);
            foreach (var row in rows)
            {
                var name = LiveFocus.Descendants(row).OfType<TextBlock>().First().Text;
                Assert.Equal($"key {100 + row.GetIndex()}", name);
                Assert.Contains(LiveFocus.Descendants(row).OfType<CheckBox>(), c => System.Windows.Automation.AutomationProperties.GetName(c) == "Show " + name);
            }
        }
    });

    [Fact]
    public Task AListWhoseRowsAreMadeAgainKeepsTheKeyboardOnTheSameRow() => WpfHost.Run(async () =>
    {
        using var scene = Scenes.Load();
        var list = new ListBox();
        var live = new Live<int>(scene.Store, () => scene.Store.Settings.PollSeconds, _ =>
        {
            list.Items.Clear();
            for (var i = 0; i < 3; i++)
            {
                var row = new ListBoxItem { Content = $"row {i}" };
                System.Windows.Automation.AutomationProperties.SetAutomationId(row, $"row-{i}");
                list.Items.Add(row);
            }
            return new Border { Child = new ContentControl { Content = "x" } };
        });
        using var shown = Hidden(new StackPanel { Children = { live, list } });
        await WpfHost.Settle();
        var rows = (FrameworkElement)list.Parent;
        ((ListBoxItem)list.Items[1]).Focus();
        Assert.SkipWhen(Keyboard.FocusedElement is null, "no keyboard in a session without a screen");
        var place = LiveFocus.Capture(rows);
        Assert.NotNull(place);
        scene.Store.Settings = scene.Store.Settings with { PollSeconds = 60 };
        await WpfHost.Settle();
        list.Focus();
        place.Restore(rows);
        await WpfHost.Settle();
        Assert.Same(list.Items[1], Keyboard.FocusedElement);
    });

    [Fact]
    public Task LiveFollowsWhatIsOpenInThePanel() => WpfHost.Run(async () =>
    {
        using var scene = Scenes.Load();
        var id = Guid.NewGuid();
        var live = new Live<bool>(scene.Store, () => scene.State.Expanded.Contains(id), open => new Border { Tag = open }, scene.State);
        using var shown = Hidden(live);
        scene.State.Toggle(id, one: true);
        await WpfHost.Settle();
        Assert.Equal(true, ((Border)live.Content).Tag);
        scene.State.Toggle(Guid.NewGuid(), one: true);
        await WpfHost.Settle();
        Assert.Equal(false, ((Border)live.Content).Tag);
    });

    [Fact]
    public Task Pictures() => WpfHost.Run(() =>
    {
        using var scene = Scenes.Load();
        WpfHost.Save("frame-panel-empty", () => new PanelView(scene.Store, scene.Shell, scene.State), scene.Store.Settings.Look.PopoverWidth, 200);
        WpfHost.Save("frame-settings", () => new PDSettings(SettingsWindow.Pages(scene.Store, scene.Shell)), 860, 640);
    });

    /// <summary>A window that is never shown: what is in it is loaded and gets the store's changes.</summary>
    private static HwndSource Hidden(FrameworkElement content)
    {
        FocusManager.SetIsFocusScope(content, true);
        var window = new HwndSource(new HwndSourceParameters("test") { Width = 10, Height = 10, WindowStyle = unchecked((int)0x80000000), PositionX = -32000, PositionY = -32000 }) { RootVisual = content };
        content.UpdateLayout();
        return window;
    }
}
