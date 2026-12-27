using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using AgentsMonitor.Platform;
using PadinaDesign;
using static PadinaDesign.PD;
using static AgentsMonitor.App.BasicSettings;

namespace AgentsMonitor.App;

internal static class AlertsPage
{
    private static readonly ConditionalWeakTable<Shell, SecretWrites> Writes = new();

    public static UIElement Build(AppStore store, Shell shell)
    {
        var switches = new Live<(bool Alerts, bool Warning, bool Critical)>(store,
            () => (store.Settings.AlertsEnabled, store.Settings.WarningAlerts, store.Settings.CriticalAlerts),
            value => new PDGroup("", value.Alerts
                ? "Pick Windows and ntfy alerts per account in the Accounts tab."
                : "Alerts are off: nothing goes out on any channel, for any account. Turn Alerts on to use the Warning and Critical switches.", null,
                new PDToggle("Alerts", value.Alerts, on => Save(store, store.Settings with { AlertsEnabled = on })),
                new PDToggle("Warning alerts", value.Warning, on => Save(store, store.Settings with { WarningAlerts = on })) { IsEnabled = value.Alerts },
                new PDToggle("Critical alerts", value.Critical, on => Save(store, store.Settings with { CriticalAlerts = on })) { IsEnabled = value.Alerts }));

        var thresholds = new PDGroup("Thresholds", new Live<AlertThresholds>(store, () => store.Settings.Thresholds, value =>
            new PDPair(
                Stacked(new PDStepper("Warning", value.Warning, 1, Math.Max(1, value.Critical - 1), 1, Percent,
                    n => Save(store, store.Settings with
                    {
                        Thresholds = store.Settings.Thresholds with { Warning = Math.Min(n, store.Settings.Thresholds.Critical - 1) }
                    }))),
                Stacked(new PDStepper("Critical", value.Critical, Math.Min(100, value.Warning + 1), 100, 1, Percent,
                    n => Save(store, store.Settings with
                    {
                        Thresholds = store.Settings.Thresholds with { Critical = Math.Max(n, store.Settings.Thresholds.Warning + 1) }
                    }))))));

        var extra = new PDGroup("Extra usage",
            "Alerts the moment paid usage starts being consumed, then stays quiet until spending pauses for 30 minutes.", null,
            new Live<bool>(store, () => store.Settings.ExtraUsageAlerts,
                on => new PDToggle("Notify when extra usage starts", on,
                    next => Save(store, store.Settings with { ExtraUsageAlerts = next }))));

        var secrets = new NtfyFields(shell);
        var ntfy = WithCaption(new PDGroup("ntfy",
            new PDField("Server", store.Settings.NtfyServer, value => Save(store, store.Settings with { NtfyServer = value }), width: 240),
            new PDField("Default topic", store.Settings.NtfyDefaultTopic, value => Save(store, store.Settings with { NtfyDefaultTopic = value }),
                hint: "empty = ntfy off", width: 240),
            secrets.Token, secrets.Fallback),
            "Token and fallback URL are stored encrypted for your Windows account. The token is sent only to the server above. The fallback URL (for example a public ntfy.sh topic) is used when the server does not answer or returns an error.");

        PDButton send = null!;
        send = new PDButton("Send Test Alert", SendTest, "One test alert on every channel that is on", small: true);
        var notifications = new PDButton("Windows Settings…", NotificationCentre.OpenSettings,
            "Open Windows Settings › System › Notifications", small: true);
        var status = new ContentControl
        {
            Focusable = false, Content = Status(NotificationState.On),
            MinHeight = send.Height, VerticalContentAlignment = VerticalAlignment.Center,
        };
        var row = new PDLine("Authorization", control: new PDFlow(8, status, notifications, send));
        var pane = new PDPane(switches, thresholds, extra, ntfy, new PDGroup("Notifications", row));
        secrets.FlushWhenClosing(pane, shell);
        OnActivation(pane, () =>
        {
            var state = shell.Notifications.State;
            if (status.Tag is NotificationState previous && previous == state) return;
            status.Tag = state;
            status.Content = Status(state);
            row.Problem = state == NotificationState.Off ? "Off — turn on in Windows Settings > System > Notifications" : "";
        });
        return pane;

        async void SendTest()
        {
            send.IsEnabled = false;
            try
            {
                await secrets.Save();
                var account = new Account
                {
                    Name = "Test",
                    Kind = new AccountKind.Remote(),
                    DesktopAlerts = true,
                    NtfyEnabled = store.Settings.NtfyDefaultTopic.Length > 0
                };
                var alert = new Alert(account.Id, account.Name, "test", "Agents Monitor test alert",
                    "This is a test — desktop, ntfy, and toast sinks are wired correctly.", AlertLevel.Warning);
                shell.Alerts.Deliver([alert], account);
            }
            finally { send.IsEnabled = true; }
        }
    }

