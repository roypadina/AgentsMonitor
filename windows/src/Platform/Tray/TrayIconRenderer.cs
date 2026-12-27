using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace AgentsMonitor.Platform;

/// <summary>One account in the tray icon. `Level`: 0 room left, 1 nearly full, 2 full.</summary>
public sealed record TrayMark(int Percent, int Level);

/// <summary>What the tray icon says. `Glyph`: only the gauge, as when there is no number and no mark.</summary>
public sealed record TrayIcon(int? Number, int NumberLevel, Seq<TrayMark> Marks, bool Glyph);

/// <summary>
/// Draws the tray icon for the exact pixels Windows shows it in. Number and marks: the number, and a row with each account's colour under it.
/// Number alone: in its level's colour. Marks alone: filled by percent. More accounts than fit: one row, split by colour in proportion.
/// </summary>
public static class TrayIconRenderer
{
    /// <summary>The caller disposes it, after the tray has got the next one: Windows' NotifyIcon goes on using the handle of the one it has.</summary>
    public static System.Drawing.Icon Draw(TrayIcon icon, int size, TaskbarLook look)
    {
        // Through an ICO file in memory: an Icon read from a stream owns its handle and frees it, one made from a handle does not.
        using var file = new MemoryStream(IcoFile(Picture(icon, size, look)));
        return new System.Drawing.Icon(file, size, size);
    }

    /// <summary>The same drawing for a preview. Transparent: put `look.Behind` under it, and show it unscaled.</summary>
    public static BitmapSource Picture(TrayIcon icon, int size, TaskbarLook look)
    {
        var visual = new DrawingVisual();
        using (var g = visual.RenderOpen())
        {
            var ink = Brush(look.Ink);
            if (icon.Glyph || icon.Number is null && icon.Marks.Count == 0) Gauge(g, size, ink);
            else
            {
                if (icon.Number is { } n)
                {
                    var alone = icon.Marks.Count == 0;
                    var height = alone ? (int)Math.Round(size * 0.76) : size - Row(size) - Gap(size);
                    Number(g, n, size, alone ? (size - height) / 2 : 0, height, alone && icon.NumberLevel > 0 ? Brush(look.Levels[icon.NumberLevel]) : ink);
                }
                foreach (var b in Blocks(icon, size)) g.DrawRectangle(b.Level is { } l ? Brush(look.Levels[l]) : Brush(look.Ink, 0.3), null, new Rect(b.X, b.Y, b.Width, b.Height));
            }
        }
        var picture = new RenderTargetBitmap(size, size, 96, 96, PixelFormats.Pbgra32);
        picture.Render(visual);
        picture.Freeze();
        return picture;
    }

    /// <summary>A coloured rectangle on whole pixels. `Level` null: the empty part of a mark.</summary>
    internal readonly record struct Block(int X, int Y, int Width, int Height, int? Level);

    internal static List<Block> Blocks(TrayIcon icon, int size)
    {
        var marks = icon.Marks;
        var blocks = new List<Block>();
        if (marks.Count == 0) return blocks;
        var gap = Gap(size);
        var (top, height) = icon.Number is null ? (1, size - 2) : (size - Row(size), Row(size));
        var least = Math.Max(2, size / 13);
        var width = Math.Min((size - gap * (marks.Count - 1)) / marks.Count, (int)Math.Round(size / 3.0));
        if (width >= least)
        {
            var x = (size - width * marks.Count - gap * (marks.Count - 1)) / 2;
            foreach (var m in marks)
            {
                var full = icon.Number is not null || m.Level == 2 ? height : Math.Clamp((int)Math.Round(height * m.Percent / 100.0), 1, height);
                if (full < height) blocks.Add(new(x, top, width, height - full, null));
                blocks.Add(new(x, top + height - full, width, full, m.Level));
                x += width + gap;
            }
            return blocks;
        }

        // Every colour that is there stays visible, the largest one gives or takes what rounding leaves, and the row ends at the icon's edge.
        var parts = marks.GroupBy(m => m.Level).OrderByDescending(p => p.Key).Select(p => (Level: p.Key, Count: p.Count())).ToArray();
        var room = size - gap * (parts.Length - 1);
        var widths = parts.Select(p => Math.Max(least, (int)Math.Round((double)room * p.Count / marks.Count))).ToArray();
        widths[Array.IndexOf(widths, widths.Max())] += room - widths.Sum();
        for (int i = 0, x = 0; i < parts.Length; x += widths[i] + gap, i++) blocks.Add(new(x, top, widths[i], height, parts[i].Level));
        return blocks;
    }

    private static int Gap(int size) => Math.Max(1, (int)Math.Round(size / 20.0));
    private static int Row(int size) => (int)Math.Round(size * 0.25);

