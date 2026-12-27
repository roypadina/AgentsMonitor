namespace AgentsMonitor;

/// <param name="onFault">A channel that failed; the others go on.</param>
public sealed class AlertDelivery(Func<Settings> settings, IAlertChannels channels, NtfySender ntfy, Action<Exception>? onFault = null)
{
    public int Deliver(Seq<Alert> alerts, Account account)
    {
        if (alerts.Count == 0) return 0;

        var current = settings();
        var sent = 0;
        foreach (var alert in alerts)
        {
            var popUp = account.DesktopAlerts && current.ToastEnabled;
            var delivered = account.DesktopAlerts;
            if (account.NtfyEnabled)
            {
                var topic = account.NtfyTopicOverride is { Length: > 0 } custom ? custom : current.NtfyDefaultTopic;
                if (topic.Length != 0)
                {
                    _ = ntfy.Send(alert, current.NtfyServer, topic);
                    delivered = true;
                }
            }
            var shown = popUp && Try(() => channels.PopUp(alert, current.SoundEnabled));
            if (account.DesktopAlerts) Try(() => channels.Notify(alert, banner: !shown));
            if (delivered) sent++;
        }
        return sent;
    }

    private bool Try(Action channel)
    {
        // The alert already counts as announced: a fault here must not take the other channels and alerts with it.
        try { channel(); return true; }
        catch (Exception e) { onFault?.Invoke(e); return false; }
    }
}
