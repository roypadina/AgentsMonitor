using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using AgentsMonitor.Platform;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.BasicSettings;

namespace AgentsMonitor.App;

internal static class AlertStylePage
{
    private const string Caption = "Meter shows the % used on a bar, the limit and when it resets. Hairline is a plain card and Island the same card in colour. Capsule is a short card that opens when you point at it; its pin keeps it open. Point at a toast to keep it; click it to close it. OpenRouter alerts and extra usage with no cap have no bar: they show as a Capsule or Hairline. Two or more alerts at once arrive as one group: click a row to open it. Critical rows start open.";

    public static UIElement Build(AppStore store, Shell shell)
    {
        var form = new Live<bool>(store, () => store.Settings.ToastEnabled, on =>
        {
            var warning = Row(AlertCase.Warning, "Warning alerts");
            var critical = Row(AlertCase.Critical, "Critical alerts");
            var grouped = new Live<bool>(store, () => store.Settings.GroupAlwaysExpanded, expanded =>
                new PDPicker<bool>("Alerts in a group", [(false, "Click to expand"), (true, "Always expanded")], expanded,
                    value => Save(store, store.Settings with { GroupAlwaysExpanded = value })));
            var group = new PDGroup("", on ? "" : "Toasts are off. Turn on Toast notifications in Settings › General to use these styles.",
                null, warning, critical, grouped) { IsEnabled = on };
            return on ? WithCaption(group, Caption) : group;
        });
        var restore = new Live<bool>(store,
            () => store.Settings.GroupAlwaysExpanded || Enum.GetValues<AlertCase>().Any(c => Style(store.Settings, c) != PopupStyle.Meter),
            changed => new PDButton("Restore Defaults", () => Save(store, store.Settings with
            {
                AlertStyles = new Dictionary<string, string>(), GroupAlwaysExpanded = false
            }), "Back to the styles the app came with") { IsEnabled = changed, HorizontalAlignment = HorizontalAlignment.Right });
        return new PDPane(form, restore);

        UIElement Row(AlertCase alertCase, string label) =>
            new Live<PopupStyle>(store, () => Style(store.Settings, alertCase), selected =>
            {
                var picker = new PDPicker<PopupStyle>(label, Enum.GetValues<PopupStyle>().Select(s => (s, s.ToString())), selected, style =>
                {
                    if (Style(store.Settings, alertCase) == style) return;
                    var styles = new Dictionary<string, string>(store.Settings.AlertStyles, StringComparer.Ordinal)
                    {
                        [Names.Of(alertCase)] = Names.Of(style)
                    };
                    Save(store, store.Settings with { AlertStyles = styles });
                    shell.Popups.Preview(alertCase, style);
                });
                var box = picker.Box;
                picker.Children.Remove(box);
                var preview = new PDButton("Preview", () =>
                {
                    shell.Popups.Preview(alertCase, Style(store.Settings, alertCase));
                    if (store.Settings.SoundEnabled) AlertSounds.Play(alertCase);
                }, "Show one now, with its sound", small: true);
                AutomationProperties.SetAutomationId(preview, $"{label} preview");
                return new PDLine(label, control: H(8, box, preview), said: true);
            });
    }

    internal static PopupStyle Style(Settings settings, AlertCase alertCase) =>
        Names.Parse<PopupStyle>(settings.AlertStyles.GetValueOrDefault(Names.Of(alertCase))) ?? PopupStyle.Meter;
}
