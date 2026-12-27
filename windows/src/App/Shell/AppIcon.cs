using System.IO;
using System.Windows;
using System.Windows.Media.Imaging;

namespace AgentsMonitor.App;

/// <summary>`Assets/AppIcon.ico`, made from the Mac's by `install/make-icon.py`.</summary>
internal static class AppIcon
{
    /// <summary>The largest picture in it. As a window's icon WPF takes the other sizes from the same file.</summary>
    public static BitmapSource Picture()
    {
        using var file = Application.GetResourceStream(new Uri("pack://application:,,,/AgentsMonitor;component/Assets/AppIcon.ico")).Stream;
        var largest = new IconBitmapDecoder(file, BitmapCreateOptions.None, BitmapCacheOption.OnLoad).Frames.MaxBy(f => f.PixelWidth)!;
        largest.Freeze();
        return largest;
    }

    /// <summary>The same file beside the program: Windows' notifications want a path.</summary>
    public static string File => Path.Combine(AppContext.BaseDirectory, "AppIcon.ico");
}
