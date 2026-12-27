using Microsoft.Win32;

namespace AgentsMonitor.Platform.Tests;

/// <summary>A registry key and names of the test's own, never the user's real entries.</summary>
public sealed class MadeUpKeys : IDisposable
{
    private readonly string name = $@"Software\amon-test-{Guid.NewGuid():N}";

    public MadeUpKeys() => Keys = new()
    {
        Root = Registry.CurrentUser.CreateSubKey(name), AppName = "Example", AppId = $"Example.Test{Guid.NewGuid():N}", ClickClass = Guid.NewGuid(), SecondStart = $"amon-test-{Guid.NewGuid():N}",
    };

    public ShellKeys Keys { get; }

    public object? Get(string key, string value)
    {
        using var k = Keys.Root.OpenSubKey(key);
        return k?.GetValue(value);
    }

    public void Set(string key, string value, object data)
    {
        using var k = Keys.Root.CreateSubKey(key);
        k.SetValue(value, data);
    }

    public void Dispose()
    {
        Keys.Root.Dispose();
        Registry.CurrentUser.DeleteSubKeyTree(name, throwOnMissingSubKey: false);
    }
}
