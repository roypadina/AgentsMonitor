using System.Media;

namespace AgentsMonitor.Platform;

public static class AlertSounds
{
    /// <summary>Windows' own sounds, so the user's sound scheme and volume count. Returns at once.</summary>
    public static void Play(AlertCase what) => (what == AlertCase.Critical ? SystemSounds.Hand : SystemSounds.Exclamation).Play();
}
