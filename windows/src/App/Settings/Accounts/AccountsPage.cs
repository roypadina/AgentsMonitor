using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.BasicSettings;

namespace AgentsMonitor.App;

internal static class AccountsPage
{
    public static UIElement Build(AppStore store, Shell shell) => new Page(store, shell).Build();

    private sealed record Row(Guid Id, string Name, string? Email, string Login, Provider Provider);
    private sealed record Rows(Seq<Row> Items, ProviderBadgeStyle Badge, bool Colored);

    private sealed class Page(AppStore store, Shell shell)
    {
        private const string SignInAgain = "Sign In Again…";
        private const string UseFolder = "Use Claude Code's Login Instead…";
        private const double RowHeight = 46;
        // A selectable list with room for login and provider columns is not in the library yet.
        private readonly ListBox list = new()
        {
            MaxHeight = 6 * RowHeight + 9, MinHeight = 2 * RowHeight + 9, Padding = new Thickness(0, 5, 0, 4),
        };
        private readonly ContentControl items = new() { Focusable = false, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        private Guid? selection = store.Accounts.FirstOrDefault()?.Id;
        private Live<(Guid? Id, bool HasAccounts)>? details;
        private PDButton? remove;
        private bool filling;
        private (Guid Id, Point Point)? drag;

        private Account? Find(Guid id) => store.Accounts.FirstOrDefault(a => a.Id == id);

        public UIElement Build()
        {
            list.SetResourceReference(FrameworkElement.StyleProperty, "PD.List");
            list.Named("Accounts");
            KeyboardNavigation.SetTabNavigation(list, KeyboardNavigationMode.Once);
            list.SelectionChanged += (_, _) =>
            {
                if (filling || !ReferenceEquals(items.Content, list)) return;
                Select((list.SelectedItem as ListBoxItem)?.Tag as Guid?);
            };
            list.PreviewKeyDown += ListKey;
            KeySettingsControls.PassWheelOn(list);
            list.PreviewMouseLeftButtonUp += (_, _) => drag = null;
            list.PreviewMouseMove += Drag;
            list.PreviewDragOver += (_, e) =>
            {
                if (!e.Data.GetDataPresent(typeof(Guid))) return;
                var scroll = LiveFocus.Descendants(list).OfType<ScrollViewer>().FirstOrDefault();
                if (scroll is null || scroll.ScrollableHeight == 0) return;
                var y = e.GetPosition(list).Y;
                if (y < 16) scroll.LineUp();
                else if (y > list.ActualHeight - 16) scroll.LineDown();
            };

            PDButton? add = null;
            add = PDButton.OnlyIcon(PDGlyph.Add, "Add Account",
                () => PDMenu.Below(add!, AddMenu(add!)), PDButtonKind.Quiet, 13);
            remove = PDButton.OnlyIcon(PDGlyph.Remove, "Remove Account", () =>
            {
                if (selection is { } id) Remove(id);
            }, PDButtonKind.Quiet, 13);
            details = new(store, () => (selection, store.Accounts.Count > 0), selected => Options(selected.Id, selected.HasAccounts));
            var rows = new Live<Rows>(store, Snapshot, FillList);
            return new PDPane(new PDGroup("", rows, new PDBlock(H(8, add, remove))), details);
        }

        private Rows Snapshot() => new(store.Accounts.Select(a => new Row(a.Id, a.Name, store.AccountEmails.GetValueOrDefault(a.Id),
            AccountChanges.LoginLabel(a), a.Provider)).ToSeq(), store.Settings.ProviderBadge, store.Settings.ProviderColors);

        private UIElement FillList(Rows rows)
        {
            filling = true;
            bool focused = list.IsKeyboardFocusWithin;
            list.Items.Clear();
            foreach (var row in rows.Items)
            {
                var email = row.Email is not null && row.Email != row.Name ? row.Email : null;
                var name = Said(row.Name, PDFont.BodyStrong);
                var trailing = H(8, Text(row.Login, PDFont.Small, PDColor.SecondaryInk), Badge(row.Provider, rows.Badge, rows.Colored));
                var words = V(1, name, email is null ? null : Said(email, PDFont.Small, PDColor.SecondaryInk));
                words.VerticalAlignment = VerticalAlignment.Center;
                // Give a two-line name room inside the card's fixed row height.
                var content = Fill(words, right: trailing).Margin(0, -8, 0, -8);
                var item = new ListBoxItem { Tag = row.Id, Content = content, Height = RowHeight - 2, AllowDrop = true };
                item.SetResourceReference(FrameworkElement.StyleProperty, "PD.CardItem");
                AutomationProperties.SetAutomationId(item, Json.Id(row.Id));
                item.Named(string.Join(", ", new[] { row.Name, email, row.Login, row.Provider.DisplayName() }.OfType<string>()));
                item.ContextMenu = PDMenu.Make(RowMenu(row.Id, item));
                item.PreviewMouseRightButtonDown += (_, _) => { item.IsSelected = true; item.Focus(); };
                item.PreviewMouseLeftButtonDown += (_, e) => drag = (row.Id, e.GetPosition(list));
                item.MouseDoubleClick += (_, e) =>
                {
                    if (e.ChangedButton != MouseButton.Left) return;
                    drag = null;
                    e.Handled = true;
                    Rename(row.Id, item);
                };
                item.DragOver += (_, e) =>
                {
                    e.Effects = e.Data.GetData(typeof(Guid)) is Guid source && source != row.Id ? DragDropEffects.Move : DragDropEffects.None;
                    e.Handled = true;
                };
                item.Drop += (_, e) =>
                {
                    if (e.Data.GetData(typeof(Guid)) is not Guid source || source == row.Id) return;
                    int target = Index(row.Id);
                    if (target >= 0) Move(source, target + (e.GetPosition(item).Y >= item.ActualHeight / 2 ? 1 : 0));
                    e.Handled = true;
                };
                list.Items.Add(item);
                if (selection == row.Id) item.IsSelected = true;
            }
            if (list.SelectedItem is null) selection = null;
            if (rows.Items.Count == 0) items.Content = new PDNothing("No accounts yet. Click + to add one.", PDGlyph.People);
            else if (!ReferenceEquals(items.Content, list)) items.Content = list;
            filling = false;
            Select(selection);
            if (focused) (list.SelectedItem as ListBoxItem)?.Focus();
            return items;
        }

        private void Select(Guid? id)
        {
            selection = id;
            remove!.IsEnabled = id is not null;
            details!.Look();
        }

        private UIElement Options(Guid? selected, bool hasAccounts)
        {
            if (selected is not { } id || Find(id) is not { } account)
                return !hasAccounts ? new Border { Visibility = Visibility.Collapsed }
                    : Caption("Select an account to change its options.").Margin(4);

            Live<T> Line<T>(Func<Account, T> read, Func<T, UIElement> draw) where T : notnull =>
                new(store, () => read(Find(id) ?? account), draw);

            var caption = new Live<bool>(store, () => Find(id) is { NtfyEnabled: true } current
                && string.IsNullOrEmpty(current.NtfyTopicOverride) && store.Settings.NtfyDefaultTopic.Length == 0,
                needed => needed ? Caption("ntfy alerts need a topic: set one here, or a default topic in Alerts.").Margin(4, 0, 4, 7)
                    : new Border { Visibility = Visibility.Collapsed });
            var group = new PDGroup("",
                Line(a => a.Name, name =>
                {
                    PDButton? rename = null;
                    rename = new("Rename…", () => Rename(id, rename!), "Give this account another name", small: true);
                    var value = new Border { MaxWidth = 300, Child = Said(name, PDFont.Body, PDColor.SecondaryInk).Tip(name) };
                    return new PDLine("Name", control: Fill(value, right: rename.Margin(8)));
                }),
                Line(a => a.Placement, placement => new PDPicker<Placement>("Show in",
                    Enum.GetValues<Placement>().Select(p => (p, p.Label())), placement, p => _ = store.SetPlacement(p, id))),
                Line(a => a.DesktopAlerts, enabled => new PDToggle("Windows alerts", enabled,
                    on => Update(id, a => a with { DesktopAlerts = on })).Tip("Desktop notification and toast for this account")),
                Line(a => a.NtfyEnabled, enabled => new PDToggle("ntfy alerts", enabled, on => Update(id, a => a with { NtfyEnabled = on }))),
                Line(a => a.NtfyTopicOverride ?? "", topic => new PDField("ntfy topic", topic,
                    value => Update(id, a => a with { NtfyTopicOverride = value.Length == 0 ? null : value }), "Default topic", width: 240)),
                Line(a => (a.Kind, a.Provider), login => new PDLine("Login", control: Login(id, login.Kind, login.Provider))));
            return V(0, caption, group, V(4,
                Caption("Claude Code login: read from the profile folder, where Claude Code keeps it fresh. Own login: Agents Monitor signed in itself and keeps it fresh (setup-token or API-key profiles, other computers).", lines: 3),
                Caption("Drag accounts, or right-click → Move Up / Move Down, to reorder. The tray and panel follow this order. Double-click an account to rename it.", lines: 3)).Margin(4, 18, 4));
        }

        private FrameworkElement Login(Guid id, AccountKind kind, Provider provider)
        {
            if (kind is AccountKind.Local local)
            {
                if (provider == Provider.Gemini)
                    return Text("Google's Antigravity tool", PDFont.Body, PDColor.SecondaryInk).Named("Google's Antigravity tool")
                        .Tip("Agents Monitor runs only agy usage --json, at most every 10 minutes (every 2 after a failed try). The tool keeps its own sign-in");
                var folder = Paths.Short(local.ConfigDirPath, shell.Backend.Home);
                var value = Said(folder, PDFont.Body, PDColor.SecondaryInk).Named(folder)
                    .Tip($"{local.ConfigDirPath}\nRead from the login {(provider == Provider.Codex ? "Codex" : "Claude Code")} keeps in this folder");
                value.MaxWidth = 380;
                return value;
            }
            PDButton? change = null;
            change = new("Change", () => PDMenu.Below(change!, [
                new(SignInAgain, () => SignInAgainSheet.Show(store, shell, id)),
                new(UseFolder, () => Convert(id, change!)),
            ], right: true), "Sign in again, or use Claude Code's login", small: true);
            return Fill(Text("Agents Monitor's own", PDFont.Body, PDColor.SecondaryInk), right: change.Margin(8));
        }

        private void Update(Guid id, Func<Account, Account> change) =>
            _ = store.SetAccounts(store.Accounts.Select(a => a.Id == id ? change(a) : a).ToSeq(), []);

        private IReadOnlyList<PDMenuEntry?> AddMenu(FrameworkElement from) =>
        [
            new("Claude Account…", () => AddClaudeAccountSheet.Show(shell, Window.GetWindow(from))),
            new("OpenAI Account…", () => AddCodex(from)),
            new("Gemini Account…", () => AddGeminiAccountSheet.Show(shell, Window.GetWindow(from)),
                Enabled: store.Accounts.All(a => a.Provider != Provider.Gemini)),
            new("Claude Account from Another Computer…", () => SignInAgainSheet.ShowAdd(shell, Window.GetWindow(from))),
        ];

        private IEnumerable<PDMenuEntry?> RowMenu(Guid id, FrameworkElement from)
        {
            var account = Find(id)!;
            var at = Index(id);
            yield return new("Rename…", () => Rename(id, from), "F2");
            if (SignInFlow.OffersSignInAgainInMenu(account)) yield return new(SignInAgain, () => SignInAgainSheet.Show(store, shell, id));
            if (account.Kind is AccountKind.Remote) yield return new(UseFolder, () => Convert(id, from));
            yield return null;
            yield return new("Move Up", () => MoveBy(id, -1), "Alt+Up", Enabled: at > 0);
            yield return new("Move Down", () => MoveBy(id, 1), "Alt+Down", Enabled: at < store.Accounts.Count - 1);
            yield return null;
            yield return new("Remove", () => Remove(id), "Delete");
        }

        private void Rename(Guid id, FrameworkElement from)
        {
            if (Find(id) is { } account) RenameAccountSheet.Show(shell, account, Window.GetWindow(from));
        }

        private async void AddCodex(FrameworkElement from)
        {
            if (ProfileFolderDialog.Pick(Window.GetWindow(from), shell.Backend.Home.UserHome) is { } folder)
                await shell.Backend.Changes.AddCodex(folder);
        }

        private async void Convert(Guid id, FrameworkElement from)
        {
            if (Find(id) is { } account && ProfileFolderDialog.Pick(Window.GetWindow(from), shell.Backend.Home.UserHome) is { } folder)
                await shell.Backend.Changes.UseClaudeCodeLogin(account, folder);
        }

        private async void Remove(Guid id)
        {
            if (Find(id) is not { } account) return;
            var at = Index(id);
            await shell.Backend.Changes.Remove(account);
            if (Find(id) is not null) return;
            // The keyboard goes on at the next account.
            _ = list.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Background, () =>
            {
                if (selection is not null || list.Items.Count == 0) return;
                list.SelectedIndex = Math.Min(at, list.Items.Count - 1);
                (list.SelectedItem as ListBoxItem)?.Focus();
            });
        }

