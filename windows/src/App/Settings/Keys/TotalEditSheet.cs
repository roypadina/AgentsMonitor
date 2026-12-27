using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.KeySettingsControls;

namespace AgentsMonitor.App;

internal static class TotalEditSheet
{
    internal const double Width = 440;

    public static PDSetupSheet Build(AppStore store, SpendGroup group, Action close)
    {
        var members = group.Members.ToList();
        var all = ApiKeysPage.All(store).OrderByDescending(k => members.Contains(k.Id)).ToArray();
        var known = all.Select(k => k.Id).ToHashSet();
        var name = Field("Name", group.Name, group.Name);
        var search = Field("Search keys", "", "Search keys");
        var list = List("Keys in custom total");
        list.Padding = new Thickness(0, 0, 12, 0);
        var scroll = new Grid { Children = { list } };
        var empty = Text("", PDFont.Body, PDColor.SecondaryInk).Margin(8);
        empty.HorizontalAlignment = HorizontalAlignment.Center;
        empty.IsHitTestVisible = false;
        scroll.Children.Add(empty);
        var box = Box(scroll, PDColor.Soft, PDRadius.Group, 8, 4, PDLook.HighContrast ? PDColor.Stroke : null);
        box.Height = 262;
        var done = new PDButton("Done", () => { }, "Save the changes (Enter)", PDButtonKind.Filled).Default();
        done.Click += (_, _) => Save();
        var sheet = Even(new PDSetupSheet("Edit Custom Total", Count(), V(14, name, search, box), [Cancel(close), done]));
        var caption = (TextBlock)((PDStack)((Border)sheet.Children[0]).Child).Children[1];
        var missing = new Live<SpendSources>(store, () => store.SpendSources, source =>
        {
            foreach (ListBoxItem item in list.Items)
                if (item.Tag is KeyRef id && !known.Contains(id) && item.Content is DockPanel row
                    && row.Children[^1] is PDStack words && words.Children[0] is TextBlock why)
                {
                    why.Text = Missing(source[id.Provider]);
                    item.Named($"{why.Text}, {ApiKeysPage.ProviderName(id.Provider)}");
                }
            return new Border { Visibility = Visibility.Collapsed };
        });
        ((PDStack)((Border)sheet.Children[^1]).Child).Children.Add(missing);
        search.TextChanged += (_, _) => Filter();
        Filter();
        return sheet;

        string Count() => KeyWords.KeyCount(members.Count) + " in it";

        static string Missing(ProviderData state) => state switch
        {
            ProviderData.Off => "Provider not connected",
            ProviderData.NotLoaded => "Key not read yet",
            _ => "Key no longer available",
        };

        void Filter()
        {
            var query = search.Text.Trim(' ');
            var matching = KeyWords.Listed(all, null, query).Select(row => row.Id).ToHashSet();
            var shown = all.Where(row => matching.Contains(row.Id)
                || ApiKeysPage.ProviderName(row.Id.Provider).Contains(query, StringComparison.CurrentCultureIgnoreCase));
            list.Items.Clear();
            foreach (var id in members.Where(id => !known.Contains(id))) list.Items.Add(MissingRow(id));
            foreach (var row in shown) list.Items.Add(KeyRow(row));
            empty.Text = all.Length == 0 && list.Items.Count == 0 ? "No keys yet." : list.Items.Count == 0 ? "No keys match." : "";
        }

        ListBoxItem MissingRow(KeyRef id)
        {
            string provider = ApiKeysPage.ProviderName(id.Provider);
            var why = Text(Missing(store.SpendSources[id.Provider]), PDFont.Body, PDColor.SecondaryInk);
            ListBoxItem? item = null;
            var remove = new PDButton("Remove", () =>
            {
                members.Remove(id);
                list.Items.Remove(item!);
                if (list.Items.Count == 0) empty.Text = all.Length == 0 ? "No keys yet." : "No keys match.";
                caption.Text = Count();
            }, "Take it out of this total", small: true) { Height = 24 };
            item = Item($"{why.Text}, {provider}", Fill(H(8, why, Text(provider, PDFont.Body, PDColor.SecondaryInk)), right: remove).Margin(5, 0, 5), 28);
            item.Height = 28;
            item.Tag = id;
            item.PreviewKeyDown += (_, e) =>
            {
                if (e.Key != Key.Delete) return;
                e.Handled = true;
                remove.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            };
            return item;
        }

        ListBoxItem KeyRow(ApiKeyRow row)
        {
            var provider = ApiKeysPage.ProviderName(row.Id.Provider);
            var name = $"{row.Name}, {provider}";
            var member = Check(name, members.Contains(row.Id), on =>
            {
                if (on) members.Add(row.Id);
                else members.Remove(row.Id);
                caption.Text = Count();
            }, H(8, Said(row.Name, PDFont.Body).Tip(row.Name),
                Said(row.Tail, PDFont.Body, PDColor.SecondaryInk).Tip(row.Tail)));
            member.MinHeight = 0;
            member.VerticalAlignment = VerticalAlignment.Center;
            var item = Item(name, Across(member, Text(provider, PDFont.Body, PDColor.SecondaryInk)).Margin(5, 0, 5), 28);
            item.Height = 28;
            item.PreviewKeyDown += (_, e) =>
            {
                if (e.Key != Key.Space || member.IsKeyboardFocusWithin) return;
                e.Handled = true;
                member.IsChecked = member.IsChecked != true;
                member.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            };
            return item;
        }

        async void Save()
        {
            if (!done.IsEnabled) return;
            done.IsEnabled = false;
            var words = name.Text;
            close();  // before the save: one that fails must not leave a dead sheet
            await Task.WhenAll(store.RenameSpendGroup(group.Id, words), store.SetSpendGroupMembers(group.Id, members));
        }
    }
}
