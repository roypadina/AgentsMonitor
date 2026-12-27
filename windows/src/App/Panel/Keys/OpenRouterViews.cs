using System.Windows;
using System.Windows.Controls;
using System.Windows.Shapes;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class OpenRouterViews
{
    private static KeySection.Problem? Problem(OpenRouterState state, DateTimeOffset now) => state switch
    {
        OpenRouterState.Stale stale => new($"{stale.Error} · numbers from {RelativeAge(stale.Snapshot.FetchedAt, now)}", Retry: true),
        OpenRouterState.Failed failed => new(failed.Message, Error: true),
        OpenRouterState.Ok { Snapshot.ManagementError: { } error } => new(error, Error: true),
        _ => null,
    };

    private static string RelativeAge(DateTimeOffset fetchedAt, DateTimeOffset now)
    {
        var age = now - fetchedAt;
        // Rounded as the Mac's formatter: 90 minutes are 2 hours.
        var (amount, unit) = age.TotalDays >= 1 ? (age.TotalDays, "day") : age.TotalHours >= 1 ? (age.TotalHours, "hour") :
            age.TotalMinutes >= 1 ? (age.TotalMinutes, "minute") : (Math.Max(0, age.TotalSeconds), "second");
        return $"{KeyWords.KeyCount((int)Math.Round(amount, MidpointRounding.AwayFromZero), unit)} ago";
    }

    public static Border Section(AppStore store, Shell shell, PanelState state)
    {
        bool Open() => state.OpenSections.Contains(PanelSection.OpenRouter);
        Seq<OpenRouterKeyConfig> Shown() => Open() ? store.MoreKeys : store.PanelKeys;

        var empty = new Live<bool>(store,
            () => store.OpenRouterKeys.Count == 0 && store.OpenRouterState is not OpenRouterState.Idle &&
                Problem(store.OpenRouterState, shell.Clock.GetUtcNow()) is null,
            show => show
                ? H(8, KeyDetails.Note("No keys yet."), new PDButton("Open Settings…",
                    () => shell.OpenSettings("OpenRouter"), "Settings › OpenRouter", small: true)).Margin(KeySection.Inset, 0, KeySection.Inset, 4)
                : new Border { Visibility = Visibility.Collapsed });

        var rows = new Live<Seq<string>>(store, () => Shown().Select(key => key.Id).ToSeq(),
            ids => V(0, ids.Select(id => Row(store, shell, state, id)).ToArray()), state);

        return KeySection.Build(store, state, PanelSection.OpenRouter, "OpenRouter", "OpenRouter keys",
            () => new(AppStore.OpenRouterSummary(store.OpenRouterState, store.MoreKeys.Count,
                    store.Settings.OpenRouter.BalancePlacement != Placement.Hidden),
                Problem: Problem(store.OpenRouterState, shell.Clock.GetUtcNow())), rows,
            () =>
            {
                var configs = store.OpenRouterKeys;
                var visible = store.MoreKeys.Count;
                var more = visible - Shown().Count;
                var showsTotal = (configs.Count > 1 || more > 0) &&
                    (store.OpenRouterSnapshot is not null || store.OpenRouterState is OpenRouterState.Idle);
                string? words = null, spoken = null, partial = null;
                var waiting = false;
                if (showsTotal)
                {
                    var sources = new SpendSources(store.SpendSources.OpenRouter, ProviderData.Off);
                    var total = SpendTotals.Main(store.KeyLines.Where(row => row.Ref.Provider == KeyProvider.OpenRouter).ToSeq(), sources);
                    var label = KeyWords.TotalLabel(configs.Count(key => key.Counted), configs.Count);
                    words = $"{label} {KeyWords.SpendAmounts(total.Today, total.Week, total.Month)}";
                    spoken = $"{label}, {KeyWords.SpendSpoken(total.Today, total.Week, total.Month)}";
                    partial = KeyWords.PartialWords(total);
                    waiting = total.IsWaiting;
                }

                return new(more, words, spoken, waiting, partial,
                    Open() ? "Day, week and month follow OpenRouter's UTC calendar." : null,
                    Open() || visible == 0 ? store.HiddenKeyCount : 0);
            }, () => shell.OpenSettings("API Keys"), empty);
    }

    private sealed record RowData(OpenRouterKeyConfig Config, OpenRouterKeyUsage? Usage, bool Stripe,
        string? Cap, Heat? CapHeat, bool CapGlyph);

    private static UIElement Row(AppStore store, Shell shell, PanelState state, string id)
    {
        RowData? Data()
        {
            var config = store.OpenRouterKeys.FirstOrDefault(key => key.Id == id);
            if (config is null) return null;
            var usage = store.KeyUsage(id);
            var settings = store.Settings;
            var look = settings.Look;
            return new(config, usage, settings.ProviderColors && settings.ProviderBadge != ProviderBadgeStyle.Hidden,
                usage is { CapPercent: not null } ? KeyWords.CapText(usage, shell.Clock.GetUtcNow()) : null,
                usage?.CapPercent is { } percent ? Words.HeatFor(percent, look, usage.CapSeverity) : null,
                look.PopoverGlyph);
        }

        int? shownCap = null;
        return KeyDetails.Card(store, state, id, Data, (value, open, animate, radius) =>
        {
            var usage = value.Usage;
            var config = value.Config;
            var canOpen = usage is { Error: null };
            var name = KeySection.Name(config.DisplayName, PDFont.BodyStrong, 96);
            var masked = KeyWords.MaskedLabel(usage?.Label ?? config.LastLabel, config.DisplayName);
            var tail = masked is null ? null : Said("…" + masked.Split('…')[^1], PDFont.Small, PDColor.SecondaryInk).Tip(masked).Margin(6);
            if (tail is not null) tail.MinWidth = 32;
            // The names keep one width, so that the ends of the keys stand under each other; they give way before the money does.
            var label = new Grid { ColumnDefinitions = { new() { MaxWidth = 96 }, new() { Width = GridLength.Auto } }, Children = { name } };
            if (tail is not null)
            {
                Grid.SetColumn(tail, 1);
                label.Children.Add(tail);
            }
            var amounts = usage?.Error is null
                ? KeySection.Amount(usage is null ? KeyWords.SpendAmounts(0, 0, 0) : KeyWords.Money(usage), waiting: usage is null)
                : null;
            FrameworkElement line = amounts is null ? label : Fill(label, right: amounts.Margin(6));
            var now = shell.Clock.GetUtcNow();
            var detail = usage?.Error is { } error
                ? Fill(Said(error, PDFont.Small, PDColor.SecondaryInk).Tip(error),
                    left: KeySection.ProblemIcon(error: true).Margin(0, 0, 4, 0))
                : value.Cap is { } cap && usage?.CapPercent is { } percent && value.CapHeat is { } heat
                    ? CapLine(percent, heat, cap, value.CapGlyph, shownCap ?? 0) : null;
            shownCap = usage?.CapPercent;
            const double stripeWidth = 3;
            var stripe = value.Stripe ? ProviderBadge.Tinted(new Rectangle { Width = stripeWidth, RadiusX = stripeWidth / 2, RadiusY = stripeWidth / 2 }
                .Margin(0, 0, 6, 0), Shape.FillProperty, Provider.OpenRouter) : null;
            return KeyDetails.CardBody(store, state, id, radius, open && canOpen, animate, canOpen,
                $"{config.DisplayName}, OpenRouter", KeyWords.AccessibilityValue(usage, now),
                Fill(V(3, line, detail), left: stripe).Margin(0, 4, 0, 4),
                () => KeyDetails.OpenRouterDetail(store, config, usage!, animate),
                KeySection.RowMenu(store, new(KeyProvider.OpenRouter, id), config.Placement, config.Counted),
                tip: usage?.Error ?? config.DisplayName,
                opening: async () => await store.LoadOpenRouterActivity(id, shell.Clock.GetUtcNow()));
        });
    }

    private static FrameworkElement CapLine(int percent, Heat heat, string cap, bool glyph, int previous)
    {
        var role = heat == Heat.Blocked ? PDRole.Fix : PDRole.Turn;
        var track = new PDCapsule
        {
            BorderThickness = new Thickness(1), Opacity = PDLook.HighContrast ? 1 : 0.22,
        }.Color(Border.BackgroundProperty, PDColor.Track)
            .Color(Border.BorderBrushProperty, PDColor.ControlEdge);
        var fill = new PDCapsule
        {
            Width = 50 * percent / 100d, HorizontalAlignment = HorizontalAlignment.Left,
            Opacity = heat == Heat.Calm && !PDLook.HighContrast ? 0.55 : 1,
        }.Color(Border.BackgroundProperty, heat == Heat.Calm ? PDColor.Ink : PDColor.RoleCircle(role));
        if (percent != previous)
            fill.Loaded += (_, _) =>
            {
                if (PDLook.Motion) fill.BeginAnimation(FrameworkElement.WidthProperty, KeyDetails.Motion(50 * previous / 100d, fill.Width, 0.18));
            };
        var bar = new Grid { Width = 50, Height = 5, VerticalAlignment = VerticalAlignment.Center, Children = { track, fill } };
        return Fill(KeySection.Amount(cap, color: PDColor.SecondaryInk),
            left: H(4, KeyDetails.Note("cap", wrap: false), bar,
                glyph && heat != Heat.Calm ? Icon(heat == Heat.Blocked ? "\uE733" : AccountRows.WarningGlyph,
                    PDFont.Small.Size, PDColor.RoleInk(role)) : null).Margin(0, 0, 4, 0));
    }
}
