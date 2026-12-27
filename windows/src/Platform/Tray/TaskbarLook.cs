using System.Windows;
using System.Windows.Media;

namespace AgentsMonitor.Platform;

/// <summary>The taskbar's colour and what is drawn on it, as 0xRRGGBB. `Levels`: room left, nearly full, full.</summary>
public sealed record TaskbarLook(uint Behind, uint Ink, Seq<uint> Levels)
{
    public static readonly TaskbarLook Dark = On(0x202020), Light = On(0xEEEEEE);
    private const double Enough = 3;  // WCAG, for signs

    /// <summary>What Windows shows now. A contrast theme's taskbar has the theme's window colours.</summary>
    public static TaskbarLook Read(ShellKeys? keys = null) => SystemParameters.HighContrast
        ? On(Rgb(SystemColors.WindowColor), Rgb(SystemColors.WindowTextColor))
        : FromRegistry(keys ?? ShellKeys.Real);

    internal static TaskbarLook FromRegistry(ShellKeys keys)
    {
        using var theme = keys.Root.OpenSubKey(ShellKeys.Personalize);
        if (theme?.GetValue("SystemUsesLightTheme") is 1) return Light;
        // Windows colours the taskbar only in dark mode; the switch may still be stored from before.
        if (theme?.GetValue("ColorPrevalence") is not 1) return Dark;
        // Not documented. Eight colours of red, green, blue, 0: three lighter ones, the accent, three darker ones. The taskbar has a darker one.
        using var accent = keys.Root.OpenSubKey(ShellKeys.Accent);
        if (accent?.GetValue("AccentPalette") is byte[] { Length: >= 20 } p) return On((uint)(p[16] << 16 | p[17] << 8 | p[18]));
        using var dwm = keys.Root.OpenSubKey(ShellKeys.Dwm);
        return dwm?.GetValue("AccentColor") is int c ? On((uint)((c & 0xFF) << 16 | c & 0xFF00 | c >> 16 & 0xFF)) : Dark;
    }

    /// <summary>Colours that can be seen on any taskbar: each moves towards the ink until it has 3:1.</summary>
    public static TaskbarLook On(uint behind, uint? ink = null)
    {
        var words = ink ?? (Contrast(0xFFFFFF, behind) >= Contrast(0x1A1A1A, behind) ? 0xFFFFFFu : 0x1A1A1Au);
        uint[] levels = Contrast(0xFFFFFF, behind) >= Contrast(0x1A1A1A, behind) ? [0x6CCB5F, 0xFCB53B, 0xFF6B5E] : [0x0F7B0F, 0xB35A00, 0xC42B1C];
        return new(behind, words, levels.Select(c =>
        {
            for (var step = 0; step < 10; step++)
                if (Mix(c, words, step / 10.0) is var seen && Contrast(seen, behind) >= Enough) return seen;
            return words;
        }).ToSeq());
    }

    internal static double Contrast(uint a, uint b)
    {
        var (x, y) = (Luminance(a), Luminance(b));
        return (Math.Max(x, y) + 0.05) / (Math.Min(x, y) + 0.05);
    }

    private static double Luminance(uint c)
    {
        double Part(int shift) => (c >> shift & 0xFF) / 255.0 is var v && v <= 0.03928 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
        return 0.2126 * Part(16) + 0.7152 * Part(8) + 0.0722 * Part(0);
    }

    private static uint Mix(uint a, uint b, double share)
    {
        uint Part(int shift) => (uint)Math.Round((a >> shift & 0xFF) * (1 - share) + (b >> shift & 0xFF) * share) << shift;
        return Part(16) | Part(8) | Part(0);
    }

    private static uint Rgb(Color c) => (uint)(c.R << 16 | c.G << 8 | c.B);
}
