using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class AccountCards
{
    public static FrameworkElement Build(AppStore store, Shell shell, PanelState state, Func<Seq<Account>> accounts) =>
        new Live<(Seq<Guid> Ids, Look Look)>(store,
            () => (Words.Ordered(accounts(), store.States, store.Settings.Look).Select(a => a.Id).ToSeq(), store.Settings.Look),
            s =>
            {
                var cards = s.Ids.Select(id => new AccountCard(store, shell, state, id, s.Look)).ToArray();
                for (var i = 0; i < cards.Length; i++)
                {
                    var at = i;
                    cards[i].Neighbor = direction =>
                    {
                        var next = at + direction;
                        return next >= 0 && next < cards.Length && cards[next].FocusHeader();
                    };
                }
                return V(s.Look.CardGap, cards);
            });

    private sealed class AccountCard : Border
    {
        private readonly Guid id;
        private readonly Look look;
        private readonly AppStore store;
        private readonly Shell shell;
        private readonly PanelState panel;
        private readonly TextBlock? chevron;
        private readonly RotateTransform turn = new();
        private readonly Grid header = new();
        private Button? toggle;
        private Account account;

        public Func<int, bool>? Neighbor { get; set; }
        public bool FocusHeader() => toggle?.Focus() == true;

        public AccountCard(AppStore store, Shell shell, PanelState panel, Guid id, Look look)
        {
            (this.store, this.shell, this.panel, this.id, this.look) = (store, shell, panel, id, look);
            CornerRadius = new CornerRadius(look.CardRadius);
            BorderThickness = new Thickness(1);
            Padding = new Thickness(0, look.CardPadding, 0, look.CardPadding);
            this.Color(BackgroundProperty, PDColor.Surface).Color(BorderBrushProperty, PDColor.Stroke);
            account = store.Accounts.First(a => a.Id == id);

            if (look.Chevron != ChevronMode.None)
            {
                chevron = Icon(PDGlyph.Right, 10, PDColor.SecondaryInk).Margin(0, 3, AccountRows.Inset, 0);
                chevron.FontWeight = FontWeights.Bold;
                chevron.HorizontalAlignment = HorizontalAlignment.Right;
                chevron.VerticalAlignment = VerticalAlignment.Top;
                chevron.RenderTransformOrigin = new Point(0.5, 0.5);
                chevron.RenderTransform = turn;
                chevron.IsHitTestVisible = false;
            }

            header.Children.Add(new Live<HeaderData>(store, ReadHeader, BuildHeader));
            if (chevron is not null) header.Children.Add(chevron);

            var age = new Live<string>(store,
                () => State() is AccountState.Stale stale ? Words.LastKnownNumbers(stale.Snapshot, shell.Clock.GetUtcNow()) : "",
                text => text.Length == 0 ? new Border() : AccountRows.Message(PDGlyph.Clock, PDColor.SecondaryInk, text)
                    .Margin(AccountRows.Inset, 4, AccountRows.Inset));
            var oneLine = new Live<(string Text, Heat Heat)>(store, () =>
                look.ResetPlacement == ResetPlacement.OneLine && State().Numbers is { } numbers
                    ? Words.OneLine(numbers, look, shell.Clock.GetUtcNow()) ?? ("", Heat.Calm)
                    : ("", Heat.Calm),
                line => line.Text.Length == 0 ? new Border() : AccountRows.Caption(line.Text, line.Heat, look)
                    .Margin(AccountRows.Inset + look.NameWidth + 8, 2, AccountRows.Inset));
            var detail = new Live<bool>(store, Open, expanded =>
            {
                UpdateChevron(animate: true);
                return expanded ? AccountRows.Detail(store, shell, panel, id, look) : new Border();
            }, panel);
            var layers = new Grid { Children = { V(0, header, age, oneLine, detail) } };
            if (look.ProviderStripe)
            {
                layers.Children.Add(ProviderBadge.Tinted(new Border
                {
                    Width = 3, CornerRadius = new CornerRadius(1.5), HorizontalAlignment = HorizontalAlignment.Left, IsHitTestVisible = false, Margin = new Thickness(4, 0, 0, 0)
                }, BackgroundProperty, account.Provider));
            }
            Child = layers;
            MouseEnter += (_, _) => UpdateChevron(animate: false);
            MouseLeave += (_, _) => UpdateChevron(animate: false);
            UpdateChevron(animate: false);
            AccountMenu.Attach(this, store, shell, id);
        }

        // Inside the card at the sides, in its padding above and below: the library's ring stands outside and would cross the card's edge.
        private static readonly Style Ring = MakeRing();
        private static Style MakeRing()
        {
            var ring = new FrameworkElementFactory(typeof(System.Windows.Shapes.Rectangle));
            ring.SetValue(MarginProperty, new Thickness(4, -7, 4, -7));
            ring.SetValue(System.Windows.Shapes.Rectangle.RadiusXProperty, 9d);
            ring.SetValue(System.Windows.Shapes.Rectangle.RadiusYProperty, 9d);
            ring.SetValue(System.Windows.Shapes.Shape.StrokeThicknessProperty, 2d);
            ring.SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty, PDColor.Accent);
            return new Style { Setters = { new Setter(Control.TemplateProperty, new ControlTemplate { VisualTree = ring }) } };
        }

        private bool Open() => panel.Expanded.Contains(id);
        private AccountState State() => store.States.GetValueOrDefault(id) ?? new AccountState.Idle();

        private sealed record HeaderData(Account Account, CompactNote? Note, Seq<LimitInfo?> Slots, bool Dim,
            bool SignIn, bool Colored, bool Logo, string? Coverage, string Spoken, Seq<string> Captions);

        private HeaderData ReadHeader()
        {
            account = store.Accounts.FirstOrDefault(a => a.Id == id) ?? account;
            var state = State();
            var now = shell.Clock.GetUtcNow();
            var snapshot = state.Numbers;
            var slots = snapshot is null ? [] : Words.CardSlots(snapshot).ToSeq();
            var captions = slots.Select((limit, i) => limit is null ? "" : Words.ResetCaption(limit, i, look, now)).ToSeq();
            var settings = store.Settings;
            return new(account, Words.CompactNote(account, state), slots, look.DimBlocked && snapshot?.BlockingPercent >= look.BlockedAt,
                Words.OffersSignInAgain(account, state), settings.ProviderColors, look.ProviderLogo && settings.ProviderBadge != ProviderBadgeStyle.Hidden,
                Words.Coverage(account, snapshot), Words.SpokenLabel(account, state, look, now), captions);
        }

        private UIElement BuildHeader(HeaderData data)
        {
            var expanded = Open();
            var account = data.Account;
            var name = Said(account.Name, PDFont.BodyStrong with { Size = 13 }).Tip(account.Name);
            name.MaxWidth = Math.Max(20, look.NameWidth - (data.Logo ? 17 : 0) - (account.IsLocal ? 19 : 0));
            var mark = data.Logo ? ProviderBadge.Glyph(account.Provider, data.Colored).Margin(0, 0, 5) : null;
            var laptop = account.IsLocal ? Icon("\uE770", 12, PDColor.SecondaryInk).Margin(5).Named("Local account") : null;
            var title = H(0, mark, name, laptop);
            var coverage = data.Coverage;
            var identity = new Grid
            {
                VerticalAlignment = VerticalAlignment.Top,
                RowDefinitions = { AccountRows.HeaderLine(), new() { Height = GridLength.Auto } },
                Children = { title }
            }.Margin(0, 0, 8);
            if (coverage is not null)
            {
                var caption = AccountRows.Caption(coverage, Heat.Calm, look).Margin(0, 3);
                Grid.SetRow(caption, 1);
                identity.Children.Add(caption);
            }
            identity.Width = look.NameWidth + 8;

            var signIn = data.SignIn ? new PDButton("Sign in again…", () => shell.SignInAgain(id),
                "Sign in to this account in your browser", PDButtonKind.Tinted, small: true) : null;
            if (signIn is not null) signIn.FontSize = PDFont.Small.Size;
            var numbers = data.Note is { } note
                ? AccountRows.Note(note, compact: true).Tip(note.Tooltip ?? note.Text)
                : (FrameworkElement)Chips(data.Slots, data.Captions, account.Provider == Provider.Claude);

            // One line of words stands level with the name and the button, two lines start at the name.
            if (data.Note is not null && numbers is DockPanel { Children: [.., TextBlock words] })
                words.SizeChanged += (_, _) => identity.VerticalAlignment = words.VerticalAlignment =
                    words.ActualHeight < 2 * words.FontSize ? VerticalAlignment.Center : VerticalAlignment.Top;

            var tail = chevron is null ? 0 : 18;
            var line = Fill(numbers, left: identity, right: signIn is null ? null : new Border { Width = 118 })
                .Margin(AccountRows.Inset, 0, AccountRows.Inset + tail);
            Grid.SetIsSharedSizeScope(line, true);
            var button = new Button { Content = line };
            toggle = button;
            button.SetResourceReference(StyleProperty, "PD.Bare");
            button.FocusVisualStyle = Ring;
            button.Click += (_, _) => panel.Toggle(id, look.ExpandOne);
            button.PreviewKeyDown += (_, e) =>
            {
                if (e.Key == Key.Up && Neighbor?.Invoke(-1) == true || e.Key == Key.Down && Neighbor?.Invoke(1) == true) e.Handled = true;
            };
            AutomationProperties.SetAutomationId(button, "account-" + id);
            UpdateButton(expanded, data.Spoken);
            AccountRows.FollowTheme(button, () => Opacity = data.Dim && !PDLook.HighContrast ? 0.55 : 1);
            if (signIn is null) return button;

            signIn.HorizontalAlignment = HorizontalAlignment.Right;
            signIn.Margin = new Thickness(0, 0, AccountRows.Inset + tail, 0);
            return new Grid { Children = { button, signIn } };
        }

        private Grid Chips(IReadOnlyList<LimitInfo?> slots, Seq<string> captions, bool dash)
        {
            string[] tags = ["5h", "7d", "F"];
            var chips = new Grid { VerticalAlignment = VerticalAlignment.Top };
            for (var slot = 0; slot < slots.Count; slot++)
            {
                if (slot != 0) chips.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(8) });
                chips.ColumnDefinitions.Add(new ColumnDefinition());
                var chip = AccountRows.Chip(slots[slot], tags[slot], captions[slot], dash, look, this);
                Grid.SetColumn(chip, slot * 2);
                chips.Children.Add(chip);
            }
            return chips;
        }

        private void UpdateButton(bool expanded, string? spoken = null)
        {
            if (toggle is not { } button) return;
            button.Named(spoken ?? AutomationProperties.GetName(button), expanded ? "Hides the details" : "Shows the details");
            AutomationProperties.SetItemStatus(button, expanded ? "expanded" : "collapsed");
        }

        private void UpdateChevron(bool animate)
        {
            var expanded = Open();
            if (animate) UpdateButton(expanded);
            if (chevron is null) return;
            chevron.Opacity = look.Chevron == ChevronMode.Always || expanded || IsMouseOver ? 1 : 0;
            var angle = expanded ? 90 : 0;
            if (!animate && IsLoaded) return;
            var previous = turn.Angle;
            turn.Angle = angle;
            turn.BeginAnimation(RotateTransform.AngleProperty, animate && IsLoaded && PDLook.Motion && previous != angle
                ? new DoubleAnimation(previous, angle, TimeSpan.FromSeconds(0.22)) { FillBehavior = FillBehavior.Stop }
                : null);
        }
    }
}

