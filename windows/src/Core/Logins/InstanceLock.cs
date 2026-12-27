namespace AgentsMonitor;

/// <summary>One running copy per data folder, also between a desktop and an SSH session: two would renew the same own login and lose it. Held until disposed or the program ends.</summary>
public sealed class InstanceLock : IDisposable
{
    private readonly FileStream file;
    private InstanceLock(FileStream file) => this.file = file;

    /// <summary>null when another copy runs.</summary>
    public static InstanceLock? TryTake(AppHome home)
    {
        Directory.CreateDirectory(home.Data);
        var path = home.File("running.lock");
        try { return new(new(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None)); }
        catch (IOException) when (File.Exists(path)) { return null; }
    }

    public void Dispose() => file.Dispose();
}
