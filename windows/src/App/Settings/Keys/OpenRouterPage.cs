using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.BasicSettings;
using static AgentsMonitor.App.KeySettingsControls;

namespace AgentsMonitor.App;

internal static class OpenRouterPage
{
    internal const double AddWidth = 400;

    public static UIElement Build(AppStore store, Shell shell)
    {
        var connect = new PDButton("Connect", () => { }, "Check the key and keep it (Enter)", small: true);
        var key = new KeyPassword("Management key", "sk-or-v1-…", 220, store.ConnectManagementKey, connect, progress: KeyPassword.Checking());
        var status = new Live<(bool Configured, string Words, string Problem)>(store, () => ManagementStatus(store), value =>
        {
            var remove = value.Configured ? new PDButton("Remove…", async () =>
            {
                if (PDWindow.Ask(Window.GetWindow(key.Line), "Remove the management key?",
                    "It is deleted from this PC, and the keys it listed leave the app. Pasted keys stay.", "Remove", danger: true))
                    await store.DisconnectManagementKey();
            }, "Forget the management key", small: true) : null;
            var words = value.Problem.Length == 0 ? Text(value.Words, PDFont.Body, PDColor.SecondaryInk) : null;
            return new PDLine("Status", control: H(8, words, remove)) { Problem = value.Problem };
        });
        var management = WithCaption(new PDGroup("Management Key", key.Line, status),
            "Lists every key in your workspace and the credit balance. Create one on openrouter.ai under Keys → Management keys. Kept encrypted for your Windows account; sent only to openrouter.ai.",
            lines: 3);

        var add = new PDButton("Add Key…", () => Show(key.Line, shell, "Add OpenRouter Key", AddWidth, close => AddKeySheet(store, close)),
            "Paste one key to monitor it", small: true);
        var balance = new Live<(bool Configured, Placement Place)>(store,
            () => (store.Settings.OpenRouter.ManagementKeyConfigured, store.Settings.OpenRouter.BalancePlacement),
            value => new PDPicker<Placement>("Balance", Enum.GetValues<Placement>().Select(p => (p, p.Label())), value.Place,
                async placement => await SaveSettings(store, s => s with { BalancePlacement = placement }))
                { IsEnabled = value.Configured });
        var keys = WithCaption(new PDGroup("Keys", KeysList(store), new PDBlock(H(0, add)), balance),
            "Drag or right-click a key to reorder; this is the panel order. Where a key shows: Settings › API Keys. Balance in Panel or More Page shows in the OpenRouter section header; Tray and Panel adds the tray. The balance needs a management key.",
            lines: 3);

        void Edit(SpendRule rule, bool isNew) =>
            Show(key.Line, shell, isNew ? "Add Spend Alert" : "Edit Spend Alert", SpendRuleSheet.Width,
                close => SpendRuleSheet.Build(store, rule, isNew, close));

        PDButton? addRule = null;
        var rules = new Live<Seq<(SpendRule Rule, string Summary)>>(store, () => store.SpendRules.Select(rule =>
            (rule, rule.Summary(id => store.OpenRouterKeys.FirstOrDefault(k => k.Id == id)?.DisplayName ?? "Removed key")
                + (rule.Level == AlertLevel.Critical ? " · critical" : ""))).ToSeq(), current =>
        {
            if (current.Count == 0) return new PDNothing("No rules yet.");
            var rows = V(0);
            foreach (var (rule, summary) in current)
            {
                var toggle = Check(summary, rule.Enabled, async enabled =>
                {
                    store.SpendRules = store.SpendRules.Select(r => r.Id == rule.Id ? r with { Enabled = enabled } : r).ToSeq();
                    await store.Save();
                }, Said(summary, PDFont.Body).Tip(summary));
                var edit = PDButton.OnlyIcon(PDGlyph.Edit, "Edit Rule", () => Edit(rule, false)).Tip("Edit rule");
                var delete = PDButton.OnlyIcon(PDGlyph.Delete, "Delete Rule", async () =>
                {
                    store.SpendRules = store.SpendRules.Where(r => r.Id != rule.Id).ToSeq();
                    await store.Save();
                    addRule!.Focus();
                }).Tip("Delete rule");
                // The keyboard's place is found again by these: without them the next Enter could delete another rule.
                AutomationProperties.SetAutomationId(edit, "edit-" + Json.Id(rule.Id));
                AutomationProperties.SetAutomationId(delete, "delete-" + Json.Id(rule.Id));
                if (rows.Children.Count > 0) rows.Children.Add(Hairline().Margin(16, 0, 16));
                var row = new PDBlock(Across(toggle, H(2, edit, delete)));
                row.PreviewKeyDown += (_, e) =>
                {
                    if (e.Key == Key.Delete) { e.Handled = true; delete.RaiseEvent(new RoutedEventArgs(Button.ClickEvent)); }
                };
                rows.Children.Add(row);
            }
            return rows;
        });
        addRule = new PDButton("Add Rule…", () => Edit(new SpendRule(), true), "Alert on spend, a cap or the balance", small: true);
        var alerts = WithCaption(new PDGroup("Spend Alerts", rules, new PDBlock(H(0, addRule)), Delivery(store)),
            "Desktop also covers the toast; toast and sound follow Settings → General; ntfy uses the server in Settings → Alerts.");
        return new PDPane(management, keys, alerts);
    }

