using Microsoft.Win32;

namespace AgentsMonitor.Platform;

/// <summary>Every name the app uses in the registry and among Windows' shared objects. Tests give a key of their own as `Root` and made-up ids.</summary>
public sealed record ShellKeys
{
    public static readonly ShellKeys Real = new();

    public RegistryKey Root { get; init; } = Registry.CurrentUser;

    /// <summary>What Windows shows as the sender of a notification, and the name of the entry in Task Manager's start-up list.</summary>
    public string AppName { get; init; } = "Agents Monitor";
    /// <summary>Windows files the notifications, and the user's choices about them, under this. Never change it.</summary>
    public string AppId { get; init; } = "RoyPadina.AgentsMonitor";
    /// <summary>The COM class Windows calls when a notification is clicked.</summary>
    public Guid ClickClass { get; init; } = new("2EA04CA0-6010-4E54-A128-2B40E652062F");
    /// <summary>The event a second start sets.</summary>
    public string SecondStart { get; init; } = "AgentsMonitor-started-again";
    /// <summary>The event is heard from the user's other Windows sessions too, SSH among them.</summary>
    public bool AllSessions { get; init; }

    internal const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run";
    internal const string RunSwitches = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    internal const string Personalize = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
    internal const string Accent = @"Software\Microsoft\Windows\CurrentVersion\Explorer\Accent";
    internal const string Dwm = @"Software\Microsoft\Windows\DWM";
    internal string AppEntry => $@"Software\Classes\AppUserModelId\{AppId}";
}
