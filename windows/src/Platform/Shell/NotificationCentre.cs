using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Windows.Threading;
using Windows.Data.Xml.Dom;
using Windows.UI.Notifications;

namespace AgentsMonitor.Platform;

public enum NotificationState { On, Off, OffByPolicy }

/// <summary>
/// Windows' own notifications. Create it on the window's thread; <see cref="Clicked"/> comes on that thread. A click on an entry in the
/// notification centre reaches a program only through a COM class, so this offers one while the app runs. Nothing starts the app for a click.
/// </summary>
public sealed class NotificationCentre : IDisposable
{
    private readonly ShellKeys keys;
    private readonly Dispatcher window = Dispatcher.CurrentDispatcher;
    // Windows calls a notification's own Activated only while the object lives. One per account and limit, like the entries themselves.
    private readonly Dictionary<(string, string), ToastNotification> shown = [];
    private readonly ConcurrentDictionary<string, bool> clicked = [];
    private readonly uint offered;

    public NotificationCentre(ShellKeys? keys = null)
    {
        this.keys = keys ?? ShellKeys.Real;
        // When this fails only clicks in the notification centre are lost; the notifications still come.
        if (CoRegisterClassObject(this.keys.ClickClass, new ClickFactory(this), LocalServer, MultipleUse, out offered) < 0) offered = 0;
    }

    /// <summary>The user clicked one of our notifications.</summary>
    public event Action? Clicked;

    /// <summary>Tells Windows the app's name and picture. For each start: without it no notification comes. <paramref name="icon"/>: full path of a PNG or ICO file.</summary>
    public void Register(string icon)
    {
        using var key = keys.Root.CreateSubKey(keys.AppEntry);
        key.SetValue("DisplayName", keys.AppName);
        key.SetValue("IconUri", icon);
        key.SetValue("CustomActivator", keys.ClickClass.ToString("B"));
    }

    /// <summary>For uninstall: takes our entries out of the notification centre, then the registration.</summary>
    public void Unregister()
    {
        try { ToastNotificationManager.History.Clear(keys.AppId); }
        catch (Exception) { }  // never showed one, or the service is off: nothing to take out
        keys.Root.DeleteSubKeyTree(keys.AppEntry, throwOnMissingSubKey: false);
    }

    public NotificationState State
    {
        get
        {
            try
            {
                return ToastNotificationManager.CreateToastNotifier(keys.AppId).Setting switch
                {
                    NotificationSetting.Enabled => NotificationState.On,
                    NotificationSetting.DisabledByGroupPolicy => NotificationState.OffByPolicy,
                    _ => NotificationState.Off,
                };
            }
            // "Element not found": Windows does not know the app before its first notification, so nobody switched it off either.
            catch (Exception e) when (e.HResult == unchecked((int)0x80070490)) { return NotificationState.On; }
            catch (Exception) { return NotificationState.Off; }
        }
    }

    /// <summary>
    /// Replaces the older one of the same account and limit. <paramref name="banner"/>: Windows shows it on the screen, with its sound; else it goes
    /// silently into the notification centre. false: Windows took nothing.
    /// </summary>
    public bool Show(Alert alert, bool banner)
    {
        var id = Guid.NewGuid().ToString("N");
        var (tag, group) = Place(alert);
        try
        {
            var toast = new ToastNotification(Content(alert.Title, alert.Body, id)) { Tag = tag, Group = group, SuppressPopup = !banner };
            toast.Activated += (_, _) => Click(id);
            ToastNotificationManager.CreateToastNotifier(keys.AppId).Show(toast);
            shown[(tag, group)] = toast;
            return true;
        }
        catch (Exception) { return false; }  // switched off, or the service is not there: an alert must never end the app
    }

    /// <summary>Windows Settings, System, Notifications.</summary>
    public static void OpenSettings()
    {
        using var p = Process.Start(new ProcessStartInfo("ms-settings:notifications") { UseShellExecute = true });
    }

    public void Dispose()
    {
        if (offered != 0) _ = CoRevokeClassObject(offered);
    }

    /// <summary>Windows takes 64 characters each; a limit's name comes from a server and may be longer.</summary>
    internal static (string Tag, string Group) Place(Alert alert) =>
        (Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(alert.Key)))[..32], alert.AccountId.ToString("N"));

    /// <summary>Names of accounts and limits are other people's text: set as text of a node, never as part of the XML.</summary>
    internal static XmlDocument Content(string title, string body, string id)
    {
        var xml = new XmlDocument();
        xml.LoadXml("<toast><visual><binding template=\"ToastGeneric\"><text/><text/></binding></visual></toast>");
        xml.DocumentElement.SetAttribute("launch", id);
        var texts = xml.GetElementsByTagName("text");
        texts[0].InnerText = title;
        texts[1].InnerText = body;
        return xml;
    }

    // One click on a banner may come both ways, by the class and by the notification itself.
    private void Click(string id)
    {
        if (clicked.TryAdd(id, true)) window.BeginInvoke(() => Clicked?.Invoke());
    }

    private const uint LocalServer = 4;  // CLSCTX_LOCAL_SERVER
    private const uint MultipleUse = 1;  // REGCLS_MULTIPLEUSE

    [DllImport("ole32.dll")]
    private static extern int CoRegisterClassObject(in Guid id, [MarshalAs(UnmanagedType.IUnknown)] object factory, uint context, uint flags, out uint cookie);

    [DllImport("ole32.dll")]
    private static extern int CoRevokeClassObject(uint cookie);

    [ComImport, Guid("00000001-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IClassFactory
    {
        [PreserveSig] int CreateInstance(nint outer, in Guid wanted, out nint made);
        [PreserveSig] int LockServer([MarshalAs(UnmanagedType.Bool)] bool on);
    }

    [ComImport, Guid("53E31837-6600-4A81-9395-75CFFE746F94"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface INotificationActivationCallback
    {
        [PreserveSig] int Activate([MarshalAs(UnmanagedType.LPWStr)] string app, [MarshalAs(UnmanagedType.LPWStr)] string? launch, nint inputs, uint count);
    }

    private sealed class ClickFactory(NotificationCentre centre) : IClassFactory
    {
        public int CreateInstance(nint outer, in Guid wanted, out nint made)
        {
            made = 0;
            if (outer != 0) return unchecked((int)0x80040110);  // CLASS_E_NOAGGREGATION
            var unknown = Marshal.GetIUnknownForObject(new ClickCallback(centre));
            try { return Marshal.QueryInterface(unknown, wanted, out made); }
            finally { Marshal.Release(unknown); }
        }

        public int LockServer(bool on) => 0;
    }

    private sealed class ClickCallback(NotificationCentre centre) : INotificationActivationCallback
    {
        public int Activate(string app, string? launch, nint inputs, uint count)
        {
            centre.Click(launch ?? "");
            return 0;
        }
    }
}
