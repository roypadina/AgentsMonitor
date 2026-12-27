using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class AnthropicSpendViews
{
    private static AnthropicSpendSnapshot? Snapshot(AppStore store) => store.AnthropicSpend switch
    {
        AnthropicSpendState.Ok ok => ok.Snapshot,
        AnthropicSpendState.Failed failed => failed.Last,
        _ => null,
    };

    public static Border Section(AppStore store, Shell shell, PanelState state)
    {
        bool Open() => state.OpenSections.Contains(PanelSection.Anthropic);
        Seq<AnthropicKeySpend> Keys() => Snapshot(store)?.Keys ?? [];
        Seq<AnthropicKeySpend> Visible() => Keys().Where(key => store.AnthropicPrefs(key.Id).Placement.ShowsOnMore()).ToSeq();
        Seq<AnthropicKeySpend> Shown() => Open() ? Visible() :
            Visible().Where(key => store.AnthropicPrefs(key.Id).Placement.ShowsInPopover()).ToSeq();

        var empty = new Live<bool>(store, () => Snapshot(store) is { Keys.Count: 0 },
            show => show ? KeyDetails.Note("No API keys in this organization.").Margin(KeySection.Inset, 0, KeySection.Inset)
                : new Border { Visibility = Visibility.Collapsed });

        var rows = new Live<Seq<string>>(store, () => Shown().Select(key => key.Id).ToSeq(),
            ids => V(0, ids.Select(id => Row(store, state, id)).ToArray()), state);

        var wasOpen = Open();
        var chart = new Live<Seq<AnthropicDaySpend>>(store, () =>
        {
            if (!Open() || Snapshot(store) is not { } snapshot) return [];
            return snapshot.Keys.All(key => store.AnthropicPrefs(key.Id).Counted) ? snapshot.Daily :
                SpendTotals.CountedDaily(snapshot.Keys, store.AnthropicKeyPrefs);
        }, days =>
        {
            var animate = !wasOpen;
            wasOpen = days.Count > 0;
            return days.Count > 0
                ? new Border
                {
                    Child = KeyDetails.DailyChart(days.Select(day => new KeyDetails.Day(day.Day, day.TotalUsd, day.EstimatedUsd)).ToArray(),
                        40, "Anthropic API spend per day, last 30 days", KeyWords.AnthropicChartCaption(days), animate, sectionSummary: true),
                }.Margin(KeySection.Inset, 6, KeySection.Inset, 8)
                : new Border { Visibility = Visibility.Collapsed };
        }, state);

        return KeySection.Build(store, state, PanelSection.Anthropic, "Anthropic API", "Anthropic API keys",
            () =>
            {
                var date = Snapshot(store) is { } snapshot ? KeyWords.AsOf(snapshot, shell.Clock.GetUtcNow()) : null;
                return new(store.AnthropicPeriod == AnthropicPeriod.Calendar ? "UTC day · week · month" : "last 30 days",
                    store.AnthropicSpend is AnthropicSpendState.Loading ? "loading…" : date,
                    store.AnthropicSpend is AnthropicSpendState.Failed failed ? new(failed.Message) : null);
            }, rows,
            () =>
            {
                var keys = Keys();
                var visible = Visible().Count;
                var more = visible - Shown().Count;
                var hidden = Open() || visible == 0 ? keys.Count - visible : 0;
                if (Snapshot(store) is null || keys.Count <= 1 && more == 0) return new(more, Hidden: hidden);

                var counted = keys.Where(key => store.AnthropicPrefs(key.Id).Counted).ToArray();
                var label = KeyWords.TotalLabel(counted.Length, keys.Count);
                if (store.AnthropicPeriod != AnthropicPeriod.Calendar)
                    return new(more, $"{label} {OpenRouter.FormatUsd(counted.Sum(key => key.TotalUsd))}", Hidden: hidden);

                var sources = new SpendSources(ProviderData.Off, store.SpendSources.Anthropic);
                var total = SpendTotals.Main(store.KeyLines.Where(row => row.Ref.Provider == KeyProvider.Anthropic).ToSeq(), sources);
                double? today = total.Keys > 0 ? total.Today : null;
                double? week = total.Keys > 0 ? total.Week : null;
                double? month = total.Keys > 0 ? total.Month : null;
                return new(more, $"{label} {KeyWords.SpendAmounts(today, week, month)}",
                    $"{label}, {KeyWords.SpendSpoken(today, week, month)}", Partial: KeyWords.PartialWords(total), Hidden: hidden);
            }, () => shell.OpenSettings("API Keys"), V(0, chart, empty));
    }

    private sealed record RowData(AnthropicKeySpend Key, KeyPrefs Prefs, bool Calendar,
        double? Today, double? Week, double? Month);

    private static UIElement Row(AppStore store, PanelState state, string id)
    {
        RowData? Data()
        {
            var snapshot = Snapshot(store);
            var key = snapshot?.Keys.FirstOrDefault(key => key.Id == id);
            if (key is null) return null;
            var prefs = store.AnthropicPrefs(id);
            if (store.AnthropicPeriod != AnthropicPeriod.Calendar) return new(key, prefs, false, null, null, null);
            var now = snapshot!.FetchedAt;
            return new(key, prefs, true, key.Spend(SpendWindow.UtcDay, now),
                key.Spend(SpendWindow.UtcWeek, now), key.Spend(SpendWindow.UtcMonth, now));
        }

        return KeyDetails.Card(store, state, id, Data, (value, open, animate, radius) =>
        {
            var key = value.Key;
            var (row, spoken) = value.Calendar ? CalendarRow(value) : RollingRow(key);
            row.MinHeight = 22;
            return KeyDetails.CardBody(store, state, id, radius, open, animate, true, spoken, null, row,
                () => KeyDetails.Anthropic(key, animate),
                KeySection.RowMenu(store, new(KeyProvider.Anthropic, id), value.Prefs.Placement, value.Prefs.Counted),
                tip: key.Hint ?? key.Id);
        });
    }

    private static (FrameworkElement Row, string Spoken) RollingRow(AnthropicKeySpend key)
    {
        var color = key.TotalUsd > 0 ? PDColor.Ink : PDColor.SecondaryInk;
        var total = Text(OpenRouter.FormatUsd(key.TotalUsd), PDFont.Meta, color);
        Typography.SetNumeralAlignment(total, FontNumeralAlignment.Tabular);
        total.MinWidth = 70;
        total.TextAlignment = TextAlignment.Right;
        var recent = key.EstimatedUsd > 0
            ? KeySection.Amount($"≈{OpenRouter.FormatUsd(key.EstimatedUsd)} recent", color: PDColor.SecondaryInk)
            : null;
        return (Fill(KeySection.Name(key.Name, PDFont.Meta, double.PositiveInfinity, color), right: H(6, recent, total).Margin(8)),
            $"{key.Name}, {OpenRouter.FormatUsd(key.TotalUsd)} in 30 days, about {OpenRouter.FormatUsd(key.EstimatedUsd)} of it estimated");
    }

    private static (FrameworkElement Row, string Spoken) CalendarRow(RowData value)
    {
        var color = value.Month is null ? PDColor.SecondaryInk : PDColor.Ink;
        var money = KeyWords.SpendAmounts(value.Today, value.Week, value.Month);
        var spoken = value.Month is null ? "no per-day cost this time" : KeyWords.SpendSpoken(value.Today, value.Week, value.Month);
        return (Fill(KeySection.Name(value.Key.Name, PDFont.Meta, 120, color),
            right: KeySection.Amount(money, color: color).Margin(6)), $"{value.Key.Name}, {spoken}");
    }
}
