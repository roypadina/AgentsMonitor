namespace AgentsMonitor.Platform;

public enum SignInStart
{
    Off,
    On,
    /// <summary>Our entry is there, but the user switched it off in Task Manager or Windows Settings, and only there it goes on again.</summary>
    SwitchedOffInTaskManager,
}

/// <summary>Starts the app when this user signs in. <paramref name="exe"/>: null is the running program.</summary>
public sealed class StartWithWindows(string? exe = null, ShellKeys? keys = null)
{
    /// <summary>In the program's arguments when Windows started it at sign-in.</summary>
    public const string Argument = "--at-sign-in";

    private readonly ShellKeys keys = keys ?? ShellKeys.Real;
    // Quoted: without quotes Windows would try "C:\Users\First.exe" for "C:\Users\First Last\…".
    private readonly string command = $"\"{exe ?? Environment.ProcessPath}\" {Argument}";

    public SignInStart State
    {
        get
        {
            // An entry for a copy in another folder does not start this one.
            if (!string.Equals(Entry, command, StringComparison.OrdinalIgnoreCase)) return SignInStart.Off;
            using var switches = keys.Root.OpenSubKey(ShellKeys.RunSwitches);
            // Windows documents this nowhere: an odd first byte means switched off.
            return switches?.GetValue(keys.AppName) is byte[] { Length: > 0 } choice && (choice[0] & 1) == 1 ? SignInStart.SwitchedOffInTaskManager : SignInStart.On;
        }
    }

    /// <summary>Leaves the user's switch in Task Manager alone, so look at <see cref="State"/> after it.</summary>
    public void TurnOn()
    {
        using var run = keys.Root.CreateSubKey(ShellKeys.Run);
        run.SetValue(keys.AppName, command);
    }

    public void TurnOff()
    {
        using var run = keys.Root.OpenSubKey(ShellKeys.Run, writable: true);
        run?.DeleteValue(keys.AppName, throwOnMissingValue: false);
    }

    /// <summary>For each start: an entry the user turned on follows the app to its new folder, as on the Mac. Never turns it on.</summary>
    public void FollowMove()
    {
        if (Entry is not null && State == SignInStart.Off) TurnOn();
    }

    private string? Entry
    {
        get
        {
            using var run = keys.Root.OpenSubKey(ShellKeys.Run);
            return run?.GetValue(keys.AppName) as string;
        }
    }
}
