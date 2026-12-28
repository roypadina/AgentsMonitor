using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class KeySettingsControls
{
    public static TextBox Field(string name, string text, string hint = "")
    {
        var box = new TextBox { Text = text, FlowDirection = Direction(text) }.Named(name);
        PDHint.SetText(box, hint);
        box.TextChanged += (_, _) => box.FlowDirection = Direction(box.Text);
        return box;
    }

    public static CheckBox Check(string name, bool value, Action<bool> changed, UIElement? content = null)
    {
        var box = new CheckBox { Content = content, IsChecked = value }.Named(name);
        box.Click += (_, _) => changed(box.IsChecked == true);
        return box;
    }

    public static Grid Across(UIElement left, UIElement? right)
    {
        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition());
        row.Children.Add(left);
        if (right is not null)
        {
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(right, 1);
            row.Children.Add(right);
        }
        return row;
    }

    public static ListBox List(string name)
    {
        var list = new ListBox().Named(name);
        list.SetResourceReference(FrameworkElement.StyleProperty, "PD.List");
        PassWheelOn(list);
        return list;
    }

    /// <summary>A list keeps the mouse wheel for itself even when it has nothing to scroll: then the page around it scrolls.</summary>
    public static void PassWheelOn(ListBox list) => list.PreviewMouseWheel += (_, e) =>
    {
        if (LiveFocus.Descendants(list).OfType<ScrollViewer>().FirstOrDefault() is { } own &&
            (e.Delta > 0 ? own.VerticalOffset > 0 : own.VerticalOffset < own.ScrollableHeight)) return;
        e.Handled = true;
        (VisualTreeHelper.GetParent(list) as UIElement)?.RaiseEvent(new MouseWheelEventArgs(e.MouseDevice, e.Timestamp, e.Delta) { RoutedEvent = UIElement.MouseWheelEvent });
    };

    /// <summary>Once, when the sheet's window is closed. Not Unloaded: Windows' change between light and dark raises that too.</summary>
    public static void WhenClosed(FrameworkElement sheet, Action run)
    {
        sheet.Loaded += Hook;

        void Hook(object sender, RoutedEventArgs e)
        {
            if (Window.GetWindow(sheet) is not { } window) return;
            sheet.Loaded -= Hook;
            window.Closed += (_, _) => run();
        }
    }

    /// <summary>Typing goes into the first field of a sheet at once, as on the Mac.</summary>
    public static void FocusFirstField(Window sheet) => sheet.ContentRendered += (_, _) =>
    {
        if (Keyboard.FocusedElement is TextBox or PasswordBox) return;
        var field = LiveFocus.Descendants(sheet).OfType<Control>().FirstOrDefault(c => c is TextBox { IsReadOnly: false } or PasswordBox && c is { IsEnabled: true, IsVisible: true });
        field?.Focus();
        (field as TextBox)?.SelectAll();
    };

    public static ListBoxItem Item(string name, UIElement content, double height)
    {
        if (content is FrameworkElement element) element.VerticalAlignment = VerticalAlignment.Center;
        var item = new ListBoxItem { Content = content, MinHeight = height }.Named(name);
        item.SetResourceReference(FrameworkElement.StyleProperty, "PD.SidebarItem");
        return item;
    }

    public static void Show(FrameworkElement from, Shell shell, string title, double width, Func<Action, PDSetupSheet> build)
    {
        PDWindow? dialog = null;
        var owner = Window.GetWindow(from);
        var sheet = build(() => { if (dialog?.IsVisible == true) dialog.Close(); });
        KeyboardNavigation.SetTabNavigation(sheet.Children[1], KeyboardNavigationMode.Local);
        KeyboardNavigation.SetTabIndex(sheet.Children[1], 1);
        KeyboardNavigation.SetTabNavigation(sheet.Children[^1], KeyboardNavigationMode.Local);
        KeyboardNavigation.SetTabIndex(sheet.Children[^1], 0);
        dialog = new PDWindow(title, sheet, Math.Min(width, PDScreen.Room(owner).Width))
        {
            Owner = owner,
            ShowInTaskbar = owner is null,
            WindowStartupLocation = owner is null ? WindowStartupLocation.CenterScreen : WindowStartupLocation.CenterOwner,
        };
        shell.Shortcuts(dialog);
        FocusFirstField(dialog);
        dialog.ShowDialog();
    }

    /// <summary>The footer has air of its own above its buttons.</summary>
    public static PDSetupSheet Even(PDSetupSheet sheet)
    {
        ((Border)sheet.Children[2]).Padding = new Thickness(24, 18, 24, 4);
        return sheet;
    }

    public static PDButton Cancel(Action close) => new PDButton("Cancel", close, "Close without changes (Esc)").Cancel();

    public static TextBlock Help(string words) => Text(words, PDFont.Caption, PDColor.SecondaryInk, wrap: true);

    public static void Enter(FrameworkElement field, Action submit)
    {
        field.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter || Keyboard.Modifiers != ModifierKeys.None) return;
            e.Handled = true;
            submit();
        };
    }

    public static void Menu(FrameworkElement control, Func<IEnumerable<PDMenuEntry?>> entries)
    {
        control.ContextMenu = new ContextMenu();
        control.ContextMenuOpening += (_, e) =>
        {
            e.Handled = true;
            var menu = PDMenu.Make(entries());
            if (menu.Items.Count == 0) return;
            NameItems(menu);
            menu.PlacementTarget = control;
            menu.Placement = e.CursorLeft < 0 ? System.Windows.Controls.Primitives.PlacementMode.Bottom
                : System.Windows.Controls.Primitives.PlacementMode.MousePoint;
            menu.IsOpen = true;
        };

        static void NameItems(ItemsControl parent)
        {
            foreach (var item in parent.Items.OfType<MenuItem>())
            {
                if (item.Header is TextBlock words) item.Header = Said(words.Text, PDFont.Meta);
                NameItems(item);
            }
        }
    }
}