        private int Index(Guid id) => Array.FindIndex(store.Accounts.ToArray(), a => a.Id == id);

        private void MoveBy(Guid id, int by)
        {
            var at = Index(id);
            if (at >= 0 && at + by >= 0 && at + by < store.Accounts.Count) Move(id, at + (by < 0 ? -1 : 2));
        }

        private void Move(Guid id, int destination)
        {
            var at = Index(id);
            if (at < 0 || at == destination || at + 1 == destination) return;
            store.MoveAccounts([at], destination);
            _ = store.Save();
        }

        private void ListKey(object sender, KeyEventArgs e)
        {
            if (selection is not { } id) return;
            if (Keyboard.Modifiers == ModifierKeys.Alt && e.SystemKey is Key.Up or Key.Down)
            {
                e.Handled = true;
                MoveBy(id, e.SystemKey == Key.Up ? -1 : 1);
            }
            else if (Keyboard.Modifiers == ModifierKeys.None && e.Key is Key.F2 or Key.Enter or Key.Delete)
            {
                e.Handled = true;
                if (e.Key == Key.Delete) Remove(id);
                else Rename(id, list);
            }
        }

        private void Drag(object sender, MouseEventArgs e)
        {
            if (e.LeftButton != MouseButtonState.Pressed || drag is not { } start) return;
            var moved = e.GetPosition(list) - start.Point;
            if (Math.Abs(moved.X) < SystemParameters.MinimumHorizontalDragDistance && Math.Abs(moved.Y) < SystemParameters.MinimumVerticalDragDistance) return;
            drag = null;
            DragDrop.DoDragDrop(list, new DataObject(typeof(Guid), start.Id), DragDropEffects.Move);
        }
    }

    internal static UIElement? Badge(Provider provider, ProviderBadgeStyle style, bool colored)
    {
        if (style == ProviderBadgeStyle.Hidden) return null;
        var name = provider.DisplayName();
        var word = Text(name, PDFont.SmallStrong, PDColor.SecondaryInk);
        var contents = new Grid();
        if (colored)
        {
            contents.Children.Add(ProviderBadge.Tinted(new PDCapsule { Opacity = 0.18, IsHitTestVisible = false }, Border.BackgroundProperty, provider));
            ProviderBadge.Tinted(word, TextBlock.ForegroundProperty, provider);
        }
        contents.Children.Add(H(4, style is ProviderBadgeStyle.Icon or ProviderBadgeStyle.IconAndName ? ProviderBadge.Glyph(provider, colored) : null,
            style is ProviderBadgeStyle.Name or ProviderBadgeStyle.IconAndName ? word : null).Margin(7, 2, 7, 2));
        var badge = new PDCapsule { Child = contents, VerticalAlignment = VerticalAlignment.Center };
        return (colored ? badge : badge.Color(Border.BackgroundProperty, PDColor.Track)).Named(name);
    }
}
