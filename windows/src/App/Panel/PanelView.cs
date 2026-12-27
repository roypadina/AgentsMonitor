using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal sealed class PanelView : ContentControl
{
    private const double Edge = 14;
    private readonly AppStore store;
    private readonly Shell shell;
    private readonly PanelState state;
    private readonly bool capped;
    private PDButton? backButton, moreButton;

    public PanelView(AppStore store, Shell shell, PanelState state) : this(store, shell, state, capped: true) { }

    internal PanelView(AppStore store, Shell shell, PanelState state, bool capped)
    {
        (this.store, this.shell, this.state, this.capped) = (store, shell, state, capped);
        Focusable = false;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        VerticalContentAlignment = VerticalAlignment.Stretch;
        Width = store.Settings.Look.PopoverWidth;
        if (capped) MaxHeight = SystemParameters.WorkArea.Height - 40;
        UseLayoutRounding = true;
        this.Color(BackgroundProperty, PDColor.Window);
        Content = new Live<PanelPage>(store, () => state.Page, page => page == PanelPage.Main ? MainPage() : MorePage(), state);
        PreviewKeyDown += (_, e) =>
        {
            if (state.Page != PanelPage.More || Keyboard.Modifiers != ModifierKeys.Alt || (e.Key == Key.System ? e.SystemKey : e.Key) != Key.Left) return;
            Go(PanelPage.Main);
            e.Handled = true;
        };
    }

    private void Go(PanelPage page)
    {
        state.Page = page;
        Dispatcher.BeginInvoke(DispatcherPriority.Loaded, () =>
        {
            var button = page == PanelPage.More ? backButton : moreButton;
            if (button?.Focus() != true) MoveFocus(new TraversalRequest(FocusNavigationDirection.First));
        });
    }

    private UIElement MainPage()
    {
        moreButton = null;
        var header = new Live<HeaderWords>(store, ReadHeader, BuildHeader);
        var body = new Live<bool>(store, () => store.Accounts.Count == 0 && !store.ShowsMoreEntry,
            empty => empty ? Empty() : MainCards());
        var banner = state.FirstStart ? new PDBanner("Agents Monitor is in the tray. If you don’t see it, look under Show hidden icons.",
            PDGlyph.Info, PDRole.News).Margin(Edge, 12, Edge) : null;
        return Fill(Scroll(body, 700), top: V(0, header, banner));
    }

    private UIElement MainCards()
    {
        bool HasKeys() => store.OpenRouterConfigured || store.AnthropicSpend is not AnthropicSpendState.Off || store.SpendGroups.Count > 0;
        double SectionGap() => Math.Max(store.Settings.Look.CardGap, 6);
        var accounts = new Live<double>(store, () => HasKeys() && store.PanelAccounts.Count > 0 ? SectionGap() : 0,
            gap => AccountCards.Build(store, shell, state, () => store.PanelAccounts).Margin(0, 0, 0, gap));
        var keys = KeySections.Build(store, shell, state);
        var more = new Live<(int Count, double Top)>(store,
            () => (store.MoreAccounts.Count, store.PanelAccounts.Count > 0 || HasKeys() ? SectionGap() : 0),
            s => s.Count == 0 ? new Border() : MoreEntry(s.Count).Margin(0, s.Top));
        return V(0, accounts, keys, more).Margin(Edge, 12, Edge, 12);
    }

    private UIElement Empty() => new PDEmpty("No accounts yet",
        "Agents Monitor looks for Claude Code and Codex logins on this PC. Add Gemini in Settings › Accounts.",
        "\uE8FA", PDRole.News, new PDButton("Add Account…", () => shell.OpenSettings(), "Open Settings › Accounts", PDButtonKind.Filled).Default());

    private sealed record HeaderWords(string Sentence, Seq<StandingCount> Counts, string Tip, string Status, bool Problem);

    private HeaderWords ReadHeader()
    {
        var look = store.Settings.Look;
        var standing = new Standing(store.Accounts.Where(a => a.Placement != Placement.Hidden)
            .Select(a => store.States.GetValueOrDefault(a.Id)).OfType<AccountState>(), look);
        var states = store.Accounts.Select(a => store.States.GetValueOrDefault(a.Id)).OfType<AccountState>().ToArray();
        var status = Words.Status(store.IsRefreshing, store.LastRefresh, states, shell.Clock.GetUtcNow());
        var problem = !store.IsRefreshing && store.LastRefresh is not null && states.Any(s => s is AccountState.Stale) && !states.Any(s => s is AccountState.Ok);
        return new(standing.Sentence, standing.Counts(look.PopoverWidth < 460).ToSeq(), standing.Tip, status, problem);
    }

    private PDHeader BuildHeader(HeaderWords words)
    {
        var counts = words.Counts.Select(c => new PDCount(Enum.Parse<PDRole>(c.Role, ignoreCase: true), c.Count, c.Words)).ToArray();
        var header = new PDHeader(words.Sentence, counts, words.Status, words.Problem, shell.Refresh,
            words.Problem ? "Try again (Ctrl+R)" : "Refresh (Ctrl+R)", () =>
            [
                new("Settings…", () => shell.OpenSettings(), "Ctrl+Comma"), new("About", shell.About), null,
                new("Report a Bug…", shell.ReportBug), null, new("Quit", shell.Quit, "Ctrl+Q")
            ], words.Tip);
        if (header.Child is DockPanel layout)
        {
            KeyboardNavigation.SetTabNavigation(header, KeyboardNavigationMode.Local);
            if (layout.Children.OfType<PDStack>().SingleOrDefault()?.Children.OfType<Button>().SingleOrDefault() is { } refresh)
            {
                refresh.TabIndex = 0;
                AutomationProperties.SetAutomationId(refresh, "panel-refresh");
            }
            if (layout.Children.OfType<PDButton>().SingleOrDefault() is { } menu)
            {
                menu.TabIndex = 1;
                menu.Named("More: Settings, About, Report a Bug, Quit").Tip("Settings, About, Report a Bug, Quit");
            }
        }
        return header;
    }

    private Border MoreEntry(int count)
    {
        var summary = KeyWords.KeyCount(count, "account");
        var title = H(6, Text("More", PDFont.BodyStrong), Text(summary, PDFont.Small, PDColor.SecondaryInk));
        var button = new PDButton("", () => Go(PanelPage.More), "Show accounts on the More page", PDButtonKind.Plain)
        {
            Content = Fill(title, right: Icon(PDGlyph.Right, 11, PDColor.SecondaryInk)),
            Padding = new Thickness(AccountRows.Inset, 0, AccountRows.Inset, 0),
            MinHeight = AccountRows.RowHeight,
            HorizontalContentAlignment = HorizontalAlignment.Stretch
        }.Named("More, " + summary);
        moreButton = button;
        AutomationProperties.SetAutomationId(button, "panel-more");
        return Box(button, PDColor.Surface, PDRadius.Card, padY: 5, stroke: PDColor.Stroke);
    }

    private UIElement MorePage()
    {
        var back = new PDButton("Back", () => Go(PanelPage.Main), "Back (Alt+Left)", small: true, glyph: "\uE76B")
            .Margin(Edge, 0, 0);
        backButton = back;
        var settings = new PDButton("Settings…", () => shell.OpenSettings("Accounts"), "Choose where each account shows", small: true)
            .Margin(0, 0, Edge);
        var heading = Text("More", PDFont.Title).Heading(1);
        heading.HorizontalAlignment = HorizontalAlignment.Center;
        var top = new Grid { Children = { heading, Fill(new Border(), left: back, right: settings) } };
        var title = Box(top, PDColor.Hero, 0, padY: 11);
        // More starts fresh each time it is entered. Main keeps its open cards and chart choices.
        var moreState = new PanelState();
        var body = new Live<bool>(store, () => store.MoreAccounts.Count == 0, empty => empty
            ? Text("No accounts are placed on the More page.", PDFont.Small, PDColor.SecondaryInk).Margin(Edge, 14, Edge, 14)
            : Scroll(AccountCards.Build(store, shell, moreState, () => store.MoreAccounts).Margin(Edge, 12, Edge, 12), 520));
        return Fill(body, top: title);
    }

    private ScrollViewer Scroll(UIElement content, double maxHeight) => new()
    {
        Content = content,
        MaxHeight = capped ? maxHeight : double.PositiveInfinity,
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
        Focusable = false,
        PanningMode = PanningMode.VerticalOnly
    };
}