internal sealed class KeyPassword
{
    public PasswordBox Box { get; }
    public PDLine Line { get; }

    public KeyPassword(string title, string hint, double width, Func<string, Task> save, PDButton button,
        Action? saved = null, FrameworkElement? progress = null, FrameworkElement? otherField = null,
        bool checkingLabel = false, bool inLine = true)
    {
        Box = new PasswordBox { Width = width }.Named(title, hint);
        PDHint.SetText(Box, hint);
        Line = new PDLine(title, control: inLine ? H(8, Box, progress, button) : Box, said: true);
        var busy = false;
        if (progress is not null) progress.Visibility = Visibility.Collapsed;
        void Enable() => button.IsEnabled = !busy && !string.IsNullOrWhiteSpace(Box.Password);
        Enable();
        Box.PasswordChanged += (_, _) => Enable();
        Box.Unloaded += (_, _) => Box.Clear();
        button.Click += (_, _) => Submit();
        KeySettingsControls.Enter(Box, Submit);

        async void Submit()
        {
            if (!button.IsEnabled) return;
            busy = true;
            Enable();
            Box.IsEnabled = false;
            if (otherField is not null) otherField.IsEnabled = false;
            if (checkingLabel) button.Label("Checking…");
            if (progress is not null) progress.Visibility = Visibility.Visible;
            Line.Problem = "";
            bool succeeded = false;
            try
            {
                await save(Box.Password);
                Box.Clear();
                succeeded = true;
            }
            catch (OpenRouterSetupError error) { Line.Problem = error.Message; }
            catch (AnthropicSetupError error) { Line.Problem = error.Message; }
            catch (OperationCanceledException)
            {
                Box.Clear();
                return;
            }
            finally
            {
                if (progress is not null) progress.Visibility = Visibility.Collapsed;
                if (checkingLabel) button.Label("Connect");
                if (otherField is not null) otherField.IsEnabled = true;
                Box.IsEnabled = true;
                busy = false;
                Enable();
            }
            if (succeeded) saved?.Invoke();
        }
    }

    public static FrameworkElement Checking()
    {
        if (!PDLook.Motion) return Text("Checking…", PDFont.Small, PDColor.SecondaryInk).Named("Checking");
        var bar = new ProgressBar { IsIndeterminate = true, Width = 36, Height = 4, VerticalAlignment = VerticalAlignment.Center }
            .Color(Control.ForegroundProperty, PDColor.Accent).Color(Control.BackgroundProperty, PDColor.Track).Named("Checking");
        AutomationProperties.SetLiveSetting(bar, AutomationLiveSetting.Polite);
        return bar;
    }
}
