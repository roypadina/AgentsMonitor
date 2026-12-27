using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.KeySettingsControls;

namespace AgentsMonitor.App;

// not in the library yet
internal sealed class ApiKeysTable : DockPanel
{
    private enum Column { Name, Key, Show, Counted, Collapsed, Tray }

    private readonly AppStore store;
    private readonly DataGrid grid;
    private readonly ObservableCollection<Row> displayed = [];
    private readonly HashSet<KeyRef> selection = [];
    private readonly TextBlock count = Text("", PDFont.Small, PDColor.SecondaryInk);
    private readonly TextBlock empty = Text("", PDFont.Body, PDColor.SecondaryInk, wrap: true);
    private readonly PDStack bulk = H(12);
    private readonly TextBlock listed = Text("", PDFont.Body, PDColor.SecondaryInk);
    private readonly (Column Kind, CheckBox Box)[] bulkBoxes;
    private Seq<ApiKeyRow> all = [];
    private KeyProvider? scope;
    private string filter = "";
    private ListSortDirection? order;
    private bool updating;

    public ApiKeysTable(AppStore store)
    {
        this.store = store;
        grid = new DataGrid
        {
            ItemsSource = displayed,
            AutoGenerateColumns = false,
            HeadersVisibility = DataGridHeadersVisibility.Column,
            SelectionMode = DataGridSelectionMode.Extended,
            SelectionUnit = DataGridSelectionUnit.FullRow,
            CanUserAddRows = false,
            CanUserDeleteRows = false,
            CanUserReorderColumns = false,
            CanUserResizeRows = false,
            IsReadOnly = true,
            EnableRowVirtualization = true,
            GridLinesVisibility = DataGridGridLinesVisibility.None,
            BorderThickness = new Thickness(0),
            RowHeight = 26,
            ColumnHeaderHeight = 29,
            FontFamily = PDFont.Body.Family,
            FontSize = PDFont.Body.Size,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        }.Color(Control.BackgroundProperty, PDColor.Window)
         .Color(Control.ForegroundProperty, PDColor.Ink)
         .Named("API Keys");
        grid.AlternationCount = 2;
        // Not recycled: WPF keeps a cell's content for the next row, and a KeyCell belongs to its key.
        VirtualizingPanel.SetVirtualizationMode(grid, VirtualizationMode.Standard);
        KeyboardNavigation.SetTabNavigation(grid, KeyboardNavigationMode.Once);
        grid.RowStyle = RowStyle();
        grid.CellStyle = CellStyle();
        grid.ColumnHeaderStyle = HeaderStyle();
        grid.Columns.Add(new KeyColumn(this, Column.Name, "Name", new DataGridLength(1, DataGridLengthUnitType.Star)) { MinWidth = 110 });
        grid.Columns.Add(new KeyColumn(this, Column.Key, "Key", 63));
        grid.Columns.Add(new KeyColumn(this, Column.Show, "Show", 49));
        grid.Columns.Add(new KeyColumn(this, Column.Counted, "In Total", 65));
        grid.Columns.Add(new KeyColumn(this, Column.Collapsed, "Collapsed", 81));
        grid.Columns.Add(new KeyColumn(this, Column.Tray, "Tray", 48));

        grid.Sorting += (_, e) =>
        {
            e.Handled = true;
            order = order == ListSortDirection.Ascending ? ListSortDirection.Descending : ListSortDirection.Ascending;
            e.Column.SortDirection = order;
            Refresh();
        };
        grid.SelectionChanged += (_, e) =>
        {
            if (updating) return;
            foreach (var row in e.RemovedItems.OfType<Row>()) selection.Remove(row.Key.Id);
            foreach (var row in e.AddedItems.OfType<Row>()) selection.Add(row.Key.Id);
        };
        grid.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Space || Keyboard.Modifiers != ModifierKeys.None || e.OriginalSource is CheckBox
                || grid.CurrentItem is not Row row || grid.CurrentColumn is not KeyColumn column || column.Kind is Column.Name or Column.Key
                || !CanChange(row.Key, column.Kind)) return;
            e.Handled = true;
            Change(Targets(row), column.Kind, !IsOn(row.Key, column.Kind));
        };
        grid.PreviewMouseRightButtonDown += (_, e) =>
        {
            var target = e.OriginalSource as DependencyObject;
            while (target is Visual && target is not DataGridRow) target = VisualTreeHelper.GetParent(target);
            if (target is DataGridRow { IsSelected: false } row) grid.SelectedItem = row.Item;
        };
        Menu(grid, ContextActions);

        bulk.Children.Add(listed);
        bulkBoxes = new[] { (Column.Show, "Show"), (Column.Counted, "In Total"), (Column.Collapsed, "Collapsed") }
            .Select(pair =>
            {
                var box = new CheckBox { Content = Text(pair.Item2, PDFont.Body), IsThreeState = true };
                box.Click += (_, _) =>
                {
                    var rows = displayed.Select(r => r.Key).Where(k => CanChange(k, pair.Item1)).ToArray();
                    Change(rows, pair.Item1, !rows.All(k => IsOn(k, pair.Item1)));
                };
                bulk.Children.Add(box);
                return (pair.Item1, box);
            }).ToArray();
        empty.HorizontalAlignment = HorizontalAlignment.Center;
        empty.TextAlignment = TextAlignment.Center;
        empty.IsHitTestVisible = false;
        var center = new Grid { Children = { grid, empty.Margin(16, 28, 16) } };
        SetDock(bulk, Dock.Top);
        SetDock(count, Dock.Bottom);
        Children.Add(bulk.Margin(0, 0, 0, 8));
        Children.Add(count.Margin(0, 7));
        Children.Add(center);
    }

    public void Set(Seq<ApiKeyRow> rows)
    {
        all = rows;
        selection.IntersectWith(all.Select(k => k.Id));
        Refresh();
    }

    public void Filter(string text)
    {
        filter = text;
        Refresh();
    }

    public void Scope(KeyProvider? provider)
    {
        scope = provider;
        Refresh();
    }

    private void Refresh()
    {
        var shown = KeyWords.Listed(all, scope, filter);
        if (order is { } sort)
            shown = (sort == ListSortDirection.Ascending
                ? shown.OrderBy(k => k.Name, ApiKeysPage.NameOrder)
                : shown.OrderByDescending(k => k.Name, ApiKeysPage.NameOrder)).ToArray();
        // An unchanged item keeps its row, scroll position and focused cell across polls.
        var visible = shown.Select(k => k.Id).ToHashSet();
        updating = true;
        for (int i = displayed.Count - 1; i >= 0; i--)
            if (!visible.Contains(displayed[i].Key.Id)) displayed.RemoveAt(i);
        for (int i = 0; i < shown.Count; i++)
        {
            var key = shown[i];
            if (i < displayed.Count && displayed[i].Key.Id == key.Id)
            {
                displayed[i].Set(key);
                continue;
            }
            var row = displayed.FirstOrDefault(r => r.Key.Id == key.Id);
            if (row is not null)
            {
                row.Set(key);
                displayed.Move(displayed.IndexOf(row), i);
            }
            else
            {
                row = new Row(key);
                displayed.Insert(i, row);
            }
            if (selection.Contains(key.Id) && !grid.SelectedItems.Contains(row)) grid.SelectedItems.Add(row);
        }
        updating = false;
        count.Text = KeyWords.CountLine(all);
        empty.Text = all.Count == 0 ? "No keys yet. Connect OpenRouter or Anthropic API in their panes."
            : shown.Count == 0 ? "No keys match." : "";
        empty.Visibility = empty.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        RefreshBulk(shown);
    }

    private void RefreshBulk(IReadOnlyList<ApiKeyRow> shown)
    {
        listed.Text = $"All {shown.Count} listed:";
        foreach (var (kind, box) in bulkBoxes)
        {
            var rows = shown.Where(k => CanChange(k, kind)).ToArray();
            var on = rows.Count(k => IsOn(k, kind));
            box.IsEnabled = rows.Length > 0;
            box.IsChecked = on == 0 ? false : on == rows.Length ? true : null;
            box.Named($"{((TextBlock)box.Content).Text}, all {rows.Length} listed keys");
        }
    }

    private static bool CanChange(ApiKeyRow row, Column kind) => kind switch
    {
        Column.Tray => row.Id.Provider == KeyProvider.OpenRouter && row.Placement.ShowsOnMore(),
        Column.Collapsed => row.Placement.ShowsOnMore(),
        _ => true,
    };

    private static bool IsOn(ApiKeyRow row, Column kind) => kind switch
    {
        Column.Show => row.Placement.ShowsOnMore(),
        Column.Counted => row.Counted,
        Column.Collapsed => row.Placement.ShowsInPopover(),
        Column.Tray => row.Placement.ShowsInMenuBar(),
        _ => false,
    };

    private ApiKeyRow[] Targets(Row row) => selection.Contains(row.Key.Id)
        ? displayed.Select(r => r.Key).Where(k => selection.Contains(k.Id)).ToArray()
        : [row.Key];

    private async void Change(IReadOnlyList<ApiKeyRow> rows, Column kind, bool on)
    {
        var eligible = rows.Where(k => CanChange(k, kind)).ToArray();
        if (kind == Column.Counted)
        {
            await store.SetCounted(on, eligible.Select(k => k.Id).ToArray());
            return;
        }
        var groups = eligible.GroupBy(k => kind switch
        {
            Column.Show => k.Placement.WithMore(on),
            Column.Collapsed => k.Placement.WithPopover(on),
            _ => k.Placement.WithMenuBar(on),
        });
        await Task.WhenAll(groups.Select(g => store.SetPlacement(g.Key, g.Select(k => k.Id).ToArray())).ToArray());
    }

    private IEnumerable<PDMenuEntry?> ContextActions()
    {
        var rows = displayed.Select(r => r.Key).ToArray();
        var picked = rows.Where(k => selection.Contains(k.Id)).ToArray();
        if (picked.Length > 0)
        {
            foreach (var entry in KeyActions(picked)) yield return entry;
            yield return null;
        }
        if (rows.Length > 0) yield return new($"All {rows.Length} Listed Keys", Items: KeyActions(rows));
    }

    private PDMenuEntry?[] KeyActions(ApiKeyRow[] rows)
    {
        var refs = rows.Select(k => k.Id).ToArray();
        var totals = store.SpendGroups.Select(group => new PDMenuEntry(group.Name, async () =>
        {
            if (store.SpendGroups.FirstOrDefault(g => g.Id == group.Id) is { } current)
                await store.SetSpendGroupMembers(current.Id, current.Members.Concat(refs).ToArray());
        })).ToArray();
        return
        [
            new("Show", () => Change(rows, Column.Show, true)),
            new("Hide", () => Change(rows, Column.Show, false)),
            null,
            new("Count in Total", () => Change(rows, Column.Counted, true)),
            new("Don't Count", () => Change(rows, Column.Counted, false)),
            null,
            new("Show When Collapsed", () => Change(rows, Column.Collapsed, true)),
            new("Don't Show When Collapsed", () => Change(rows, Column.Collapsed, false)),
            null,
            new("Add to Total", Items: totals.Length > 0 ? totals : [new("No custom totals", Enabled: false)]),
        ];
    }

    private sealed class Row(ApiKeyRow key)
    {
        public ApiKeyRow Key { get; private set; } = key;
        public event EventHandler<EventArgs>? Changed;
        public override string ToString() => Key.Name;
        public void Set(ApiKeyRow value)
        {
            if (Key == value) return;
            Key = value;
            Changed?.Invoke(this, EventArgs.Empty);
        }
    }

    private sealed class KeyColumn : DataGridColumn
    {
        private readonly ApiKeysTable table;
        public Column Kind { get; }

        public KeyColumn(ApiKeysTable table, Column kind, string title, DataGridLength width)
        {
            this.table = table;
            Kind = kind;
            Header = Text(title, PDFont.BodyStrong).Named(title);
            Width = width;
            CanUserSort = kind == Column.Name;
        }

        protected override FrameworkElement GenerateElement(DataGridCell cell, object dataItem) =>
            new KeyCell(table, (Row)dataItem, Kind);

        protected override FrameworkElement GenerateEditingElement(DataGridCell cell, object dataItem) => GenerateElement(cell, dataItem);
    }

    private sealed class KeyCell : Border
    {
        private readonly Row row;
        private readonly Column kind;
        private readonly CheckBox? box;
        private ApiKeyRow[]? mouseTargets;

        public KeyCell(ApiKeysTable table, Row row, Column kind)
        {
            (this.row, this.kind) = (row, kind);
            Padding = new Thickness(kind == Column.Name ? 16 : 8, 0, 3, 0);
            if (kind is Column.Show or Column.Counted or Column.Collapsed or Column.Tray)
            {
                box = Check("", false, on =>
                {
                    var targets = mouseTargets ?? table.Targets(row);
                    mouseTargets = null;
                    table.Change(targets, kind, on);
                });
                box.PreviewMouseLeftButtonDown += (_, _) => mouseTargets = table.Targets(row);
                box.LostMouseCapture += (_, _) => box.Dispatcher.BeginInvoke(() => mouseTargets = null);
                Child = box;
            }
            WeakEventManager<Row, EventArgs>.AddHandler(row, nameof(Row.Changed), Update);
            Update(this, EventArgs.Empty);
        }

        private void Update(object? sender, EventArgs args)
        {
            var key = row.Key;
            var name = key.Name;
            if (kind == Column.Name)
            {
                var provider = ApiKeysPage.ProviderName(key.Id.Provider);
                if (Child is FrameworkElement previous && Equals(previous.Tag, name)) return;
                var mark = ProviderBadge.Tinted(new Border { Width = 3, Height = 14, CornerRadius = new CornerRadius(1.5), VerticalAlignment = VerticalAlignment.Center },
                    Border.BackgroundProperty, key.Id.Provider == KeyProvider.OpenRouter ? Provider.OpenRouter : Provider.Claude);
                var words = Said(name, PDFont.BodyStrong);
                words.HorizontalAlignment = HorizontalAlignment.Left;  // also a Hebrew name starts at the mark
                Child = Fill(words, left: mark.Margin(0, 0, 6)).Tip($"{name} · {provider}");
                ((FrameworkElement)Child).Tag = name;
                this.Named($"{name}, {provider}");
                return;
            }
            if (kind == Column.Key)
            {
                if (Child is TextBlock old && old.Text == key.Tail) return;
                Child = Said(key.Tail, PDFont.Body, PDColor.SecondaryInk).Tip(key.Tail);
                return;
            }
            box!.IsChecked = IsOn(key, kind);
            box.IsEnabled = CanChange(key, kind);
            if (kind == Column.Tray && key.Id.Provider == KeyProvider.Anthropic) box.Visibility = Visibility.Collapsed;
            box.Named(kind switch
            {
                Column.Show => $"Show {name}",
                Column.Counted => $"Count {name} in Total",
                Column.Collapsed => $"Show when collapsed {name}",
                _ => $"Show in tray {name}",
            });
        }
    }

    private static Style HeaderStyle()
    {
        var style = new Style(typeof(DataGridColumnHeader));
        style.Setters.Add(new Setter(Control.FontWeightProperty, PDFont.BodyStrong.Weight));
        style.Setters.Add(new Setter(Control.PaddingProperty, new Thickness(8, 0, 3, 0)));
        style.Setters.Add(new Setter(Control.ForegroundProperty, new DynamicResourceExtension(PDColor.Ink)));
        style.Setters.Add(new Setter(Control.BackgroundProperty, new DynamicResourceExtension(PDColor.Window)));
        style.Setters.Add(new Setter(Control.BorderBrushProperty, new DynamicResourceExtension(PDColor.Stroke)));
        style.Setters.Add(new Setter(Control.BorderThicknessProperty, new Thickness(0, 0, 1, 1)));
        return style;
    }

    private static Style RowStyle()
    {
        var style = new Style(typeof(DataGridRow));
        var row = new FrameworkElementFactory(typeof(Grid));
        row.SetValue(Panel.BackgroundProperty, Brushes.Transparent);
        var stripe = new FrameworkElementFactory(typeof(Border), "Stripe");
        stripe.SetValue(MarginProperty, new Thickness(10, 0, 10, 0));
        stripe.SetValue(Border.CornerRadiusProperty, new CornerRadius(PDRadius.Field));
        stripe.SetValue(IsHitTestVisibleProperty, false);
        row.AppendChild(stripe);
        row.AppendChild(new FrameworkElementFactory(typeof(DataGridCellsPresenter), "PART_CellsPresenter"));

        var template = new ControlTemplate(typeof(DataGridRow)) { VisualTree = row };
        AddStripe(DataGridRow.AlternationIndexProperty, 1, PDColor.SoftHover);
        AddStripe(IsMouseOverProperty, true, PDColor.Track);
        AddStripe(DataGridRow.IsSelectedProperty, true, PDColor.Track);
        style.Setters.Add(new Setter(Control.TemplateProperty, template));
        return style;

        void AddStripe(DependencyProperty property, object value, string colour)
        {
            var trigger = new Trigger { Property = property, Value = value };
            trigger.Setters.Add(new Setter(Border.BackgroundProperty, new DynamicResourceExtension(colour), stripe.Name));
            template.Triggers.Add(trigger);
        }
    }

    private static Style CellStyle()
    {
        var style = new Style(typeof(DataGridCell));
        style.Setters.Add(new Setter(Control.BackgroundProperty, Brushes.Transparent));
        var selected = new Trigger { Property = DataGridCell.IsSelectedProperty, Value = true };
        selected.Setters.Add(new Setter(Control.ForegroundProperty, new DynamicResourceExtension(PDColor.Ink)));
        style.Triggers.Add(selected);
        return style;
    }
}
