using System.Text.Json.Nodes;

namespace AgentsMonitor.Tests.Vectors;

/// <summary>The table of `windows/PORTING.md`, section "Words": the vectors hold the Mac's words.</summary>
internal static class WindowsWords
{
    private static readonly (string Mac, string Windows)[] Table =
    [
        ("Menu Bar and Popover", "Tray and Panel"), ("Menu bar marks", "Tray marks"), ("Mac alerts", "Windows alerts"),
        ("Popover", "Panel"), ("popover", "panel"), ("menu-bar", "tray"), ("menu bar", "tray"), ("on this Mac", "on this PC"),
        ("your login Keychain", "encrypted for your Windows account"), ("in the macOS Keychain", "encrypted for your Windows account"),
        ("Couldn't save the key in the Keychain.", "Couldn't save the key."), ("Couldn't read the Admin key from the Keychain", "Couldn't read the saved Admin key"),
        ("It is deleted from the Keychain", "It is deleted from this PC"), ("in the Keychain", "encrypted for your Windows account"),
        ("Keychain access denied", "Can't open the saved login"), ("in Terminal", "in a terminal"), ("for Terminal", "for a terminal"),
        ("brew install --cask antigravity-cli", "winget install Google.AntigravityCLI"),
        ("Claude Account from Another Mac…", "Claude Account from Another Computer…"), ("(other Mac)", "(other computer)"),
        ("Denied — enable in System Settings > Notifications", "Off — turn on in Windows Settings > System > Notifications"),
        ("Launch at login", "Start with Windows"), ("VoiceOver", "screen reader"),
    ];

    public static string Map(string s) => Table.Aggregate(s, (text, row) => text.Replace(row.Mac, row.Windows, StringComparison.Ordinal));

    /// <summary>Every sentence in an expected value. Texts without a space are stored names ("popover"), never words on a screen.</summary>
    public static void MapSentences(JsonNode? n)
    {
        switch (n)
        {
            case JsonObject o:
                foreach (var (k, v) in o.ToArray())
                    if (Json.Str(v) is { } s) { if (s.Contains(' ')) o[k] = Map(s); }
                    else MapSentences(v);
                break;
            case JsonArray a:
                for (var i = 0; i < a.Count; i++)
                    if (Json.Str(a[i]) is { } s) { if (s.Contains(' ')) a[i] = Map(s); }
                    else MapSentences(a[i]);
                break;
        }
    }

    /// <summary>A whole expected value that is one sentence.</summary>
    public static JsonNode? Mapped(JsonNode? n)
    {
        if (Json.Str(n) is { } s) return Map(s);
        MapSentences(n);
        return n;
    }
}