    private static (bool Configured, string Words, string Problem) ManagementStatus(AppStore store)
    {
        if (!store.Settings.OpenRouter.ManagementKeyConfigured) return (false, "Not connected", "");
        var problem = store.OpenRouterState is OpenRouterState.Failed failed ? failed.Message : store.OpenRouterSnapshot?.ManagementError;
        var status = "Connected · " + KeyWords.KeyCount(store.OpenRouterKeys.Count(k => k.Source == KeySource.Managed));
        if (store.OpenRouterSnapshot?.Balance is { } balance) status += " · balance " + OpenRouter.FormatUsd(balance.Usd);
        if (store.OpenRouterState is OpenRouterState.Idle) status += " · checking…";
        return (true, status, problem ?? "");
    }

    private static Task SaveSettings(AppStore store, Func<OpenRouterSettings, OpenRouterSettings> change)
    {
        store.Settings = store.Settings with { OpenRouter = change(store.Settings.OpenRouter) };
        return store.Save();
    }

    private static PDLine Delivery(AppStore store)
    {
        var settings = store.Settings.OpenRouter;
        var topic = Field("ntfy topic override", settings.NtfyTopicOverride ?? "", "topic override");
        topic.Width = 140;
        topic.IsEnabled = settings.NtfyEnabled;
        topic.TextChanged += async (_, _) => await SaveSettings(store, s => s with { NtfyTopicOverride = topic.Text.Length == 0 ? null : topic.Text });
        var desktop = Check("Desktop", settings.DesktopAlerts, async on => await SaveSettings(store, s => s with { DesktopAlerts = on }), Text("Desktop", PDFont.Body));
        var ntfy = Check("ntfy", settings.NtfyEnabled, async on =>
        {
            topic.IsEnabled = on;
            await SaveSettings(store, s => s with { NtfyEnabled = on });
        }, Text("ntfy", PDFont.Body));
        return new PDLine("Delivery", control: H(12, desktop, ntfy, topic));
    }

    private sealed record Entry(string Id, string Name, string? Label, string? Nickname, string Prompt, KeySource Source);
    private sealed record KeyDrag(string Id);

