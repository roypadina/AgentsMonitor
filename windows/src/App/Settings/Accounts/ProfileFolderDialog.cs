using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace AgentsMonitor.App;

internal static class ProfileFolderDialog
{
    public static string? Pick(Window? owner, string start)
    {
        var dialog = (IFileDialog)new FileOpenDialog();
        try
        {
            // OpenFolderDialog doesn't expose the flag that lets users see hidden profile folders.
            dialog.GetOptions(out var options);
            dialog.SetOptions(options | FolderOptions.PickFolders | FolderOptions.ForceFileSystem | FolderOptions.ForceShowHidden);
            var iid = typeof(IShellItem).GUID;
            if (SHCreateItemFromParsingName(start, 0, in iid, out var folder) >= 0)
            {
                try { dialog.SetDefaultFolder(folder); }
                finally { Marshal.ReleaseComObject(folder); }
            }
            dialog.SetOkButtonLabel("Choose");
            var result = dialog.Show(owner is null ? 0 : new WindowInteropHelper(owner).Handle);
            if (result == unchecked((int)0x800704C7)) return null;
            Marshal.ThrowExceptionForHR(result);
            dialog.GetResult(out var chosen);
            try
            {
                chosen.GetDisplayName(0x80058000, out var path); // SIGDN_FILESYSPATH
                return path;
            }
            finally { Marshal.ReleaseComObject(chosen); }
        }
        finally { Marshal.ReleaseComObject(dialog); }
    }

    [Flags]
    private enum FolderOptions : uint
    {
        PickFolders = 0x20,
        ForceFileSystem = 0x40,
        ForceShowHidden = 0x10000000,
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SHCreateItemFromParsingName(string path, nint bindContext, in Guid iid, out IShellItem item);

    [ComImport, Guid("DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7")]
    private class FileOpenDialog { }

    [ComImport, Guid("42F85136-DB7E-439C-85F1-E4075D135FC8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFileDialog
    {
        [PreserveSig] int Show(nint owner);
        void SetFileTypes(uint count, nint types);
        void SetFileTypeIndex(uint index);
        void GetFileTypeIndex(out uint index);
        void Advise(nint events, out uint cookie);
        void Unadvise(uint cookie);
        void SetOptions(FolderOptions options);
        void GetOptions(out FolderOptions options);
        void SetDefaultFolder(IShellItem item);
        void SetFolder(IShellItem item);
        void GetFolder(out IShellItem item);
        void GetCurrentSelection(out IShellItem item);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string name);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string name);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string title);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string title);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string label);
        void GetResult(out IShellItem item);
    }

    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItem
    {
        void BindToHandler(nint context, in Guid handler, in Guid iid, out nint value);
        void GetParent(out IShellItem parent);
        void GetDisplayName(uint format, [MarshalAs(UnmanagedType.LPWStr)] out string name);
    }
}
