using System.IO;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;

namespace AgentsMonitor.Platform;

/// <summary>
/// The app's own secrets as files in `secrets`, encrypted for this Windows user (DPAPI), in a folder only this user can open. Like the Mac's
/// Keychain items, this does not stop another program of the same user.
/// A new secret is written to `NAME.bin.new`, flushed to the disk, then moved over `NAME.bin`. So at every moment one of the two is whole, and a
/// `.new` that can be decrypted is always the newer one: DPAPI refuses half a file.
/// </summary>
public sealed class DpapiSecretStore(AppHome home) : ISecretStore
{
    private readonly Lock gate = new();
    private bool closed;

    public byte[] Read(string name)
    {
        lock (gate)
        {
            string file = Of(name), fresh = file + ".new";
            if (Decrypted(fresh) is { } newer)
            {
                Swap(fresh, file);
                return newer;
            }
            if (Decrypted(file) is { } secret) return secret;
            throw new CredentialException(File.Exists(file) || File.Exists(fresh) ? CredentialFault.Denied : CredentialFault.NotFound);
        }
    }

    public void Write(string name, ReadOnlySpan<byte> secret)
    {
        lock (gate)
        {
            string file = Of(name), fresh = file + ".new";
            try
            {
                Close();
                // An earlier swap that failed left the only good copy there: writing over it could lose it.
                if (Decrypted(fresh) is not null && !Swap(fresh, file)) throw new CredentialException(CredentialFault.BadPayload);
                var hidden = ProtectedData.Protect(secret.ToArray(), null, DataProtectionScope.CurrentUser);
                using (var f = new FileStream(fresh, FileMode.Create, FileAccess.Write, FileShare.None))
                {
                    f.Write(hidden);
                    f.Flush(true);
                }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or CryptographicException or CredentialException) { throw new CredentialException(CredentialFault.BadPayload); }
            Swap(fresh, file);  // refused: the new one stays beside the old one, and reading takes it
        }
    }

    public bool Delete(string name)
    {
        lock (gate)
        {
            string file = Of(name), fresh = file + ".new";
            try
            {
                File.Delete(file);
                File.Delete(fresh);
            }
            catch (DirectoryNotFoundException) { }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            return !File.Exists(file) && !File.Exists(fresh);
        }
    }

    private string Of(string name) => home.File("secrets", name + ".bin");

    /// <summary>null when it is not there or cannot be decrypted. A file that cannot be opened is Denied: taking the older one instead would use up its login.</summary>
    private static byte[]? Decrypted(string file)
    {
        for (var tries = 1; ; tries++)
        {
            try { return ProtectedData.Unprotect(File.ReadAllBytes(file), null, DataProtectionScope.CurrentUser); }
            catch (Exception e) when (e is CryptographicException or FileNotFoundException or DirectoryNotFoundException) { return null; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                if (tries == 5) throw new CredentialException(CredentialFault.Denied);
                Thread.Sleep(50);  // a virus scanner, usually
            }
        }
    }

    private static bool Swap(string fresh, string file)
    {
        for (var tries = 1; ; tries++)
        {
            try { File.Move(fresh, file, true); return true; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                if (tries == 5) return false;
                Thread.Sleep(50);
            }
        }
    }

    /// <summary>The folder, with rights for this user and the system only, none inherited.</summary>
    private void Close()
    {
        var folder = new DirectoryInfo(home.File("secrets"));
        if (closed && folder.Exists) return;
        var rights = new DirectorySecurity();
        rights.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
        using var user = WindowsIdentity.GetCurrent();
        foreach (var who in new[] { user.User!, new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null) })
            rights.AddAccessRule(new(who, FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
        Directory.CreateDirectory(home.Data);
        if (folder.Exists) folder.SetAccessControl(rights); else folder.Create(rights);
        closed = true;
    }
}
