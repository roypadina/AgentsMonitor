using System.Windows;
using System.Windows.Controls;

namespace AgentsMonitor.App;

internal static class KeySections
{
    public static UIElement Build(AppStore store, Shell shell, PanelState state)
    {
        bool HasRouter() => store.OpenRouterConfigured;
        bool HasAnthropic() => store.AnthropicSpend is not AnthropicSpendState.Off;
        bool HasTotals() => HasRouter() && HasAnthropic() || store.SpendGroups.Count > 0;
        int Gap() => Math.Max(store.Settings.Look.CardGap, 6);

        return new StackPanel
        {
            Children =
            {
                KeySection.WhenShown(store, HasTotals, () => 0,
                    () => KeySection.Totals(store, state)),
                KeySection.WhenShown(store, HasRouter, () => HasTotals() ? Gap() : 0,
                    () => OpenRouterViews.Section(store, shell, state)),
                KeySection.WhenShown(store, HasAnthropic, () => HasTotals() || HasRouter() ? Gap() : 0,
                    () => AnthropicSpendViews.Section(store, shell, state)),
            },
        };
    }
}
