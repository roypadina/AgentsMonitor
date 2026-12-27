namespace AgentsMonitor.App;

/// <summary>The app's own alerts on the screen: `ToastPanel.swift`. Ask <see cref="Shell.Quiet"/> right before showing one.</summary>
internal sealed class Popups
{
    public Popups(AppStore store, Shell shell) { }

    /// <summary>The pop-up half of <see cref="IAlertChannels"/>.</summary>
    public void PopUp(Alert alert, bool sound) { }

    /// <summary>Settings, Alert Style: a made-up alert in this style, alone and never mixed with real ones.</summary>
    public void Preview(AlertCase what, PopupStyle style) { }

    public void CloseAll() { }
}