    /// <summary>The widths of the digits in whole pixels, so that their upright edges are sharp; squeezed when they need more than the icon has.</summary>
    internal static int[] DigitWidths(double[] natural, int gap, int size)
    {
        var room = size - gap * (natural.Length - 1);
        var squeeze = Math.Min(1, room / natural.Sum());
        var widths = natural.Select(w => Math.Max(1, (int)Math.Round(w * squeeze))).ToArray();
        return widths.Sum() <= room ? widths : [.. natural.Select(w => Math.Max(1, (int)(w * squeeze)))];
    }

    private static readonly Typeface Digits = new(new FontFamily("Segoe UI Variable Small, Segoe UI"), FontStyles.Normal, FontWeights.Bold, FontStretches.Normal);

    private static void Number(DrawingContext g, int number, int size, int top, int height, Brush brush)
    {
        // Each digit by itself, stretched to whole pixels: drawn as one text, most edges fall between two pixels and blur.
        var digits = Math.Clamp(number, 0, 999).ToString(CultureInfo.InvariantCulture).Select(c =>
            new FormattedText(c.ToString(), CultureInfo.InvariantCulture, FlowDirection.LeftToRight, Digits, 100, brush, 1).BuildGeometry(new Point())).ToArray();
        var gap = Math.Max(1, (int)Math.Round(height * 0.08));
        var widths = DigitWidths([.. digits.Select(d => d.Bounds.Width * height / d.Bounds.Height)], gap, size);
        var x = (size - widths.Sum() - gap * (widths.Length - 1)) / 2;
        for (var i = 0; i < digits.Length; x += widths[i] + gap, i++)
        {
            var from = digits[i].Bounds;
            var (sx, sy) = (widths[i] / from.Width, height / from.Height);
            g.PushTransform(new MatrixTransform(sx, 0, 0, sy, x - from.X * sx, top - from.Y * sy));
            g.DrawGeometry(brush, null, digits[i]);
            g.Pop();
        }
    }

    private static void Gauge(DrawingContext g, int size, Brush brush)
    {
        var line = Math.Max(1.5, size / 9.0);
        var pen = new Pen(brush, line) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
        var r = (size - line) / 2 - 0.5;
        var part = r * Math.Sqrt(0.5);  // three quarters of a circle, open at the bottom
        var middle = new Point(size / 2.0, (size + r - part) / 2);
        var arc = new StreamGeometry();
        using (var c = arc.Open())
        {
            c.BeginFigure(new Point(middle.X - part, middle.Y + part), isFilled: false, isClosed: false);
            c.ArcTo(new Point(middle.X + part, middle.Y + part), new Size(r, r), 0, isLargeArc: true, SweepDirection.Clockwise, isStroked: true, isSmoothJoin: false);
        }
        g.DrawGeometry(null, pen, arc);
        g.DrawLine(pen, middle, new Point(middle.X + r * 0.4, middle.Y - r * 0.4));
    }

    private static SolidColorBrush Brush(uint rgb, double opacity = 1) => new(Color.FromRgb((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb)) { Opacity = opacity };

    /// <summary>One 32-bit picture with alpha, upside down as the format wants it, and a mask for the places that show no alpha.</summary>
    private static byte[] IcoFile(BitmapSource picture)
    {
        int size = picture.PixelWidth, stride = size * 4, maskStride = (size + 31) / 32 * 4;
        var pixels = new byte[stride * size];
        new FormatConvertedBitmap(picture, PixelFormats.Bgra32, null, 0).CopyPixels(pixels, stride, 0);
        var mask = new byte[maskStride * size];
        for (var y = 0; y < size; y++)
            for (var x = 0; x < size; x++)
                if (pixels[y * stride + x * 4 + 3] == 0) mask[(size - 1 - y) * maskStride + x / 8] |= (byte)(0x80 >> x % 8);

        using var file = new MemoryStream();
        using var w = new BinaryWriter(file);
        // ICONDIR and one ICONDIRENTRY
        w.Write((short)0); w.Write((short)1); w.Write((short)1);
        w.Write((byte)size); w.Write((byte)size); w.Write((short)0); w.Write((short)1); w.Write((short)32);
        w.Write(40 + pixels.Length + mask.Length); w.Write(22);
        // BITMAPINFOHEADER: the height counts picture and mask
        w.Write(40); w.Write(size); w.Write(size * 2); w.Write((short)1); w.Write((short)32); w.Write(0); w.Write(pixels.Length + mask.Length);
        w.Write(0L); w.Write(0L);
        for (var y = size - 1; y >= 0; y--) w.Write(pixels, y * stride, stride);
        w.Write(mask);
        w.Flush();
        return file.ToArray();
    }
}
