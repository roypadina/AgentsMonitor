using System.IO;
using System.Security;
using System.Windows;
using AgentsMonitor.Platform;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.BasicSettings;

namespace AgentsMonitor.App;

internal static class GeneralPage
{
    public static UIElement Build(AppStore store, Shell shell)
    {
        var poll = new Live<int>(store, () => store.Settings.PollSeconds,
            seconds => new PDPicker<int>("Poll interval", [(30, "30s"), (60, "1m"), (180, "3m"), (300, "5m"), (600, "10m")],
                seconds, value => Save(store, store.Settings with { PollSeconds = value })));
        var startState = SignInStart.Off;
        Live<SignInStart> startup = null!;
        startup = new Live<SignInStart>(store, () => startState, Startup);
        OnActivation(startup, ReadStartup);

        var badge = new Live<ProviderBadgeStyle>(store, () => store.Settings.ProviderBadge, style =>
            new PDPicker<ProviderBadgeStyle>("Provider badge",
                [(ProviderBadgeStyle.IconAndName, "Icon and name"), (ProviderBadgeStyle.Icon, "Icon only"),
                 (ProviderBadgeStyle.Name, "Name only"), (ProviderBadgeStyle.Hidden, "Hidden")], style,
                next => Save(store, store.Settings with { ProviderBadge = next })));
        var colours = new Live<(bool Coloured, bool Hidden)>(store,
            () => (store.Settings.ProviderColors, store.Settings.ProviderBadge == ProviderBadgeStyle.Hidden),
            value => new PDToggle("Color-code by provider", value.Coloured,
                on => Save(store, store.Settings with { ProviderColors = on })) { IsEnabled = !value.Hidden });
        var sample = new Live<(ProviderBadgeStyle Style, bool Coloured)>(store,
            () => (store.Settings.ProviderBadge, store.Settings.ProviderColors),
            value =>
            {
                var style = value.Style == ProviderBadgeStyle.Hidden ? ProviderBadgeStyle.IconAndName : value.Style;
                return new PDBlock(new PDFlow(8, Enum.GetValues<Provider>()
                    .Select(provider => AccountsPage.Badge(provider, style, value.Coloured)).ToArray()));
            });

        return new PDPane(
            new PDGroup("", poll, startup),
            WithCaption(new PDGroup("Accounts", badge, colours, sample),
                "Shown next to every account name here. In the panel, the provider's mark sits before each account's name unless the style is Hidden. Limit bars and the tray marks stay severity-colored — rename an account from the Accounts tab."),
            new PDGroup("Tray", new PDBlock(new PDButton("Tray and Panel Appearance…", () => shell.OpenSettings("Appearance"),
                "Settings › Appearance", small: true) { HorizontalAlignment = HorizontalAlignment.Left })),
            new PDGroup("",
                new Live<bool>(store, () => store.Settings.ToastEnabled, on =>
                    new PDToggle("Toast notifications", on, value => Save(store, store.Settings with { ToastEnabled = value }))),
                new Live<bool>(store, () => store.Settings.SoundEnabled, on =>
                    new PDToggle("Sound", on, value => Save(store, store.Settings with { SoundEnabled = value })))));

        void ReadStartup()
        {
            try { startState = shell.StartWithWindows.State; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or SecurityException)
            {
                if (startup.Content is PDToggle toggle) toggle.Problem = "Couldn't read the startup setting.";
                return;
            }
            if (startup.Content is PDToggle row) row.Problem = "";
            startup.Look();
        }

        PDToggle Startup(SignInStart state)
        {
            PDToggle toggle = null!;
            toggle = new("Start with Windows", state == SignInStart.On, Change,
                state == SignInStart.SwitchedOffInTaskManager ? "Switched off in Task Manager. Turn it on there." : "");
            return toggle;

            void Change(bool on)
            {
                try
                {
                    if (on) shell.StartWithWindows.TurnOn();
                    else shell.StartWithWindows.TurnOff();
                    ReadStartup();
                }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException or SecurityException)
                {
                    toggle.Problem = "Couldn't change the startup setting.";
                }
                toggle.On = startState == SignInStart.On;
            }
        }
    }
}
