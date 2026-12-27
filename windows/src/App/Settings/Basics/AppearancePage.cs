using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using AgentsMonitor.Platform;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.BasicSettings;

namespace AgentsMonitor.App;

internal static class AppearancePage
{
    private static readonly (LimitSource Value, string Words)[] LimitChoices =
    [
        (LimitSource.Higher, "Session or week, higher"),
        (LimitSource.Session, "Session"),
        (LimitSource.Week, "Week"),
        (LimitSource.All, "Highest of all limits")
    ];

    public static UIElement Build(AppStore store, Shell shell)
    {
        var preview = new Live<(Platform.TrayIcon Icon, MarkColor Colour, string Tip, bool Contrast)>(store, () =>
        {
            var look = store.Settings.Look;
            var model = StatusTray.Model(store, shell.Clock.GetUtcNow());
            var tip = TrayModel.Tip(model, look, store.TrayAccounts.Select(a => store.States.GetValueOrDefault(a.Id)).OfType<AccountState>());
            return (StatusTray.Drawing(model, look), look.MarkColor, tip, PDLook.HighContrast);
        }, value =>
        {
            var look = new Look { MarkColor = value.Colour };
            var light = value.Contrast ? TaskbarLook.On(ThemeRgb(PDColor.Window), ThemeRgb(PDColor.Ink)) : TaskbarLook.Light;
            var dark = value.Contrast ? light : TaskbarLook.Dark;
            return new PDLine("Preview", control: H(8,
                Strip(value.Icon, StatusTray.Colours(dark, look), "Dark taskbar", value.Tip),
                Strip(value.Icon, StatusTray.Colours(light, look), "Light taskbar", value.Tip)), said: true);
        });
        OnTheme(preview, preview.Look);
        var numberFor = new Live<(string Selected, Seq<(string Id, string Name)> Accounts)>(store,
            () => (store.Settings.Look.NumberFollows, store.TrayAccounts.Select(a => (Json.Id(a.Id), a.Name)).ToSeq()),
            value => NumberPicker(store, value.Selected, value.Accounts));
        var tray = WithCaption(new PDGroup("Tray",
            preview, numberFor,
            new Live<LimitSource>(store, () => store.Settings.Look.NumberSource, _ =>
                Pick("Number shows", l => l.NumberSource, (l, v) => l with { NumberSource = v }, LimitChoices)),
            new Live<NumberVisible>(store, () => store.Settings.Look.NumberVisible, _ =>
                Pick("Show the number", l => l.NumberVisible, (l, v) => l with { NumberVisible = v },
                    [(NumberVisible.Always, "Always"), (NumberVisible.FromWarn, "Only from the warning level"), (NumberVisible.Never, "Never (marks only)")])),
            new Live<bool>(store, () => store.Settings.MenuBarShowSpend,
                on => new PDToggle("Also show extra usage spent", on, v => Save(store, store.Settings with { MenuBarShowSpend = v })))),
            "Windows gives the tray icon a small square: the number, and under it one coloured mark per account. Choose where each account appears with Show in, in the Accounts tab.");

        var marks = Group("Tray marks", l => (l.MarkScope, l.MarkColor, l.MarkSource), () =>
        [
            Pick("Marks for", l => l.MarkScope, (l, v) => l with { MarkScope = v },
                [(MarkScope.All, "Every account"), (MarkScope.Claude, "Claude accounts only"), (MarkScope.None, "None")]),
            Pick("Colour", l => l.MarkColor, (l, v) => l with { MarkColor = v },
                [(MarkColor.Gradient, "Smooth green to red"), (MarkColor.Steps, "Green, orange, red"), (MarkColor.Mono, "Grey, colour from warning")]),
            Pick("Marks show", l => l.MarkSource, (l, v) => l with { MarkSource = v }, LimitChoices)
        ]);

        var cards = Group("Panel cards", l => (l.PopoverWidth, l.CardGap, l.CardPadding, l.CardRadius, l.NameWidth,
            l.ProviderStripe, l.ProviderLogo, l.Order, l.DimBlocked), () =>
        [
            new PDPair(
                Step("Panel width", l => l.PopoverWidth, (l, v) => l with { PopoverWidth = v }, 420, 560, 10),
                Step("Space between cards", l => l.CardGap, (l, v) => l with { CardGap = v }, 0, 14)),
            new PDPair(
                Step("Card padding", l => l.CardPadding, (l, v) => l with { CardPadding = v }, 2, 14),
                Step("Corner radius", l => l.CardRadius, (l, v) => l with { CardRadius = v }, 0, 16)),
            new PDPair(
                Step("Name column", l => l.NameWidth, (l, v) => l with { NameWidth = v }, 70, 150, 2),
                Switch("Provider stripe", l => l.ProviderStripe, (l, v) => l with { ProviderStripe = v })),
            new PDPair(
                Switch("Provider logo", l => l.ProviderLogo, (l, v) => l with { ProviderLogo = v }),
                Pick("Order", l => l.Order, (l, v) => l with { Order = v },
                    [(CardOrder.Listed, "As listed"), (CardOrder.MostRoom, "Most room first"), (CardOrder.BlockedLast, "Blocked last")])),
            new PDPair(Switch("Dim accounts at the limit", l => l.DimBlocked, (l, v) => l with { DimBlocked = v }),
                new PDLine("") { Visibility = Visibility.Collapsed })
        ]);

        var bars = Group("Bars", l => (l.BarThickness, l.BarStyle, l.BarColor, l.BarLabels, l.PercentSize), () =>
        [
            Step("Thickness", l => l.BarThickness, (l, v) => l with { BarThickness = v }, 2, 10),
            Pick("Style", l => l.BarStyle, (l, v) => l with { BarStyle = v },
                [(BarStyle.Rounded, "Rounded"), (BarStyle.Square, "Square ends"), (BarStyle.Segmented, "10 segments"), (BarStyle.Outlined, "Outlined track")]),
            Pick("Colour", l => l.BarColor, (l, v) => l with { BarColor = v },
                [(BarColor.Mono, "Grey, colour from warning"), (BarColor.Traffic, "Green, orange, red"), (BarColor.Gradient, "Smooth green to red")]),
            Switch("5h, 7d and F labels", l => l.BarLabels, (l, v) => l with { BarLabels = v }),
            Step("Percent size", l => l.PercentSize, (l, v) => l with { PercentSize = v }, 10, 15)
        ]);

        var reset = Group("Reset times", l => (l.ResetPlacement, l.ResetFormat, l.ResetPrefix, l.CaptionSize, l.CaptionColor), () =>
        [
            Pick("Show", l => l.ResetPlacement, (l, v) => l with { ResetPlacement = v },
                [(ResetPlacement.UnderBar, "Under each bar"), (ResetPlacement.Inline, "After the percent"),
                 (ResetPlacement.OneLine, "One line under the card"), (ResetPlacement.OnHover, "Under each bar, on hover"), (ResetPlacement.Hidden, "Only in the details")]),
            Pick("Format", l => l.ResetFormat, (l, v) => l with { ResetFormat = v },
                [(ResetFormat.Smart, "5h as countdown, weeks as day and time"), (ResetFormat.Relative, "Countdown"),
                 (ResetFormat.Clock, "Day and time"), (ResetFormat.Both, "Countdown and time")]),
            Pick("Prefix", l => l.ResetPrefix, (l, v) => l with { ResetPrefix = v },
                [(ResetPrefix.None, "None"), (ResetPrefix.Resets, "\"resets\""), (ResetPrefix.Arrow, "↻")]),
            Step("Text size", l => l.CaptionSize, (l, v) => l with { CaptionSize = v }, 9, 12),
            Pick("Colour", l => l.CaptionColor, (l, v) => l with { CaptionColor = v },
                [(CaptionColor.Tertiary, "Faint, tinted near the limit"), (CaptionColor.Muted, "Grey, tinted near the limit"), (CaptionColor.Plain, "Grey, never tinted")])
        ]);

        var warning = Group("Warning level", l => (l.WarnFrom, l.BlockedAt, l.PopoverGlyph), () =>
        [
            Step("Warning from", l => l.WarnFrom, (l, v) => l with { WarnFrom = v }, 50, 95, 5, "%"),
            Step("At the limit from", l => l.BlockedAt, (l, v) => l with { BlockedAt = v }, 90, 100, unit: "%"),
            Switch("Warning signs in the panel", l => l.PopoverGlyph, (l, v) => l with { PopoverGlyph = v })
        ], "Colours only. When alerts go out is set in Alerts.");

        var details = Group("Card details", l => (l.Chevron, l.ExpandOne, l.DetailEmail, l.DetailLimits,
            l.DetailResetDate, l.DetailPace, l.DetailSparklines, l.DetailExtraUsage), () =>
        [
            new PDPair(
                Pick("Chevron", l => l.Chevron, (l, v) => l with { Chevron = v },
                    [(ChevronMode.Always, "Always"), (ChevronMode.OnHover, "On hover"), (ChevronMode.None, "Hidden (the card still opens)")]),
                Switch("One open card at a time", l => l.ExpandOne, (l, v) => l with { ExpandOne = v })),
            new PDPair(
                Switch("Account email", l => l.DetailEmail, (l, v) => l with { DetailEmail = v }),
                Switch("Each limit with its bar", l => l.DetailLimits, (l, v) => l with { DetailLimits = v })),
            new PDPair(
                Switch("Full reset date", l => l.DetailResetDate, (l, v) => l with { DetailResetDate = v }),
                Switch("\"Full in ~ at this pace\"", l => l.DetailPace, (l, v) => l with { DetailPace = v })),
            new PDPair(
                Switch("History graphs", l => l.DetailSparklines, (l, v) => l with { DetailSparklines = v }),
                Switch("Extra usage", l => l.DetailExtraUsage, (l, v) => l with { DetailExtraUsage = v }))
        ]);

        var defaults = new Look();
        var restore = new Live<bool>(store, () => store.Settings.Look != defaults,
            changed => new PDButton("Restore Defaults", () => Save(store, store.Settings with { Look = defaults }),
                "Bring back the look the app came with") { IsEnabled = changed, HorizontalAlignment = HorizontalAlignment.Left });

        return new PDPane(tray, marks, cards, bars, reset, warning, details, restore);

        UIElement Group<T>(string name, Func<Look, T> snapshot, Func<UIElement[]> rows, string caption = "") where T : notnull =>
            new Live<T>(store, () => snapshot(store.Settings.Look), _ => new PDGroup(name, caption, null, rows()));

        PDPicker<T> Pick<T>(string name, Func<Look, T> get, Func<Look, T, Look> set, (T Value, string Words)[] choices) =>
            new(name, choices, get(store.Settings.Look), v => Change(l => set(l, v)));

        PDToggle Switch(string name, Func<Look, bool> get, Func<Look, bool, Look> set) =>
            new(name, get(store.Settings.Look), v => Change(l => set(l, v)));

        PDStepper Step(string name, Func<Look, int> get, Func<Look, int, Look> set, int min, int max, int step = 1, string unit = " pt")
        {
            var stepper = new PDStepper(name, get(store.Settings.Look), min, max, step,
                v => FormattableString.Invariant($"{v}{unit}"), v => Change(l => set(l, v)));
            var control = (Border)stepper.Children[^1];
            var parts = (PDStack)control.Child;
            var less = (PDButton)parts.Children[0];
            var amount = (TextBlock)parts.Children[1];
            var more = (PDButton)parts.Children[2];
            parts.Children.Clear();
            amount.MinWidth = 0;
            (more.Width, more.Height, less.Width, less.Height) = (24, 18, 24, 18);
            control.Child = H(6, amount, V(0, more, less));
            return stepper;
        }

        void Change(Func<Look, Look> set) => Save(store, store.Settings with { Look = set(store.Settings.Look) });
    }

