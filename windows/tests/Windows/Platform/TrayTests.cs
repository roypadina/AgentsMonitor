using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using AgentsMonitor.Tests;

namespace AgentsMonitor.Platform.Tests;

public sealed class TrayTests
{
    private static readonly int[] Sizes = [16, 20, 24, 28, 32, 40, 48];
    private static readonly int[] Many = [64, 93, 100, 37, 53, 12, 80, 5, 20, 100, 88, 41];

    private static int Level(int percent) => percent >= 100 ? 2 : percent >= 75 ? 1 : 0;
    private static TrayIcon Icon(int? number, params int[] marks) => new(number, Level(number ?? 0), marks.Select(p => new TrayMark(p, Level(p))).ToSeq(), false);

    /// <summary>0xAARRGGBB, row by row.</summary>
    private static uint[] Pixels(BitmapSource picture)
    {
        var all = new uint[picture.PixelWidth * picture.PixelHeight];
        new FormatConvertedBitmap(picture, PixelFormats.Bgra32, null, 0).CopyPixels(all, picture.PixelWidth * 4, 0);
        return all;
    }

    [Fact]
    public void MarksStayInsideAndApart()
    {
        foreach (var size in Sizes)
            foreach (var number in new int?[] { null, 16 })
                for (var count = 0; count <= 12; count++)
                {
                    var icon = Icon(number, Many[..count]);
                    var blocks = TrayIconRenderer.Blocks(icon, size);
                    Assert.All(blocks, b => Assert.True(b.X >= 0 && b.Y >= 0 && b.Width >= 1 && b.Height >= 1 && b.X + b.Width <= size && b.Y + b.Height <= size));
                    var columns = blocks.Select(b => (b.X, End: b.X + b.Width)).Distinct().Order().ToArray();
                    Assert.All(columns.Zip(columns.Skip(1)), p => Assert.True(p.First.End < p.Second.X));
                    Assert.Equal(icon.Marks.Select(m => m.Level).Distinct().Order(), blocks.Select(b => b.Level).OfType<int>().Distinct().Order());
                }
    }

    [Fact]
    public void ARowThatIsSplitFillsTheIcon()
    {
        foreach (var size in Sizes)
        {
            var row = TrayIconRenderer.Blocks(Icon(16, Many), size);
            Assert.Equal([2, 1, 0], row.Select(b => b.Level!.Value));
            Assert.Equal((0, size), (row[0].X, row[^1].X + row[^1].Width));
            Assert.True(row[2].Width > row[1].Width && row[0].Width >= 2);
        }
    }

    [Fact]
    public void DigitsFit()
    {
        Assert.Equal([5, 7], TrayIconRenderer.DigitWidths([5.2, 7.4], 1, 16));
        Assert.Equal([3, 5, 5], TrayIconRenderer.DigitWidths([5, 8, 8], 1, 16));
        for (var w = 3.0; w < 12; w += 0.1) Assert.True(TrayIconRenderer.DigitWidths([w, w, w], 1, 16).Sum() <= 14);
    }

    [Fact]
    public void ColoursAreSeenOnEveryTaskbar()
    {
        for (uint r = 0; r <= 255; r += 51)
            for (uint g = 0; g <= 255; g += 51)
                for (uint b = 0; b <= 255; b += 51)
                {
                    var look = TaskbarLook.On(r << 16 | g << 8 | b);
                    Assert.All(look.Levels.Append(look.Ink), c => Assert.True(TaskbarLook.Contrast(c, look.Behind) >= 3, $"{c:X6} on {look.Behind:X6}"));
                }
    }

    [Fact]
    public void TheTaskbarsColourComesFromTheRegistry()
    {
        using var made = new MadeUpKeys();
        TaskbarLook Now() => TaskbarLook.FromRegistry(made.Keys);
        Assert.Equal(TaskbarLook.Dark, Now());
        made.Set(ShellKeys.Personalize, "ColorPrevalence", 1);
        Assert.Equal(TaskbarLook.Dark, Now());
        made.Set(ShellKeys.Dwm, "AccentColor", unchecked((int)0xFFD47800));
        Assert.Equal(0x0078D4u, Now().Behind);
        byte[] palette = new byte[32];
        (palette[16], palette[17], palette[18]) = (0x00, 0x67, 0xC0);
        made.Set(ShellKeys.Accent, "AccentPalette", palette);
        Assert.Equal(0x0067C0u, Now().Behind);
        made.Set(ShellKeys.Personalize, "SystemUsesLightTheme", 1);
        Assert.Equal(TaskbarLook.Light, Now());
        made.Set(ShellKeys.Personalize, "SystemUsesLightTheme", 0);
        made.Set(ShellKeys.Personalize, "ColorPrevalence", 0);
        Assert.Equal(TaskbarLook.Dark, Now());
    }

