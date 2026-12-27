using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.KeySettingsControls;

namespace AgentsMonitor.App;

internal static class ApiKeysPage
{
    internal static readonly Comparer<string> NameOrder = Comparer<string>.Create((a, b) =>
        CultureInfo.CurrentCulture.CompareInfo.Compare(a, b, CompareOptions.IgnoreCase | CompareOptions.NumericOrdering));

    public static UIElement Build(AppStore store, Shell shell)
    {
        var period = new Live<AnthropicPeriod>(store, () => store.AnthropicPeriod, current =>
            new PDGroup("", new PDPicker<AnthropicPeriod>("Anthropic key spend",
                [(AnthropicPeriod.Last30Days, "Last 30 days"), (AnthropicPeriod.Calendar, "Today · Week · Month (UTC)")], current,
                async next => { store.AnthropicPeriod = next; await store.Save(); })));
        var table = new ApiKeysTable(store);
        var filter = Field("Filter keys", "", "Filter keys");
        filter.Width = 160;
        filter.TextChanged += (_, _) => table.Filter(filter.Text);
        var providers = new PDSegments<KeyProvider?>("Provider",
            [(null, "All"), (KeyProvider.OpenRouter, "OpenRouter"), (KeyProvider.Anthropic, "Anthropic")],
            null, table.Scope);
        var keys = new Live<Seq<ApiKeyRow>>(store, () => All(store), rows =>
        {
            table.Set(rows);
            return table;
        });
        var header = V(18, period, Across(providers, filter)).Margin(0, 0, 0, 8);
        var totals = CustomTotals(store, shell).Margin(0, 18);
        var page = new Grid();
        page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        page.RowDefinitions.Add(new RowDefinition());
        page.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        Grid.SetRow(keys, 1);
        Grid.SetRow(totals, 2);
        page.Children.Add(header);
        page.Children.Add(keys);
        page.Children.Add(totals);
        return page.Margin(24, 4, 24, 18);
    }

    internal static Seq<ApiKeyRow> All(AppStore store)
    {
        var router = store.OpenRouterKeys.Select(k =>
            new ApiKeyRow(new KeyRef(KeyProvider.OpenRouter, k.Id), k.DisplayName, KeyWords.KeyTail(k.LastLabel), k.Placement, k.Counted));
        var snapshot = store.AnthropicSpend switch
        {
            AnthropicSpendState.Ok ok => ok.Snapshot,
            AnthropicSpendState.Failed failed => failed.Last,
            _ => null,
        };
        var anthropic = (snapshot?.Keys ?? []).Select(k =>
        {
            var prefs = store.AnthropicPrefs(k.Id);
            return new ApiKeyRow(new KeyRef(KeyProvider.Anthropic, k.Id), k.Name, KeyWords.KeyTail(k.Hint), prefs.Placement, prefs.Counted);
        });
        return router.OrderBy(k => k.Name, NameOrder)
            .Concat(anthropic.OrderBy(k => k.Name, NameOrder)).ToSeq();
    }

    internal static string ProviderName(KeyProvider provider) => provider == KeyProvider.OpenRouter ? "OpenRouter" : "Anthropic";