internal sealed class UsageBar : FrameworkElement
{
    private static readonly DependencyProperty ProgressProperty = DependencyProperty.Register(nameof(Progress), typeof(double),
        typeof(UsageBar), new FrameworkPropertyMetadata(1d, FrameworkPropertyMetadataOptions.AffectsRender));

    private readonly int percent;
    private readonly Heat heat;
    private readonly BarColor color;
    private readonly BarStyle style;
    private readonly bool detail;
    private double Progress => (double)GetValue(ProgressProperty);

    public UsageBar(int percent, Heat heat, BarColor color, BarStyle style, double height, bool detail = false, TimeSpan? delay = null)
    {
        (this.percent, this.heat, this.color, this.style, this.detail) = (percent, heat, color, style, detail);
        Height = height;
        VerticalAlignment = VerticalAlignment.Center;
        IsHitTestVisible = false;
        AccountRows.FollowTheme(this, InvalidateVisual);
        if (delay is { } start)
        {
            Loaded += (_, _) =>
            {
                if (!PDLook.Motion) return;
                BeginAnimation(ProgressProperty, AccountRows.Reveal(start, 0.18));
            };
        }
    }

    protected override void OnRender(DrawingContext drawing)
    {
        if (ActualWidth <= 0 || ActualHeight <= 0) return;
        var ink = Brush(PDColor.Ink);
        var fill = FillBrush(ink);
        var width = ActualWidth;
        var height = ActualHeight;
        var amount = Math.Clamp(percent / 100d, 0, 1) * Progress;
        if (style == BarStyle.Segmented)
        {
            var gap = Math.Min(1.5, width / 20);
            var segment = (width - gap * 9) / 10;
            var filled = Json.Rounded(amount * 10);
            for (var i = 0; i < 10; i++)
            {
                var bounds = new Rect(i * (segment + gap), 0, segment, height);
                if (i < filled) drawing.DrawRoundedRectangle(fill, null, bounds, 1, 1);
                else Track(drawing, ink, bounds, 1, outlined: PDLook.HighContrast);
            }
            return;
        }

        var radius = style == BarStyle.Square ? 0 : height / 2;
        var rect = new Rect(0, 0, width, height);
        var outlined = style == BarStyle.Outlined;
        Track(drawing, ink, rect, radius, outlined);
        if (amount <= 0) return;

        var filledWidth = Math.Min(width, detail ? width * amount : Math.Max(height, width * amount));
        drawing.PushClip(new RectangleGeometry(rect, radius, radius));
        drawing.DrawRoundedRectangle(fill, null, new Rect(0, 0, filledWidth, height), radius, radius);
        drawing.Pop();
    }