    [Fact]
    public void PictureHasTheRightPixels() => Sta.Run(() =>
    {
        foreach (var look in new[] { TaskbarLook.Dark, TaskbarLook.Light })
            foreach (var size in Sizes)
            {
                // A row under the number: whole pixels in exactly the levels' colours.
                var icon = Icon(16, 10, 80, 100);
                var seen = Pixels(TrayIconRenderer.Picture(icon, size, look));
                Assert.Equal(size * size, seen.Length);
                foreach (var b in TrayIconRenderer.Blocks(icon, size))
                    Assert.Equal(0xFF000000 | look.Levels[b.Level!.Value], seen[b.Y * size + b.X]);
                Assert.Contains(0xFF000000 | look.Ink, seen);

                // Full marks alone leave the first row empty; the gauge leaves the corners empty.
                Assert.All(Pixels(TrayIconRenderer.Picture(Icon(null, 100, 100), size, look))[..size], p => Assert.Equal(0u, p >> 24));
                var gauge = Pixels(TrayIconRenderer.Picture(Icon(null), size, look));
                Assert.All([0, size - 1, size * (size - 1), size * size - 1], at => Assert.Equal(0u, gauge[at] >> 24));
                Assert.Contains(gauge, p => p >> 24 > 200);

                // A number alone tells its level by colour.
                Assert.Contains(0xFF000000 | look.Levels[1], Pixels(TrayIconRenderer.Picture(Icon(77), size, look)));
                Assert.DoesNotContain(0xFF000000 | look.Ink, Pixels(TrayIconRenderer.Picture(Icon(77), size, look)));
            }
    });

    [Fact]
    public void TheIconIsThePicture() => Sta.Run(() =>
    {
        foreach (var size in Sizes)
        {
            var picture = Pixels(TrayIconRenderer.Picture(Icon(16, 10, 80, 100), size, TaskbarLook.Dark));
            using var icon = TrayIconRenderer.Draw(Icon(16, 10, 80, 100), size, TaskbarLook.Dark);
            using var bitmap = icon.ToBitmap();
            Assert.Equal((size, size), (bitmap.Width, bitmap.Height));
            for (var i = 0; i < picture.Length; i++)
            {
                var p = (uint)bitmap.GetPixel(i % size, i / size).ToArgb();
                if (picture[i] >> 24 is 0 or 255) Assert.Equal(picture[i] >> 24 == 0 ? 0 : picture[i], p >> 24 == 0 ? 0 : p);
                else Assert.InRange((int)(p >> 24) - (int)(picture[i] >> 24), -1, 1);
            }
        }
    });

    [Fact]
    public void IconsGiveTheirHandlesBack() => Sta.Run(() =>
    {
        void Draw(int times)
        {
            for (var i = 0; i < times; i++)
            {
                using var icon = TrayIconRenderer.Draw(Icon(i % 100, Many), 20, TaskbarLook.Dark);
                Assert.NotEqual(0, icon.Handle);
            }
        }
        // WPF's own bitmaps hold a handle each until they are collected; an icon must have given its back at once.
        static void Collect() { GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect(); }
        Draw(5);
        Collect();
        uint user = GetGuiResources(-1, 1), gdi = GetGuiResources(-1, 0);
        Draw(1000);
        Collect();
        Assert.InRange(GetGuiResources(-1, 1), 0u, user + 100);  // other tests run beside this one
        Assert.InRange(GetGuiResources(-1, 0), 0u, gdi + 100);
    });

    [DllImport("user32.dll")]
    private static extern uint GetGuiResources(nint process, uint kind);

    [Fact]
    public void MetricsAreASizeAnIconCanHave() => Sta.Run(() =>
    {
        using var metrics = new TrayMetrics();
        Assert.InRange(metrics.Size, 16, 80);
        Assert.Equal(3, metrics.Look.Levels.Count);
    });

    /// <summary>All variants, enlarged and in real size, on each taskbar: for a look by eye.</summary>
    [Fact]
    public void ContactSheet() => Sta.Run(() =>
    {
        TrayIcon[] icons = [Icon(null), Icon(0, Many[..1]), Icon(7, Many[..2]), Icon(16, Many[..3]), Icon(16, Many[..5]), Icon(16, Many[..7]), Icon(16, Many), Icon(99, 99, 100, 100),
            Icon(100, 100, 100), Icon(16), Icon(88), Icon(100), Icon(null, Many[..3]), Icon(null, Many[..7]), Icon(null, Many)];
        int[] sizes = [16, 20, 24, 32, 40, 48];
        TaskbarLook[] looks = [TaskbarLook.Dark, TaskbarLook.Light, TaskbarLook.On(0x0067C0), TaskbarLook.On(0xCA8A00), TaskbarLook.On(0x000000)];
        const int cell = 156, line = 104;
        var visual = new DrawingVisual();
        RenderOptions.SetBitmapScalingMode(visual, BitmapScalingMode.NearestNeighbor);
        using (var g = visual.RenderOpen())
        {
            var y = 0;
            foreach (var look in looks)
                foreach (var size in sizes)
                {
                    g.DrawRectangle(new SolidColorBrush(Color.FromRgb((byte)(look.Behind >> 16), (byte)(look.Behind >> 8), (byte)look.Behind)), null, new Rect(0, y, cell * icons.Length, line - 1));
                    for (var i = 0; i < icons.Length; i++)
                    {
                        var picture = TrayIconRenderer.Picture(icons[i], size, look);
                        var zoom = 96 / size * size;
                        g.DrawImage(picture, new Rect(i * cell + 4, y + 4, zoom, zoom));
                        g.DrawImage(picture, new Rect(i * cell + 104, y + 28, size, size));
                    }
                    y += line;
                }
        }
        var sheet = new RenderTargetBitmap(cell * icons.Length, line * looks.Length * sizes.Length, 96, 96, PixelFormats.Pbgra32);
        sheet.Render(visual);
        var folder = Environment.GetEnvironmentVariable("SCREENS_DIR") is { Length: > 0 } wanted ? wanted : Path.GetTempPath();
        Directory.CreateDirectory(folder);
        var png = new PngBitmapEncoder();
        png.Frames.Add(BitmapFrame.Create(sheet));
        using var file = File.Create(Path.Combine(folder, "tray-icons.png"));
        png.Save(file);
    });
}
