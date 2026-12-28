using System.Windows;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class AnthropicPage
{
    public static UIElement Build(AppStore store, Shell shell)
    {
        var intro = V(6,
            KeySettingsControls.Help("Shows the last 30 days of spend for each API key in your Claude Console organization: actual cost from the Admin API's cost report for days that ended more than a day ago, plus an estimate for yesterday and today from token counts at list prices (about 30 minutes behind)."),
            KeySettingsControls.Help("An Admin API key has full admin rights over the organization. Agents Monitor only reads the cost report, token counts and the key names with it. It keeps the key encrypted for your Windows account.")).Margin(4, 0, 4);
        var admin = new Live<bool>(store, () => store.AnthropicSpend is not AnthropicSpendState.Off, connected =>
        {
            if (connected)
            {
                var status = new Live<string>(store, () => FetchWords(LastFetch()),
                    fetched => new PDPill("Connected", PDGlyph.Check, PDRole.Ready)
                        .Named("Connected", fetched).Tip(fetched));
                return V(0, new PDLine("Status", control: H(8, status,
                    new PDButton("Disconnect…", async () =>
                    {
                        if (PDWindow.Ask(Window.GetWindow(status), "Disconnect the Admin API key?",
                            "The key is deleted from this PC, and its spend leaves the app. To see it again, paste the key again.", "Disconnect", danger: true))
                            await store.DisconnectAnthropicAdminKey();
                    }, "Forget the key and its numbers", small: true))));
            }
            var connect = new PDButton("Connect", () => { }, "Check the key and keep it (Enter)", small: true).Default();
            var key = new KeyPassword("Admin API key", "sk-ant-admin…", 240, store.ConnectAnthropicAdminKey, connect, checkingLabel: true);
            var link = BasicSettings.TextLink("Create one in the Claude Console",
                () => shell.OpenAddress(new Uri("https://platform.claude.com/settings/admin-keys")),
                "Open the Claude Console", PDFont.Body);
            return V(0, key.Line, Hairline().Margin(16, 0, 16), new PDBlock(link));
        });
        return new PDPane(intro, new PDGroup("Admin API key", admin));

        DateTimeOffset? LastFetch() => store.AnthropicSpend switch
        {
            AnthropicSpendState.Ok ok => ok.Snapshot.FetchedAt,
            AnthropicSpendState.Failed failed => failed.Last?.FetchedAt,
            _ => null,
        };

        string FetchWords(DateTimeOffset? at) => at is { } fetched
            ? "Last fetched " + Words.ClockTime(fetched, shell.Clock.GetLocalNow())
            : "";
    }
}