    private void Track(DrawingContext drawing, Brush ink, Rect bounds, double radius, bool outlined)
    {
        if (!outlined && !PDLook.HighContrast)
        {
            drawing.PushOpacity(detail ? 0.06 : 0.12);
            drawing.DrawRoundedRectangle(ink, null, bounds, radius, radius);
            drawing.Pop();
        }
        if (!outlined && !detail && !PDLook.HighContrast) return;

        var line = Math.Min(detail || PDLook.HighContrast ? 1 : 0.75, Math.Min(bounds.Width, bounds.Height));
        var edge = new Rect(bounds.X + line / 2, bounds.Y + line / 2, bounds.Width - line, bounds.Height - line);
        drawing.PushOpacity(PDLook.HighContrast ? 1 : outlined ? 0.28 : 0.08);
        drawing.DrawRoundedRectangle(null, new Pen(ink, line), edge, radius, radius);
        drawing.Pop();
    }

    private Brush FillBrush(Brush ink)
    {
        if (PDLook.HighContrast) return Brush(PDColor.RoleCircle(PDRole.Ready));
        if (color == BarColor.Gradient)
        {
            var percentUsed = Math.Clamp(percent / 100d, 0, 1);
            var low = (SolidColorBrush)Brush(PDColor.RoleCircle(percentUsed < 0.5 ? PDRole.Ready : PDRole.Turn));
            var high = (SolidColorBrush)Brush(PDColor.RoleCircle(percentUsed < 0.5 ? PDRole.Turn : PDRole.Fix));
            var share = (float)(percentUsed < 0.5 ? percentUsed * 2 : percentUsed * 2 - 1);
            return new SolidColorBrush(low.Color + (high.Color - low.Color) * share);
        }
        return heat switch
        {
            Heat.Blocked => Brush(PDColor.RoleCircle(PDRole.Fix)),
            Heat.Hot => Brush(PDColor.RoleCircle(PDRole.Turn)),
            _ when color == BarColor.Traffic => Brush(PDColor.RoleCircle(PDRole.Ready)),
            _ => Faint(ink)
        };
    }

    private Brush Brush(string resource) => (Brush)FindResource(resource);
    private static Brush Faint(Brush ink)
    {
        var brush = ink.Clone();
        brush.Opacity = 0.55;
        return brush;
    }
}
