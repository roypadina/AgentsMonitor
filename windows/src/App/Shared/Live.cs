using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace AgentsMonitor.App;

/// <summary>
/// Shows build(snapshot()) and builds again only when the snapshot is another one (compared by value: records, <see cref="Seq{T}"/>).
/// While the user types in it, has a drop-down of it open, or any menu is open, it waits until that ends.
/// </summary>
/// <param name="state">For parts of the panel: also looked at when the user opens or closes something there.</param>
internal sealed class Live<T> : ContentControl where T : notnull
{
    private readonly Func<T> snapshot;
    private readonly Func<T, UIElement> build;
    private T current;
    private bool queued, waiting;

    public Live(AppStore store, Func<T> snapshot, Func<T, UIElement> build, PanelState? state = null)
    {
        (this.snapshot, this.build) = (snapshot, build);
        Focusable = false;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        current = snapshot();
        Content = build(current);

        void MenuClosed() { if (waiting) Look(); }
        var listening = false;
        // Loaded can come twice without an Unloaded in between.
        Loaded += (_, _) =>
        {
            if (!listening)
            {
                listening = true;
                store.Changed += Look;
                if (state is not null) state.Changed += Look;
                OpenMenu.Closed += MenuClosed;
            }
            Look();
        };
        Unloaded += (_, _) =>
        {
            listening = false;
            store.Changed -= Look;
            if (state is not null) state.Changed -= Look;
            OpenMenu.Closed -= MenuClosed;
        };
        AddHandler(LostFocusEvent, new RoutedEventHandler((_, _) => { if (waiting) Look(); }), handledEventsToo: true);
        AddHandler(PasswordBox.PasswordChangedEvent, new RoutedEventHandler((_, _) => { if (waiting) Look(); }));
    }

    /// <summary>Looks at the snapshot again, soon: for something it depends on that is neither in the store nor in the panel's state.</summary>
    public void Look()
    {
        if (queued) return;
        queued = true;
        Dispatcher.BeginInvoke(DispatcherPriority.DataBind, Update);
    }

    private void Update()
    {
        queued = waiting = false;
        if (!IsLoaded) return;
        var next = snapshot();
        if (EqualityComparer<T>.Default.Equals(current, next)) return;
        if (Busy)
        {
            waiting = true;
            return;
        }
        current = next;
        var focus = LiveFocus.Capture(this);
        Content = build(next);
        focus?.Restore(this);
    }

    // The window's own focus, not the keyboard's: that one is nowhere while another app is in front, and the half-typed words are still there.
    private bool Busy => OpenMenu.Any || FocusManager.GetFocusedElement(FocusManager.GetFocusScope(this)) switch
    {
        TextBoxBase { IsReadOnly: false } text => IsAncestorOf(text),
        // An empty one keeps the keyboard after its key was taken: the part has to change then.
        PasswordBox { SecurePassword.Length: > 0 } secret => IsAncestorOf(secret),
        ComboBox { IsDropDownOpen: true } list => IsAncestorOf(list),
        ComboBoxItem item => ItemsControl.ItemsControlFromItemContainer(item) is { } list && IsAncestorOf(list),
        _ => false,
    };
}

/// <summary>The context menu that is open now. A menu made from a row does not say which part it belongs to, so it counts for all.</summary>
internal static class OpenMenu
{
    private static ContextMenu? open;
    public static bool Any => open is { IsOpen: true };
    public static event Action? Closed;

    static OpenMenu()
    {
        EventManager.RegisterClassHandler(typeof(ContextMenu), ContextMenu.OpenedEvent, new RoutedEventHandler((menu, _) => open = (ContextMenu)menu));
        EventManager.RegisterClassHandler(typeof(ContextMenu), ContextMenu.ClosedEvent, new RoutedEventHandler((_, _) =>
        {
            open = null;
            Closed?.Invoke();
        }));
    }
}

/// <summary>Puts the keyboard's focus back on the same control after its part was built again.</summary>
internal sealed record LiveFocus(FrameworkElement Element, string Id, string Name)
{
    public static LiveFocus? Capture(FrameworkElement root)
    {
        // While a sheet or another app is in front, the window still knows where the keyboard goes on.
        var place = Window.GetWindow(root) is { IsActive: false } ? FocusManager.GetFocusedElement(FocusManager.GetFocusScope(root)) : Keyboard.FocusedElement;
        if (place is not FrameworkElement focus || !root.IsAncestorOf(focus)) return null;
        return new(focus, AutomationProperties.GetAutomationId(focus), AutomationProperties.GetName(focus));
    }

    public void Restore(FrameworkElement root)
    {
        if (Window.GetWindow(root) is { IsActive: false } window)
        {
            void Back(object? sender, EventArgs e)
            {
                window.Activated -= Back;
                Restore(root);
            }
            window.Activated += Back;
            return;
        }
        root.Dispatcher.BeginInvoke(DispatcherPriority.Loaded, () =>
        {
            if (!root.IsVisible) return;
            var target = root.IsAncestorOf(Element) ? Element : Descendants(root).OfType<FrameworkElement>().FirstOrDefault(e => e.Focusable && e.IsEnabled && e.IsVisible &&
                (Id.Length > 0 ? AutomationProperties.GetAutomationId(e) == Id : Name.Length > 0 && AutomationProperties.GetName(e) == Name));
            // A refresh in the background must not pull focus into this section. A list that got the focus itself, because its row went, passes it on.
            if (target is null || Keyboard.FocusedElement is FrameworkElement current && current is not Window && current != Element && !current.IsAncestorOf(target) &&
                (root.IsAncestorOf(current) || current.IsVisible))
                return;
            target.Focus();
        });
    }

    public static IEnumerable<DependencyObject> Descendants(DependencyObject root)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            yield return child;
            foreach (var nested in Descendants(child)) yield return nested;
        }
    }
}