    private static UIElement KeysList(AppStore store)
    {
        var list = List("OpenRouter keys");
        var none = new PDNothing("No keys yet. Connect a management key above, or add a key.");
        var layout = V(0, none, list.Margin(9, 4, 9, 4));
        Action? stopRename = null;
        list.AddHandler(DragDrop.DragOverEvent, new DragEventHandler((_, e) =>
        {
            if (e.Data.GetData(typeof(KeyDrag)) is not KeyDrag) return;
            var y = e.GetPosition(list).Y;
            if (y >= 22 && y <= list.ActualHeight - 22) return;
            if (LiveFocus.Descendants(list).OfType<ScrollViewer>().FirstOrDefault() is not { } scroll) return;
            if (y < 22) scroll.LineUp();
            else scroll.LineDown();
        }), handledEventsToo: true);
        return new Live<Seq<Entry>>(store, () => store.OpenRouterKeys.Select(key =>
            new Entry(key.Id, key.DisplayName, KeyWords.MaskedLabel(key.LastLabel, key.DisplayName),
                key.Nickname, key.LastName ?? key.LastLabel ?? "Name", key.Source)).ToSeq(), keys =>
        {
            none.Visibility = keys.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            list.Visibility = keys.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
            list.MaxHeight = 8 * 34;

            var selected = (list.SelectedItem as ListBoxItem)?.Tag as Entry;
            var wanted = keys.ToHashSet();
            for (int i = list.Items.Count - 1; i >= 0; i--)
                if (!wanted.Contains((Entry)((ListBoxItem)list.Items[i]).Tag)) list.Items.RemoveAt(i);
            for (int i = 0; i < keys.Count; i++)
            {
                var key = keys[i];
                if (i < list.Items.Count && Equals(((ListBoxItem)list.Items[i]).Tag, key)) continue;
                var item = list.Items.Cast<ListBoxItem>().FirstOrDefault(row => Equals(row.Tag, key)) ?? Make(key);
                list.Items.Remove(item);
                list.Items.Insert(i, item);
            }
            if (selected is not null)
                list.SelectedItem = list.Items.Cast<ListBoxItem>().FirstOrDefault(item => ((Entry)item.Tag).Id == selected.Id);
            return layout;
        });

        ListBoxItem Make(Entry key)
        {
            var grip = Icon("\uE700", 14, PDColor.SecondaryInk).Margin(3, 0, 7);
            var rename = new PDButton(key.Name, () => { }, $"Rename {key.Name}", PDButtonKind.Plain)
            {
                Content = Said(key.Name, PDFont.Body),
                MinWidth = 0,
                HorizontalAlignment = HorizontalAlignment.Left,
            };
            var label = key.Label is { } masked ? Said(masked, PDFont.Small, PDColor.SecondaryInk).Tip(masked) : null;
            var source = Text(key.Source == KeySource.Managed ? "Managed" : "Pasted", PDFont.Small, PDColor.SecondaryInk);
            var nameRow = H(6, rename, label, source);
            // Give the name only the room left by the grip, source and actions.
            var nameHost = Fill(nameRow, left: grip);
            var remove = key.Source == KeySource.Pasted
                ? PDButton.OnlyIcon(PDGlyph.Delete, $"Remove {key.Name}", () => { }).Tip("Remove key") : null;
            var row = Across(nameHost, remove);
            var item = Item(key.Name, row, 34);
            item.Tag = key;
            rename.Click += (_, _) => Rename();
            if (remove is not null) remove.Click += (_, _) => Remove();
            rename.MaxWidth = 240;
            if (label is not null) label.MaxWidth = 108;
            nameHost.SizeChanged += (_, _) => rename.MaxWidth = Math.Max(36,
                nameHost.ActualWidth - grip.ActualWidth - grip.Margin.Left - grip.Margin.Right - source.DesiredSize.Width
                - (label?.DesiredSize.Width ?? 0) - 12);
            AutomationProperties.SetAutomationId(item, key.Id);
            Menu(item, MoveItems);

            Point? pressed = null;
            grip.PreviewMouseLeftButtonDown += (_, e) => pressed = e.GetPosition(grip);
            grip.PreviewMouseLeftButtonUp += (_, _) => pressed = null;
            grip.MouseLeave += (_, _) => { if (Mouse.LeftButton != MouseButtonState.Pressed) pressed = null; };
            grip.MouseMove += (_, e) =>
            {
                if (e.LeftButton != MouseButtonState.Pressed || pressed is not { } start) return;
                var offset = e.GetPosition(grip) - start;
                if (Math.Abs(offset.X) < SystemParameters.MinimumHorizontalDragDistance
                    && Math.Abs(offset.Y) < SystemParameters.MinimumVerticalDragDistance) return;
                pressed = null;
                DragDrop.DoDragDrop(grip, new KeyDrag(key.Id), DragDropEffects.Move);
            };
            item.AllowDrop = true;
            item.DragOver += (_, e) =>
            {
                e.Effects = e.Data.GetData(typeof(KeyDrag)) is KeyDrag drag && drag.Id != key.Id ? DragDropEffects.Move : DragDropEffects.None;
                e.Handled = true;
            };
            item.Drop += async (_, e) =>
            {
                if (e.Data.GetData(typeof(KeyDrag)) is not KeyDrag drag || drag.Id == key.Id) return;
                int from = Index(drag.Id), to = Index(key.Id);
                e.Handled = true;
                if (from >= 0 && to >= 0) await store.MoveKeys([from], to + (e.GetPosition(item).Y >= item.ActualHeight / 2 ? 1 : 0));
            };
            item.PreviewKeyDown += (_, e) =>
            {
                if (e.Key == Key.F2) { e.Handled = true; Rename(); }
                if (e.Key == Key.Delete && remove is not null && stopRename is null) { e.Handled = true; Remove(); }
            };
            return item;

            int Index(string id) => Array.FindIndex(store.OpenRouterKeys.ToArray(), k => k.Id == id);

            IEnumerable<PDMenuEntry?> MoveItems()
            {
                int at = Index(key.Id);
                if (at < 0) return [];
                return
                [
                    new("Move to Top", async () => await Move(0), Enabled: at > 0),
                    new("Move Up", async () => await Move(Index(key.Id) - 1), Enabled: at > 0),
                    new("Move Down", async () => await Move(Index(key.Id) + 2), Enabled: at < store.OpenRouterKeys.Count - 1),
                ];
            }

            Task Move(int to)
            {
                var from = Index(key.Id);
                return from >= 0 ? store.MoveKeys([from], to) : Task.CompletedTask;
            }

            async void Remove()
            {
                if (PDWindow.Ask(Window.GetWindow(item), $"Remove {key.Name}?",
                    "The key is deleted from this PC. To monitor it again, paste it again.", "Remove", danger: true))
                    await store.RemoveKey(key.Id);
            }

            void Rename()
            {
                stopRename?.Invoke();
                var field = Field("Name", key.Nickname ?? "", key.Prompt);
                var save = new PDButton("Save", () => { }, "Use this name (Enter)", small: true);
                var editor = Across(field, save.Margin(6));
                save.Click += (_, _) => Commit();
                nameHost.Children.Remove(nameRow);
                nameHost.Children.Add(editor);
                stopRename = End;
                field.PreviewKeyDown += (_, e) =>
                {
                    if (e.Key != Key.Escape) return;
                    e.Handled = true;
                    End();
                };
                Enter(field, Commit);
                field.Focus();
                field.SelectAll();

                async void Commit()
                {
                    var name = field.Text;
                    End();
                    await store.SetNickname(name, key.Id);
                }

                void End()
                {
                    nameHost.Children.Remove(editor);
                    nameHost.Children.Add(nameRow);
                    stopRename = null;
                    rename.Focus();
                }
            }
        }
    }

    internal static PDSetupSheet AddKeySheet(AppStore store, Action close)
    {
        var add = new PDButton("Add", () => { }, "Check the key and add it (Enter)", PDButtonKind.Filled).Default();
        var progress = KeyPassword.Checking();
        var closed = new CancellationTokenSource();
        var nickname = new PDField("Nickname", "", _ => { }, "optional", width: 210);
        var key = new KeyPassword("API key", "sk-or-v1-…", 210, secret => store.AddPastedKey(secret, nickname.Box.Text, closed.Token), add,
            saved: close, progress: progress, otherField: nickname.Box, inLine: false);
        var sheet = new PDSetupSheet("Add OpenRouter Key",
            "The key is checked once against openrouter.ai, then stored encrypted for your Windows account.",
            new PDGroup("", key.Line, nickname), [Cancel(close), add], leading: progress);
        sheet.Unloaded += (_, _) => closed.Cancel();
        return sheet;
    }
}
