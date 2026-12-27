using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Animation;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class AccountRows
{
    public const double Inset = 12, RowHeight = 26;
    public static RowDefinition HeaderLine() => new()
    {
        Height = GridLength.Auto, MinHeight = 16, SharedSizeGroup = "AccountHeaderLine"
    };

    public static string Ink(Heat heat) => heat switch
    {
        Heat.Hot => PDColor.RoleInk(PDRole.Turn),
        Heat.Blocked => PDColor.RoleInk(PDRole.Fix),
        _ => PDColor.Ink
    };

    /// <summary>A filled warning sign, as the Mac's; the library's is an outline.</summary>
    public const string WarningGlyph = "\uE814";

    public static TextBlock? Warning(Heat heat, Look look, double size) => heat == Heat.Calm || !look.PopoverGlyph
        ? null : Icon(heat == Heat.Hot ? WarningGlyph : "\uE733", size, Ink(heat));

    public static TextBlock Caption(string text, Heat heat, Look look)
    {
        var ink = heat == Heat.Calm || look.CaptionColor == CaptionColor.Plain ? PDColor.SecondaryInk : Ink(heat);
        var font = (heat == Heat.Blocked ? PDFont.SmallStrong : PDFont.Small) with { Size = look.CaptionSize };
        var label = Text(text, font, ink);
        if (ink == PDColor.SecondaryInk && look.CaptionColor == CaptionColor.Tertiary)
            FollowTheme(label, () => label.Opacity = PDLook.HighContrast ? 1 : 0.87);
        return label;
    }

    public static void FollowTheme(FrameworkElement element, Action paint)
    {
        element.Loaded += (_, _) => { PDLook.Changed -= paint; PDLook.Changed += paint; paint(); };
        element.Unloaded += (_, _) => PDLook.Changed -= paint;
        paint();
    }

    public static FrameworkElement Chip(LimitInfo? limit, string tag, string caption, bool dash, Look look, FrameworkElement card)
    {
        var heat = limit is null ? Heat.Calm : Words.HeatFor(limit.Percent, look, limit.Severity);
        var line = new Grid
        {
            VerticalAlignment = VerticalAlignment.Top, ClipToBounds = true,
            RowDefinitions = { HeaderLine(), new() { Height = GridLength.Auto } },
            ColumnDefinitions =
            {
                new() { Width = new GridLength(0) },
                new(),
                new() { Width = GridLength.Auto, SharedSizeGroup = "LimitPercent" },
                new() { Width = GridLength.Auto }
            }
        };
        if (look.BarLabels)
        {
            line.ColumnDefinitions[0].Width = GridLength.Auto;
            line.ColumnDefinitions[0].SharedSizeGroup = "LimitTag";
            line.ColumnDefinitions[0].MinWidth = 19;
            if (limit is not null || dash)
                line.Children.Add(Text(limit?.ShortTag ?? tag, PDFont.Small with { Size = 11 }, PDColor.SecondaryInk).Margin(0, 0, 5));
        }

        var font = PDFont.SmallStrong with { Size = look.PercentSize };
        TextBlock Digits(string value, PDFont style, string ink)
        {
            var text = Text(value, style, ink);
            Typography.SetNumeralAlignment(text, FontNumeralAlignment.Tabular);
            return text;
        }

        var bold = font with { Weight = FontWeights.Bold };
        var glyphSize = Math.Max(8, look.PercentSize - 2);
        // The same width from 0 to 99%; a full limit takes a little of the card's bars, as on the Mac.
        var measure = Digits("88%", bold, PDColor.Ink);
        measure.Visibility = Visibility.Hidden;
        FrameworkElement percent = limit is null
            ? Digits(dash ? "—" : "", font, PDColor.SecondaryInk)
            : H(2, Warning(heat, look, glyphSize), Digits(limit.Percent + "%", heat == Heat.Calm ? font : bold, Ink(heat)));
        percent.HorizontalAlignment = HorizontalAlignment.Right;
        var percentColumn = new Grid { Children = { measure, percent } }.Margin(5);
        Grid.SetColumn(percentColumn, 2);
        line.Children.Add(percentColumn);

        if (limit is null) return line;
        var bar = new UsageBar(limit.Percent, heat, look.BarColor, look.BarStyle, look.BarThickness);
        Grid.SetColumn(bar, 1);
        line.Children.Add(bar);
        if (look.ResetPlacement is ResetPlacement.Hidden or ResetPlacement.OneLine) return line;

        var reset = Caption(caption, heat, look);
        Grid.SetColumn(reset, 1);
        line.Children.Add(reset);
        if (look.ResetPlacement == ResetPlacement.Inline)
        {
            Grid.SetColumn(reset, 3);
            reset.Margin = new Thickness(5, 0, 0, 0);
            return line;
        }
        Grid.SetRow(reset, 1);
        Grid.SetColumnSpan(reset, 2);
        reset.Margin = new Thickness(0, 3, 0, 0);
        if (look.ResetPlacement == ResetPlacement.OnHover)
        {
            void Paint() => reset.Visibility = card.IsMouseOver ? Visibility.Visible : Visibility.Hidden;
            reset.Loaded += (_, _) =>
            {
                card.MouseEnter -= Changed;
                card.MouseLeave -= Changed;
                card.MouseEnter += Changed;
                card.MouseLeave += Changed;
                Paint();
            };
            reset.Unloaded += (_, _) => { card.MouseEnter -= Changed; card.MouseLeave -= Changed; };
            void Changed(object? sender, System.Windows.Input.MouseEventArgs e) => Paint();
            Paint();
        }
        return line;
    }

    public static FrameworkElement Note(CompactNote note, bool compact)
    {
        var glyph = note.Symbol switch
        {
            "clock" => PDGlyph.Clock,
            "person.crop.circle.badge.questionmark" => PDGlyph.Person,
            "lock.slash" => "\uE72E",
            "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90" => PDGlyph.Refresh,
            "key.slash" => "\uE192",
            "hourglass" => "\uEAFC",
            "xmark.octagon" => "\uEA39",
            _ => PDGlyph.Info
        };
        var ink = note.Role switch { NoteRole.Warning => Ink(Heat.Hot), NoteRole.Error => Ink(Heat.Blocked), _ => PDColor.SecondaryInk };
        // Segoe has no "renew, something is wrong" sign: the round arrow with an exclamation mark in it.
        FrameworkElement? sign = glyph == PDGlyph.Refresh ? new Grid
        {
            VerticalAlignment = VerticalAlignment.Center,
            Children =
            {
                Icon(glyph, 12, ink),
                new System.Windows.Shapes.Path { Data = Renew, StrokeThickness = 1.5, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
                    HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }.Color(System.Windows.Shapes.Shape.StrokeProperty, ink)
            }
        } : note.Symbol == "key.slash" ? new Grid
        {
            VerticalAlignment = VerticalAlignment.Center,
            Children =
            {
                Icon(glyph, 12, ink),
                new System.Windows.Shapes.Path { Data = Slash, StrokeThickness = 1.3, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
                    HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }.Color(System.Windows.Shapes.Shape.StrokeProperty, ink)
            }
        } : null;
        return Message(glyph, ink, note.Tooltip ?? note.Text, compact, compact ? PDFont.Small with { Size = 11 } : PDFont.Meta,
            compact ? PDColor.SecondaryInk : PDColor.Ink, sign);
    }

    private static readonly Geometry Slash = Geometry.Parse("M0.7,0.7 L11.3,11.3");
    private static readonly Geometry Renew = Geometry.Parse("M0.75,0.75 V3.5 M0.75,6 V6.05");

    public static FrameworkElement Message(string glyph, string glyphInk, string text, bool compact = false,
        PDFont? font = null, string ink = PDColor.SecondaryInk, FrameworkElement? sign = null) =>
        FirstLine(Fill(Said(text.Replace("/login", "/\u2060login", StringComparison.Ordinal),
                font ?? PDFont.Small, ink, wrap: !compact, lines: compact ? 2 : 0).Named(text),
            left: (sign ?? Icon(glyph, 12, glyphInk)).Margin(0, 0, 5)), !compact);

    // A sign before several lines stands at the first one; a card's two short lines share it.
    private static DockPanel FirstLine(DockPanel message, bool first)
    {
        if (first && message.Children[0] is FrameworkElement sign)
        {
            sign.VerticalAlignment = VerticalAlignment.Top;
            sign.Margin = new Thickness(0, 3, 5, 0);
        }
        else if (!first && message.Children[^1] is FrameworkElement words) words.VerticalAlignment = VerticalAlignment.Top;
        return message;
    }

    public static FrameworkElement Divider() => Hairline().Margin(Inset, 5, Inset, 5);
    public static TextBlock SectionTitle(string title) => Text(title, PDFont.SmallStrong with { Size = 11 }, PDColor.SecondaryInk).Heading(2);

    public static FrameworkElement Detail(AppStore store, Shell shell, PanelState panel, Guid id, Look look)
    {
        var account = store.Accounts.First(a => a.Id == id);
        AccountState State() => store.States.GetValueOrDefault(id) ?? new AccountState.Idle();
        UsageSnapshot? Snapshot() => State().Numbers;
        var provider = account.Provider;
        var email = new Live<string>(store, () => look.DetailEmail && store.AccountEmails.GetValueOrDefault(id) is { } text
                && text != store.Accounts.FirstOrDefault(a => a.Id == id)?.Name ? text : "",
            text => text.Length == 0 ? new Border() : Said(text, PDFont.Small, PDColor.SecondaryInk).Tip(text).Margin(Inset, 0, Inset, 4));
        var stale = new Live<string>(store, () => State() is AccountState.Stale s ? s.Error : "",
            text => text.Length == 0 ? new Border() : Message(WarningGlyph, PDColor.SecondaryInk, text).Margin(Inset, 0, Inset, 4));
        var content = new Live<bool>(store, () => Snapshot() is not null, hasNumbers => hasNumbers
            ? Numbers(store, shell, panel, id, provider, look, Snapshot)
            : new Live<CompactNote>(store, () => Words.CompactNote(store.Accounts.FirstOrDefault(a => a.Id == id) ?? account, State())
                ?? new(null, NoteRole.Quiet, ""), note => note.Text.Length == 0 ? new Border() : Note(note, compact: false).Margin(Inset, 6, Inset, 6)));
        var detail = V(0, Hairline().Margin(Inset, 8, Inset, 4), email, stale, content);
        detail.Loaded += (_, _) =>
        {
            if (!PDLook.Motion) return;
            var slide = new TranslateTransform();
            detail.RenderTransform = slide;
            slide.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(-6, 0, TimeSpan.FromSeconds(0.22)));
            detail.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromSeconds(0.22)));
        };
        return detail;
    }

    private static FrameworkElement Numbers(AppStore store, Shell shell, PanelState panel, Guid id, Provider provider, Look look, Func<UsageSnapshot?> snapshot)
    {
        Seq<UsageSample> Samples() => store.History.GetValueOrDefault(id) ?? [];
        var blocks = V(0);
        if (look.DetailLimits)
            blocks.Children.Add(new Live<Seq<string>>(store, () => snapshot()?.Limits.Select(l => l.Id).ToSeq() ?? [],
                ids => V(0, [.. ids.Select((key, index) => LimitBlock(store, shell, id, key, index, look, snapshot))])));
        if (look.DetailSparklines)
        {
            if (look.DetailLimits) blocks.Children.Add(Divider());
            blocks.Children.Add(HistoryViews.Build(store, shell, panel, look, snapshot, Samples));
        }
        if (provider == Provider.Codex)
            blocks.Children.Add(new Live<string>(store, () => snapshot()?.CreditsLeft ?? "", credits => credits.Length == 0 ? new Border() :
                V(0, Divider(), Row(SectionTitle("Credits left"), Text(credits, PDFont.Small, PDColor.SecondaryInk))).Named("Credits left, " + credits)));
        if (look.DetailExtraUsage && provider == Provider.Claude)
        {
            blocks.Children.Add(Divider());
            blocks.Children.Add(ExtraUsage(store, shell, panel, look, snapshot, Samples));
        }

        blocks.Children.Add(new Live<(Seq<string> Lines, Seq<string> Labels, string? Hint)>(store, () =>
        {
            var resets = snapshot()?.Resets ?? [];
            return (resets.Select(r => Words.LimitResetLine(r, provider)).ToSeq(), resets.Select(r => r.Label).ToSeq(),
                Words.LimitResetHint(resets, provider, shell.Clock.GetUtcNow()));
        }, s =>
        {
            if (s.Lines.Count == 0) return new Border();
            var lines = V(3, SectionTitle("Limit resets"));
            for (var i = 0; i < s.Lines.Count; i++)
                lines.Children.Add(V(1, Text(s.Lines[i], PDFont.Small), Said(s.Labels[i], PDFont.Small, PDColor.SecondaryInk, lines: 2)));
            if (s.Hint is not null) lines.Children.Add(Text(s.Hint, PDFont.Small, PDColor.SecondaryInk, wrap: true));
            return V(0, Divider(), lines.Margin(Inset, 4, Inset, 4));
        }));
        blocks.Children.Add(new Live<Seq<string>>(store, () =>
        {
            if (snapshot() is not { } numbers) return [];
            var notes = provider switch
            {
                Provider.Codex => OpenAI.Notes(numbers, shell.Clock.GetUtcNow()),
                Provider.Gemini => Gemini.Notes,
                _ => []
            };
            return numbers.Notes.Concat(notes).ToSeq();
        }, notes => notes.Count == 0 ? new Border() : V(0, Divider(),
            V(4, [.. notes.Select(n => Said(n, PDFont.Small, PDColor.SecondaryInk, wrap: true))]).Margin(Inset, 4, Inset, 4))));
        return blocks;
    }

    private sealed record LimitWords(LimitInfo? Limit, string Reset, string? Projection, double? Pace);
    private static FrameworkElement LimitBlock(AppStore store, Shell shell, Guid id, string key, int index, Look look, Func<UsageSnapshot?> snapshot)
    {
        var initial = true;
        int? previous = null;
        return new Live<LimitWords>(store, () =>
        {
            if (snapshot()?.Limits.FirstOrDefault(l => l.Id == key) is not { } limit) return new(null, "", null, null);
            var now = shell.Clock.GetUtcNow();
            if (limit.ResetsAt is not { } at)
                return new(limit, limit.Kind is "session" or "five_hour" ? "Starts with your next message" : "Not started", null, null);
            var reset = "resets in " + Words.DayCountdown(at, now);
            if (look.DetailResetDate)
            {
                var local = at.ToLocalTime();
                var culture = CultureInfo.CurrentCulture;
                var date = culture.DateTimeFormat.MonthDayPattern.IndexOf('M') < culture.DateTimeFormat.MonthDayPattern.IndexOf('d') ? "ddd, MMM d" : "ddd, d MMM";
                reset += " · " + local.ToString(date, culture) + " at " + local.ToString("t", culture);
            }
            var full = look.DetailPace ? Burn.ProjectedFull(store.Points(id, limit.Label), limit, now) : null;
            return new(limit, reset, full is { } dateFull ? "full in ~" + Words.DayCountdown(dateFull, now) + " at this pace" : null,
                Pace.Fraction(at, limit.WindowLength, now));
        }, s =>
        {
            if (s.Limit is not { } limit) return new Border();
            var heat = Words.HeatFor(limit.Percent, look, limit.Severity);
            var ink = limit.Percent == 0 ? PDColor.SecondaryInk : Ink(heat);
            var numberFont = PDFont.SmallStrong with { Size = 16, Weight = limit.Percent == 0 ? FontWeights.Medium : FontWeights.Heavy };
            var amount = Percent(limit.Percent, previous, ink, numberFont);
            previous = limit.Percent;
            TextBlock OnNumberBaseline(TextBlock text)
            {
                text.VerticalAlignment = VerticalAlignment.Top;
                return text.Margin(0, numberFont.Family.Baseline * (numberFont.Size - text.FontSize));
            }

            var number = H(1, Warning(heat, look, 12)?.Margin(0, 0, 3), amount,
                OnNumberBaseline(Text("%", PDFont.Small, PDColor.SecondaryInk))).Margin(8);
            var label = Said(limit.Label, PDFont.BodyStrong with { Size = 13 });
            var tag = new Run("  " + limit.ShortTag) { FontSize = PDFont.Small.Size, FontWeight = PDFont.Small.Weight };
            tag.SetResourceReference(TextElement.ForegroundProperty, PDColor.SecondaryInk);
            label.Inlines.Add(tag);
            var title = Fill(OnNumberBaseline(label), right: number);
            var delay = initial ? TimeSpan.FromSeconds(0.06 + index * 0.18) : (TimeSpan?)null;
            initial = false;
            var bar = new UsageBar(limit.Percent, heat, look.BarColor, BarStyle.Rounded, 10, detail: true, delay: delay);
            var track = new Grid { Height = 10, Children = { bar } }.Margin(0, 6, 0, 2);
            TextBlock? paceLabel = null;
            if (s.Pace is { } pace)
            {
                var p = Json.Rounded(pace * 100);
                paceLabel = Text($"pace {p}%", PDFont.Small, PDColor.SecondaryInk)
                    .Tip("Share of the window gone (the tick)").Margin(8);
                AddTick(track, pace, p, delay);
            }
            var reset = Fill(Text(s.Reset, PDFont.Small, PDColor.SecondaryInk), right: paceLabel);
            var full = s.Projection is null ? null : Message(WarningGlyph, Ink(Heat.Hot), s.Projection).Margin(0, 2);
            return V(0, title, track, reset, full).Margin(Inset, 4, Inset, 4);
        });
    }

    private static FrameworkElement Percent(int percent, int? previous, string ink, PDFont font)
    {
        var current = Text(percent.ToString(CultureInfo.InvariantCulture), font, ink);
        Typography.SetNumeralAlignment(current, FontNumeralAlignment.Tabular);
        if (!PDLook.Motion || previous is null || previous == percent) return current;

        var offset = previous < percent ? 16d : -16d;
        var outgoing = Text(previous.Value.ToString(CultureInfo.InvariantCulture), font, ink);
        Typography.SetNumeralAlignment(outgoing, FontNumeralAlignment.Tabular);
        var roll = new Grid { ClipToBounds = true, Children = { outgoing, current } };
        var incomingSlide = new TranslateTransform();
        var outgoingSlide = new TranslateTransform();
        current.RenderTransform = incomingSlide;
        outgoing.RenderTransform = outgoingSlide;
        var duration = TimeSpan.FromSeconds(0.2);
        var leave = new DoubleAnimation(0, -offset, duration);
        leave.Completed += (_, _) => roll.Children.Remove(outgoing);
        incomingSlide.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(offset, 0, duration));
        outgoingSlide.BeginAnimation(TranslateTransform.YProperty, leave);
        return roll;
    }

    public static DoubleAnimationUsingKeyFrames Reveal(TimeSpan delay, double seconds) => new()
    {
        KeyFrames =
        {
            new DiscreteDoubleKeyFrame(0, KeyTime.FromTimeSpan(TimeSpan.Zero)),
            new DiscreteDoubleKeyFrame(0, KeyTime.FromTimeSpan(delay)),
            new EasingDoubleKeyFrame(1, KeyTime.FromTimeSpan(delay + TimeSpan.FromSeconds(seconds)),
                new QuadraticEase { EasingMode = EasingMode.EaseOut })
        }
    };

    private static void AddTick(Grid track, double pace, int percent, TimeSpan? delay)
    {
        var tick = new Border
        {
            Width = 2, Height = 10, CornerRadius = new CornerRadius(1), Opacity = 0.85, HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, -2, 0, -2)
        }.Color(Border.BackgroundProperty, PDColor.Ink);
        var slide = new TranslateTransform();
        tick.RenderTransform = slide;
        var touch = new Border
        {
            Width = 10, Height = 10, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(-4, -2, 0, -2), Background = Brushes.Transparent, RenderTransform = slide
        }.Tip($"Even pace: {percent}% of the window gone");
        track.Children.Add(tick);
        track.Children.Add(touch);
        track.SizeChanged += (_, _) => slide.X = Math.Clamp(track.ActualWidth * pace - 1, 0, Math.Max(0, track.ActualWidth - 2));
        if (delay is { } when)
            tick.Loaded += (_, _) =>
            {
                if (PDLook.Motion)
                    tick.BeginAnimation(UIElement.OpacityProperty, Reveal(when + TimeSpan.FromSeconds(0.18), 0.18));
            };
    }

    private sealed record SpendRead(SpendInfo? Value);

    private static FrameworkElement ExtraUsage(AppStore store, Shell shell, PanelState panel, Look look,
        Func<UsageSnapshot?> snapshot, Func<Seq<UsageSample>> samples)
    {
        SpendInfo? Spend() => snapshot()?.Spend;
        return new Live<bool>(store, () => Spend() is { Enabled: true } p && (p.LimitMinor is not null || p.UsedMinor > 0),
            shown =>
            {
                if (!shown)
                    return new Live<string>(store, () => Words.ExtraUsageStatus(Spend()), text =>
                        Row(SectionTitle("Extra usage"), Text(text, PDFont.Small, PDColor.SecondaryInk)));

                var picker = new Live<bool>(store, () => panel.ExtraMonth, month =>
                    new NeutralSegments<bool>("Extra usage chart", [(false, "Day"), (true, "Month")], month, value => panel.ExtraMonth = value), panel);
                var amount = new Live<SpendRead>(store, () => new(Spend()), data =>
                {
                    if (data.Value is not { } spend) return new Border();
                    var heat = spend.LimitMinor is null ? Heat.Calm : Words.HeatFor(spend.Percent, look, spend.Severity);
                    return H(4, Warning(heat, look, 11), Text(spend.UsedFormatted, PDFont.SmallStrong, Ink(heat)),
                        spend.LimitFormatted is { } limit ? Text($"of {limit} · {spend.Percent}%", PDFont.Small, PDColor.SecondaryInk) : null)
                        .Named(Words.ExtraUsageTotal(spend));
                });
                var monthText = shell.Clock.GetUtcNow().ToLocalTime().ToString("MMM", CultureInfo.CurrentCulture);
                var title = SectionTitle("Extra usage · " + monthText);
                var line = Fill(H(8, title, picker), right: amount);
                line.MinHeight = RowHeight;
                var chart = HistoryViews.Spend(store, shell, panel, samples, Spend);
                var budget = new Live<SpendRead>(store, () => new(Spend()), data =>
                {
                    if (data.Value is not { LimitFormatted: { } limit } spend) return new Border();
                    var heat = Words.HeatFor(spend.Percent, look, spend.Severity);
                    var bar = new UsageBar(spend.Percent, heat, BarColor.Mono, BarStyle.Rounded, 5, detail: true) { Width = 100 };
                    var money = Text($"{spend.UsedFormatted} / {limit} · {spend.Percent}%", PDFont.SmallStrong, Ink(heat));
                    return Row(SectionTitle("Spend"), H(8, bar, Warning(heat, look, 11), money)).Margin(Inset, 0, Inset, 4);
                });
                return V(0, line.Margin(Inset, 0, Inset), chart.Margin(Inset, 2, Inset, 6), budget);
            });
    }

    private static FrameworkElement Row(UIElement title, UIElement right)
    {
        var row = Fill(title, right: right);
        row.MinHeight = RowHeight;
        return row.Margin(Inset, 0, Inset);
    }
}
