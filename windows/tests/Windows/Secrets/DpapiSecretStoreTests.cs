using System.IO;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using AgentsMonitor.Platform;

namespace AgentsMonitor.Tests.Secrets;

public sealed class DpapiSecretStoreTests : IDisposable
{
    private readonly TestDirs dirs = new();
    public void Dispose() => dirs.Dispose();

    private const string Name = "AgentsMonitor-account-TEST";

    private (AppHome Home, DpapiSecretStore Store, string File, string New) Make()
    {
        Assert.SkipUnless(OperatingSystem.IsWindows(), "DPAPI is Windows only");
        var home = dirs.Home();
        var file = home.File("secrets", Name + ".bin");
        return (home, new(home), file, file + ".new");
    }

    private static byte[] Bytes(string s) => Encoding.UTF8.GetBytes(s);
    private static string Text(byte[] b) => Encoding.UTF8.GetString(b);

#pragma warning disable CA1416  // every test skips itself outside Windows
    private static byte[] Protected(string s) => ProtectedData.Protect(Bytes(s), null, DataProtectionScope.CurrentUser);
#pragma warning restore CA1416

    private static CredentialFault Fault(DpapiSecretStore store) => Assert.Throws<CredentialException>(() => store.Read(Name)).Fault;

    [Fact]
    public void writesReadsReplacesAndDeletes()
    {
        var (home, store, file, fresh) = Make();
        Assert.Equal(CredentialFault.NotFound, Fault(store));
        store.Write(Name, Bytes("qa-fake-one"));
        store.Write(Name, Bytes("qa-fake-two"));
        Assert.Equal("qa-fake-two", Text(new DpapiSecretStore(home).Read(Name)));
        Assert.False(File.Exists(fresh));
        Assert.DoesNotContain("qa-fake", Encoding.Latin1.GetString(File.ReadAllBytes(file)));
        Assert.True(store.Delete(Name));
        Assert.Equal(CredentialFault.NotFound, Fault(store));
        Assert.True(store.Delete(Name));
    }

    [Fact]
    public void theFolderIsForThisUserAndSystemOnly()
    {
        var (home, store, _, _) = Make();
        store.Write(Name, Bytes("x"));
#pragma warning disable CA1416
        var rights = new DirectoryInfo(home.File("secrets")).GetAccessControl();
        Assert.True(rights.AreAccessRulesProtected);
        var who = rights.GetAccessRules(true, true, typeof(SecurityIdentifier)).Cast<FileSystemAccessRule>().Select(r => r.IdentityReference.Value).ToHashSet();
        using var me = WindowsIdentity.GetCurrent();
        Assert.Equal(new HashSet<string> { me.User!.Value, new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null).Value }, who);
#pragma warning restore CA1416
    }

    // The program ends at each step of a save: the old or the new login is always read.

    [Theory]
    [InlineData(0), InlineData(1), InlineData(20)]
    public void crashWhileWritingTheNewFileKeepsTheOld(int bytesWritten)
    {
        var (_, store, _, fresh) = Make();
        store.Write(Name, Bytes("qa-old"));
        File.WriteAllBytes(fresh, Protected("qa-new")[..bytesWritten]);
        Assert.Equal("qa-old", Text(store.Read(Name)));
        store.Write(Name, Bytes("qa-newer"));
        Assert.Equal("qa-newer", Text(store.Read(Name)));
    }

    [Fact]
    public void crashBeforeTheSwapReadsTheNewOne()
    {
        var (_, store, file, fresh) = Make();
        store.Write(Name, Bytes("qa-old"));
        File.WriteAllBytes(fresh, Protected("qa-new"));
        Assert.Equal("qa-new", Text(store.Read(Name)));
        Assert.False(File.Exists(fresh));
        Assert.True(File.Exists(file));
    }

    [Fact]
    public void refusedSwapKeepsTheNewOneAndTheNextWriteDoesNotDestroyIt()
    {
        var (_, store, file, _) = Make();
        store.Write(Name, Bytes("qa-old"));
        using (new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.Read))  // no FileShare.Delete: it cannot be replaced
        {
            store.Write(Name, Bytes("qa-new"));
            Assert.Equal("qa-new", Text(store.Read(Name)));
            var e = Assert.Throws<CredentialException>(() => store.Write(Name, Bytes("qa-third")));
            Assert.Equal(CredentialFault.BadPayload, e.Fault);
            Assert.Equal("qa-new", Text(store.Read(Name)));
        }
        Assert.Equal("qa-new", Text(store.Read(Name)));
    }

    [Fact]
    public void fileThatCannotBeDecryptedIsDeniedAndKept()
    {
        var (home, store, file, _) = Make();
        store.Write(Name, Bytes("qa-old"));
        File.WriteAllBytes(file, Bytes("not a protected blob"));
        Assert.Equal(CredentialFault.Denied, Fault(new DpapiSecretStore(home)));
        Assert.Equal("not a protected blob", File.ReadAllText(file));
    }

    /// <summary>A file that only cannot be opened must not make the older one win: its login may be used up.</summary>
    [Fact]
    public void lockedNewFileIsDeniedNotTheOldLogin()
    {
        var (_, store, _, fresh) = Make();
        store.Write(Name, Bytes("qa-old"));
        File.WriteAllBytes(fresh, Protected("qa-new"));
        using (new FileStream(fresh, FileMode.Open, FileAccess.Read, FileShare.None))
            Assert.Equal(CredentialFault.Denied, Fault(store));
        Assert.Equal("qa-new", Text(store.Read(Name)));
    }
}