    private static FrameworkElement CustomTotals(AppStore store, Shell shell)
    {
        var list = List("Custom Totals");
        list.MaxHeight = 3 * 34;
        var empty = new PDNothing("No custom totals. Click + to add one.");
        var layout = V(0, empty, list.Margin(11, 3, 11, 3));
        var removedWords = Said("", PDFont.Small, PDColor.SecondaryInk);
        SpendGroup? removed = null;
        var removedAt = 0;
        Guid? selected = null;
        var updating = false;
        var adding = false;
        var rows = new Dictionary<Guid, (ListBoxItem Item, Action<SpendGroup, int> Update)>();

        var add = PDButton.OnlyIcon(PDGlyph.Add, "Add Custom Total", () => { }, PDButtonKind.Quiet);
        var remove = PDButton.OnlyIcon(PDGlyph.Remove, "Remove Custom Total", () => { }, PDButtonKind.Quiet);
        var edit = new PDButton("Edit…", () => { if (selected is { } id) Edit(id); }, "Its name and its keys", small: true);
        var undo = new PDButton("Undo", () => { }, "Put it back", small: true);
        add.Click += (_, _) => Add();
        remove.Click += (_, _) => Remove();
        undo.Click += (_, _) => Undo();
        var buttons = new PDBlock(Across(H(8, add, remove, edit), H(8, removedWords, undo)));
        var live = new Live<Seq<(SpendGroup Group, int Missing)>>(store,
            () => store.SpendGroupTotals.Select(t => (t.Group, t.Total.Missing)).ToSeq(), totals =>
        {
            updating = true;
            var ids = totals.Select(t => t.Group.Id).ToHashSet();
            foreach (var id in rows.Keys.Where(id => !ids.Contains(id)).ToArray())
            {
                list.Items.Remove(rows[id].Item);
                rows.Remove(id);
            }
            for (int i = 0; i < totals.Count; i++)
            {
                var (group, missing) = totals[i];
                if (!rows.TryGetValue(group.Id, out var row)) rows[group.Id] = row = Total(group.Id);
                row.Update(group, missing);
                int previous = list.Items.IndexOf(row.Item);
                if (previous == i) continue;
                if (previous >= 0) list.Items.RemoveAt(previous);
                list.Items.Insert(i, row.Item);
            }
            Select(selected);
            updating = false;
            empty.Visibility = totals.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            list.Visibility = totals.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
            UpdateButtons();
            return layout;
        });
        list.SelectionChanged += (_, _) =>
        {
            if (updating) return;
            selected = list.SelectedItem is ListBoxItem { Tag: Guid id } ? id : null;
            UpdateButtons();
        };
        list.PreviewKeyDown += (_, e) =>
        {
            if (selected is not { } id) return;
            if (e.Key == Key.Delete) { e.Handled = true; Remove(); }
            if (e.Key is Key.Enter or Key.F2) { e.Handled = true; Edit(id); }
        };
        Menu(list, () => selected is { } id ? [new PDMenuEntry("Edit…", () => Edit(id))] : []);
        return BasicSettings.WithCaption(new PDGroup("Custom Totals", live, buttons),
            "A custom total adds up the keys you pick, from both providers. Hidden keys show nowhere in the panel but still count where In Total is on. Alerts are not affected.");

        (ListBoxItem Item, Action<SpendGroup, int> Update) Total(Guid id)
        {
            var name = Said("", PDFont.Body);
            var count = Text("", PDFont.Body, PDColor.SecondaryInk);
            var collapsed = Check("Show collapsed", false, async on => await store.SetShowsWhenCollapsed(on, id),
                Text("Show collapsed", PDFont.Body));
            var item = Item("", Across(H(8, name, count), collapsed), 30);
            item.Tag = id;
            item.SizeChanged += (_, _) => name.MaxWidth =
                Math.Max(25, item.ActualWidth - count.DesiredSize.Width - collapsed.DesiredSize.Width - 15);
            item.MouseDoubleClick += (_, e) => { if (!collapsed.IsMouseOver) { e.Handled = true; Edit(id); } };
            return (item, Update);

            void Update(SpendGroup group, int missing)
            {
                name.FlowDirection = Direction(group.Name);
                PDEmoji.Fill(name, group.Name);
                name.Tip(group.Name);
                item.Named(group.Name);
                count.Text = KeyWords.KeyCount(group.Members.Count) + (missing > 0 ? $" · {missing} missing" : "");
                collapsed.IsChecked = group.ShowsWhenCollapsed;
                collapsed.Named($"Show {group.Name} when collapsed");
            }
        }

        void Select(Guid? id)
        {
            var wasUpdating = updating;
            updating = true;
            list.SelectedItem = id is { } key && rows.TryGetValue(key, out var row) ? row.Item : null;
            selected = id;
            updating = wasUpdating;
        }

        void UpdateButtons()
        {
            add.IsEnabled = !adding;
            remove.IsEnabled = edit.IsEnabled = selected is not null;
            undo.Visibility = removedWords.Visibility = removed is null ? Visibility.Collapsed : Visibility.Visible;
            if (removed is { } group)
            {
                PDEmoji.Fill(removedWords, $"Removed “{group.Name}”");
                removedWords.FlowDirection = Direction(group.Name);
            }
        }

        async void Add()
        {
            adding = true;
            removed = null;
            UpdateButtons();
            Guid id;
            try { id = await store.AddSpendGroup(); }
            finally
            {
                adding = false;
                UpdateButtons();
            }
            if (list.IsLoaded) Edit(id);
        }

        void Edit(Guid id)
        {
            if (store.SpendGroups.FirstOrDefault(g => g.Id == id) is not { } group) return;
            Select(id);
            Show(list, shell, "Edit Custom Total", TotalEditSheet.Width, close => TotalEditSheet.Build(store, group, close));
        }

        async void Remove()
        {
            if (store.SpendGroups.FirstOrDefault(g => g.Id == selected) is not { } group) return;
            (removed, removedAt) = (group, store.SpendGroups.ToList().IndexOf(group));
            Select(null);
            UpdateButtons();
            await store.RemoveSpendGroup(group.Id);
        }

        async void Undo()
        {
            if (removed is not { } group) return;
            removed = null;
            UpdateButtons();
            await store.RestoreSpendGroup(group, removedAt);
            Select(group.Id);
            UpdateButtons();
        }
    }
}
