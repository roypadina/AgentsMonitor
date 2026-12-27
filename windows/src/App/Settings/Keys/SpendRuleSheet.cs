using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.KeySettingsControls;

namespace AgentsMonitor.App;

internal static class SpendRuleSheet
{
    internal const double Width = 440;

    public static PDSetupSheet Build(AppStore store, SpendRule rule, bool isNew, Action close)
    {
        var amount = Field("Amount", rule.Threshold.ToString("g6", CultureInfo.InvariantCulture));
        amount.Width = 80;
        var save = new PDButton(isNew ? "Add" : "Save", () => { }, isNew ? "Add this alert (Enter)" : "Save the changes (Enter)", PDButtonKind.Filled).Default();
        var canUseBalance = store.Settings.OpenRouter.ManagementKeyConfigured;
        var scopes = new Live<(SpendRuleKind Kind, SpendScope Scope, Seq<(string Id, string Name)> Keys)>(store,
            () => (rule.Kind, rule.Scope, store.OpenRouterKeys.Select(k => (k.Id, k.DisplayName)).ToSeq()), ScopeLine);
        var window = new PDPicker<SpendWindow>("Window", Enum.GetValues<SpendWindow>().Select(w => (w, w.Label())), rule.Window, w => rule = rule with { Window = w });
        var unit = new ComboBox().Named("Unit");
        unit.Items.Add(new ComboBoxItem { Content = "dollars" });
        unit.Items.Add(new ComboBoxItem { Content = "percent" });
        unit.SelectedIndex = rule.Unit == SpendUnit.Usd ? 0 : 1;
        unit.SelectionChanged += (_, _) => rule = rule with { Unit = unit.SelectedIndex == 0 ? SpendUnit.Usd : SpendUnit.Percent };
        var currency = Text("$", PDFont.Body);
        var threshold = new PDLine(rule.Kind == SpendRuleKind.Spend ? "Over" : "Below", control: H(4, currency, amount, unit), said: true);
        var thresholdLabel = (TextBlock)((PDStack)threshold.Children[0]).Children[0];
        var level = new PDLine("Level", control: H(8,
            Radio("Warning", rule.Level == AlertLevel.Warning, () => rule = rule with { Level = AlertLevel.Warning }),
            Radio("Critical", rule.Level == AlertLevel.Critical, () => rule = rule with { Level = AlertLevel.Critical })));
        var spendHint = Help("Today, this week and this month follow OpenRouter's UTC calendar, as on its dashboard. Last hour and last 24 hours are measured by Agents Monitor from its polls.");
        var managementHint = canUseBalance ? null : Help("Balance alerts need a management key (Settings → OpenRouter).");
        var choices = H(8,
            Radio("Spend", rule.Kind == SpendRuleKind.Spend, () => ChangeKind(SpendRuleKind.Spend)),
            Radio("Cap left", rule.Kind == SpendRuleKind.CapRemaining, () => ChangeKind(SpendRuleKind.CapRemaining)),
            Radio("Balance", rule.Kind == SpendRuleKind.Balance, () => ChangeKind(SpendRuleKind.Balance), canUseBalance));
        save.Click += (_, _) => Save();
        var rows = new PDGroup("", new PDLine("Alert when", control: choices), scopes, window, threshold, level);
        var body = V(14, rows, V(4, managementHint, spendHint));
        amount.TextChanged += (_, _) => Validate();
        Enter(amount, Save);
        Layout();
        return Even(new PDSetupSheet(isNew ? "Add Spend Alert" : "Edit Spend Alert", "", body, [Cancel(close), save]));

        double? Amount() => double.TryParse(amount.Text.Trim().Replace(',', '.'), NumberStyles.Float, CultureInfo.InvariantCulture, out var value)
            && double.IsFinite(value) && value > 0 ? value : null;

        void Validate()
        {
            var valid = Amount() is not null;
            threshold.Problem = valid ? "" : "Enter an amount above 0.";
            save.IsEnabled = valid && (rule.Kind != SpendRuleKind.Balance || canUseBalance);
        }

        void Layout()
        {
            bool spend = rule.Kind == SpendRuleKind.Spend, cap = rule.Kind == SpendRuleKind.CapRemaining;
            scopes.Visibility = rule.Kind == SpendRuleKind.Balance ? Visibility.Collapsed : Visibility.Visible;
            window.Visibility = spendHint.Visibility = spend ? Visibility.Visible : Visibility.Collapsed;
            unit.Visibility = cap ? Visibility.Visible : Visibility.Collapsed;
            currency.Visibility = cap ? Visibility.Collapsed : Visibility.Visible;
            thresholdLabel.Text = spend ? "Over" : "Below";
            Validate();
        }

        void ChangeKind(SpendRuleKind kind)
        {
            rule = rule with
            {
                Kind = kind,
                Scope = kind == SpendRuleKind.CapRemaining && rule.Scope is SpendScope.AllKeys ? new SpendScope.EachKey() : rule.Scope,
            };
            scopes.Look();
            Layout();
        }

        PDLine ScopeLine((SpendRuleKind Kind, SpendScope Scope, Seq<(string Id, string Name)> Keys) data)
        {
            var box = new ComboBox { MaxWidth = 230 }.Named("Keys");
            if (data.Kind == SpendRuleKind.Spend) Add(new SpendScope.AllKeys(), "All keys combined");
            Add(new SpendScope.EachKey(), "Each key");
            if (data.Keys.Count > 0 || data.Scope is SpendScope.Key)
                box.Items.Add(new ComboBoxItem { Content = Hairline(), IsEnabled = false, Focusable = false, MinHeight = 4 });
            foreach (var (id, name) in data.Keys) Add(new SpendScope.Key(id), name);
            if (data.Scope is SpendScope.Key key && data.Keys.All(k => k.Id != key.Id)) Add(key, "Removed key");
            box.SelectionChanged += (_, _) =>
            {
                if (box.SelectedItem is ComboBoxItem { Tag: SpendScope picked }) rule = rule with { Scope = picked };
            };
            return new PDLine("Keys", control: box);

            void Add(SpendScope scope, string name)
            {
                var item = new ComboBoxItem { Content = Said(name, PDFont.Body).Tip(name), Tag = scope }.Named(name);
                box.Items.Add(item);
                if (scope == data.Scope) box.SelectedItem = item;
            }
        }

        async void Save()
        {
            if (!save.IsEnabled || Amount() is not { } value) return;
            save.IsEnabled = false;
            rule = rule with { Threshold = value };
            var all = store.SpendRules;
            store.SpendRules = all.Any(r => r.Id == rule.Id)
                ? all.Select(r => r.Id == rule.Id ? rule : r).ToSeq()
                : all.Append(rule).ToSeq();
            close();  // before the save: one that fails must not leave a dead sheet
            await store.Save();
        }
    }

    private static RadioButton Radio(string title, bool selected, Action change, bool enabled = true)
    {
        var radio = new RadioButton
        {
            Content = Text(title, PDFont.Body), IsChecked = selected, IsEnabled = enabled,
            MinWidth = 0, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center,
        }.Named(title);
        radio.Checked += (_, _) => change();
        // The arrows choose, as in Windows' own groups; Tab only goes there.
        radio.GotKeyboardFocus += (_, _) =>
        {
            if (new[] { Key.Left, Key.Right, Key.Up, Key.Down }.Any(Keyboard.IsKeyDown)) radio.IsChecked = true;
        };
        return radio;
    }
}