    private static string Percent(int percent) => FormattableString.Invariant($"{percent}%");

    private static PDPill Status(NotificationState state) => state switch
    {
        NotificationState.On => new("Authorized", PDGlyph.Check, PDRole.Ready),
        NotificationState.OffByPolicy => new("Off by policy", PDGlyph.Warning, PDRole.Fix),
        _ => new("Off", PDGlyph.Warning, PDRole.Fix)
    };

    private sealed class NtfyFields
    {
        private readonly ISecretStore secrets;
        private readonly SecretWrites writes;
        private bool tokenEdited, fallbackEdited, loading;
        private bool tokenDirty, fallbackDirty;

        public PDSecret Token { get; }
        public PDSecret Fallback { get; }

        public NtfyFields(Shell shell)
        {
            secrets = shell.Backend.Secrets;
            writes = Writes.GetOrCreateValue(shell);
            Token = new("Access token (optional)", _ => { if (!loading) tokenEdited = tokenDirty = true; }, "optional", width: 240);
            Fallback = new("Fallback topic URL (optional)", _ => { if (!loading) fallbackEdited = fallbackDirty = true; }, "https://ntfy.sh/…", width: 240);
            Token.Loaded += Load;
            Token.Unloaded += (_, _) => _ = Save();
            Token.Box.PreviewKeyDown += Submit;
            Fallback.Box.PreviewKeyDown += Submit;
            Token.Box.LostKeyboardFocus += (_, _) => _ = Save();
            Fallback.Box.LostKeyboardFocus += (_, _) => _ = Save();
        }

        private async void Load(object sender, RoutedEventArgs e)
        {
            if (PDLook.Still) return;
            Token.Loaded -= Load;
            var pending = writes.Pending;
            var (token, fallback) = await Task.Run(async () =>
            {
                await pending;
                return (Ntfy.ReadSecret(secrets, Ntfy.Secret.Token), Ntfy.ReadSecret(secrets, Ntfy.Secret.FallbackUrl));
            });
            loading = true;
            if (!tokenEdited) Token.Box.Password = token ?? "";
            if (!fallbackEdited) Fallback.Box.Password = fallback ?? "";
            loading = false;
        }

        private async void Submit(object sender, KeyEventArgs e)
        {
            if (e.Key != Key.Enter) return;
            e.Handled = true;
            await Save();
        }

        public void FlushWhenClosing(FrameworkElement page, Shell shell)
        {
            Window? owner = null;
            void Closing(object? sender, CancelEventArgs e) => shell.WaitFor(Save());
            page.Loaded += (_, _) =>
            {
                if (owner is null && !PDLook.Still && Window.GetWindow(page) is { } window)
                {
                    owner = window;
                    owner.Closing += Closing;
                }
            };
            page.Unloaded += (_, _) =>
            {
                if (owner is not null) owner.Closing -= Closing;
                owner = null;
            };
        }

        public Task Save()
        {
            if (PDLook.Still || !tokenDirty && !fallbackDirty) return writes.Pending;
            var token = tokenDirty ? Token.Box.Password : null;
            var fallback = fallbackDirty ? Fallback.Box.Password : null;
            tokenDirty = fallbackDirty = false;
            return writes.Append(() =>
            {
                if (token is not null) Ntfy.SetSecret(secrets, Ntfy.Secret.Token, token);
                if (fallback is not null) Ntfy.SetSecret(secrets, Ntfy.Secret.FallbackUrl, fallback);
            });
        }
    }

    // Reopening Alerts must read after the previous page has finished saving.
    private sealed class SecretWrites
    {
        public Task Pending { get; private set; } = Task.CompletedTask;

        public Task Append(Action work)
        {
            var before = Pending;
            return Pending = Task.Run(async () =>
            {
                await before;
                work();
            });
        }
    }
}
