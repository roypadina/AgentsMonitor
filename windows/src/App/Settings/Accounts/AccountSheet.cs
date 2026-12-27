using System.ComponentModel;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.BasicSettings;

namespace AgentsMonitor.App;

internal static class AccountSheet
{
    public static PDSetupSheet Build(string title, string intro, UIElement? body, UIElement[] buttons,
        UIElement? leading = null, UIElement? sign = null, bool foldIntro = true, PDFont? titleFont = null)
    {
        var sheet = new PDSetupSheet(title, "", body, buttons, leading, sign: sign);
        var header = (Border)sheet.Children[0];
        var words = (PDStack)(header.Child is DockPanel row ? row.Children[^1] : header.Child);
        words.Children.RemoveAt(0);  // WPF does not replace a child in place
        words.Children.Insert(0, Said(title, titleFont ?? PDFont.Sentence, wrap: true).Heading(1));
        if (intro.Length > 0)
            words.Children.Add(foldIntro ? Caption(intro, PDFont.Body) : Said(intro, PDFont.Body, PDColor.SecondaryInk, wrap: true));
        if (sign is not null) header.SetResourceReference(Border.BackgroundProperty, PDColor.Window);

        // The footer is docked before the body, but the keyboard goes through the body first.
        KeyboardNavigation.SetTabNavigation(header, KeyboardNavigationMode.Local);
        KeyboardNavigation.SetTabNavigation(sheet.Children[2], KeyboardNavigationMode.Local);
        KeyboardNavigation.SetTabNavigation(sheet.Children[1], KeyboardNavigationMode.Local);
        KeyboardNavigation.SetTabIndex(header, 0);
        KeyboardNavigation.SetTabIndex(sheet.Children[2], 1);
        KeyboardNavigation.SetTabIndex(sheet.Children[1], 2);
        return sheet;
    }

    public static void Open(Shell shell, Window? owner, string title, double width,
        Func<Action, PDSetupSheet> build, Func<bool>? escape = null)
    {
        PDWindow? window = null;
        void Close()
        {
            var open = window;
            window = null;
            open?.Close();
        }
        window = MakeWindow(title, build(Close), width, owner);
        window.Closed += (_, _) => window = null;
        window.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape || Keyboard.Modifiers != ModifierKeys.None) return;
            e.Handled = true;
            if (escape?.Invoke() != false) Close();
        };
        shell.Shortcuts(window);
        KeySettingsControls.FocusFirstField(window);
        window.ShowDialog();
    }

    public static PDWindow MakeWindow(string title, UIElement content, double width, Window? owner) =>
        new(title, content, Math.Min(width, PDScreen.Room(owner).Width - 24))
        {
            Owner = owner,
            ShowInTaskbar = owner is null,
            WindowStartupLocation = owner is null ? WindowStartupLocation.CenterScreen : WindowStartupLocation.CenterOwner,
        };

    // not in the library yet
    public static FrameworkElement Problem(string message)
    {
        var ink = PDColor.RoleInk(PDRole.Fix);
        var text = Said(message, PDFont.SmallStrong, ink, wrap: true);
        AutomationProperties.SetLiveSetting(text, AutomationLiveSetting.Polite);
        return Fill(text, left: Icon(AccountRows.WarningGlyph, 13, ink).Margin(0, 0, 5));
    }

    // not in the library yet
    public static FrameworkElement Progress(string name)
    {
        var turn = new RotateTransform(0, 8, 8);
        var track = new Ellipse { StrokeThickness = 1.75, Margin = new Thickness(1) }
            .Color(Shape.StrokeProperty, PDColor.Track);
        var arc = new Path
        {
            Data = Geometry.Parse("M 8,1.875 A 6.125,6.125 0 1 1 1.875,8"),
            StrokeThickness = 1.75,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            RenderTransform = turn,
        }.Color(Shape.StrokeProperty, PDColor.SecondaryInk);
        var spinner = new Grid
        {
            Width = 16, Height = 16, VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false, Children = { track, arc },
        }.Named(name);
        void UpdateMotion() => turn.BeginAnimation(RotateTransform.AngleProperty, PDLook.Motion
            ? new DoubleAnimation(0, 360, TimeSpan.FromSeconds(0.8)) { RepeatBehavior = RepeatBehavior.Forever }
            : null);
        void MotionChanged(object? sender, PropertyChangedEventArgs e)
        {
            if (e.PropertyName == nameof(SystemParameters.ClientAreaAnimation)) UpdateMotion();
        }
        spinner.Loaded += (_, _) =>
        {
            UpdateMotion();
            SystemParameters.StaticPropertyChanged -= MotionChanged;
            SystemParameters.StaticPropertyChanged += MotionChanged;
        };
        spinner.Unloaded += (_, _) =>
        {
            SystemParameters.StaticPropertyChanged -= MotionChanged;
            turn.BeginAnimation(RotateTransform.AngleProperty, null);
        };
        return spinner;
    }
}

internal sealed class SignInStatus : ContentControl
{
    private readonly SignInFlow flow;
    private readonly Action<bool> changed;
    private bool watching;
    private bool visible;
    private (bool Running, string? Error)? displayed;

    public SignInStatus(SignInFlow flow, Action<bool> changed)
    {
        (this.flow, this.changed) = (flow, changed);
        Focusable = false;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        IsVisibleChanged += (_, _) => WatchVisibility();
        Loaded += (_, _) =>
        {
            if (watching) return;
            watching = true;
            flow.Changed += Update;
            Update();
        };
        Unloaded += (_, _) =>
        {
            watching = false;
            flow.Changed -= Update;
            SetVisible(false);
        };
        Update();
    }

    private void Update()
    {
        WatchVisibility();
        var next = (flow.Running, flow.Running ? null : flow.Error);
        if (displayed == next) return;
        displayed = next;
        changed(flow.Running);
        Content = flow.Running ? RunningLine(flow.Cancel) : flow.Error is { } error ? AccountSheet.Problem(error) : null;
        Visibility = Content is null ? Visibility.Collapsed : Visibility.Visible;
    }

    private void WatchVisibility() => SetVisible(watching && IsVisible && (flow.Running || flow.Error is not null));

    private void SetVisible(bool next)
    {
        if (next == visible) return;
        visible = next;
        flow.Viewers += next ? 1 : -1;
    }

    public static FrameworkElement RunningLine(Action cancel, Action? reopen = null)
    {
        const string words = "Finish signing in in your browser…";
        var link = reopen is null ? null : TextLink("Open the page again", reopen, "Reopen the sign-in page", PDFont.Meta, PDColor.Ink);
        var stop = new PDButton("Cancel", cancel, "Stop this sign-in", small: true).Margin(8);
        var line = Fill(H(8, AccountSheet.Progress(words), Text(words, PDFont.Meta, wrap: true), link), right: stop);
        KeyboardNavigation.SetTabNavigation(line, KeyboardNavigationMode.Local);
        if (link is not null) KeyboardNavigation.SetTabIndex(link, 0);
        KeyboardNavigation.SetTabIndex(stop, 1);
        return line;
    }
}