    private static PDPicker<string> NumberPicker(AppStore store, string selection, Seq<(string Id, string Name)> accounts)
    {
        (string Value, string Words)[] fixedChoices =
        [
            (NumberFollow.MostRoom, "Account with the most room"),
            (NumberFollow.Worst, "Worst account"),
            (NumberFollow.Local, "Local Claude account")
        ];
        var picker = new PDPicker<string>("Number for", fixedChoices.Concat(accounts), selection,
            value => Save(store, store.Settings with { Look = store.Settings.Look with { NumberFollows = value } }));
        if (accounts.Count > 0) picker.Box.Items.Insert(fixedChoices.Length, new Separator());
        foreach (var item in picker.Box.Items.OfType<ComboBoxItem>().Skip(fixedChoices.Length))
        {
            var name = (string)item.Content;
            item.Content = Said(name, PDFont.Body).Tip(name);
            TextSearch.SetText(item, name);
            item.Named(name);
        }
        return picker;
    }

    private static Border Strip(Platform.TrayIcon icon, TaskbarLook look, string label, string tip)
    {
        const int size = 16;
        var picture = new Image { Source = TrayIconRenderer.Picture(icon, size * 2, look), Width = size, Height = size }
            .Named($"{label}. {tip}");
        var strip = Box(picture, PDColor.Window, PDRadius.Field, 16, 4, PDColor.Stroke).Tip(tip);
        strip.Resources[PDColor.Window] = new SolidColorBrush(MediaColor(look.Behind));
        return strip;
    }
}
