using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Microsoft.Win32;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class AccountMenu
{
    public static void Attach(FrameworkElement card, AppStore store, Shell shell, Guid id)
    {
        Account? Current() => store.Accounts.FirstOrDefault(a => a.Id == id);

        void RenameCurrent()
        {
            if (Current() is { } account) Rename(store, shell, account);
        }

        async void RemoveCurrent()
        {
            if (Current() is { } account) await shell.Backend.Changes.Remove(account);
        }

        async Task Move(int direction)
        {
            var index = Index(store, id);
            var next = index + direction;
            if (index < 0 || next < 0 || next >= store.Accounts.Count) return;
            store.MoveAccounts([index], direction < 0 ? next : next + 1);
            await store.Save();
        }

        ContextMenu Menu()
        {
            var account = Current();
            if (account is null) return PDMenu.Make([]);
            var i = Index(store, id);
            var entries = new List<PDMenuEntry?> { new("Rename…", RenameCurrent, "F2") };
            if (account.Provider == Provider.Claude) entries.Add(new("Sign In Again…", () => shell.SignInAgain(id)));
            if (account.Kind is AccountKind.Remote)
                entries.Add(new("Use Claude Code's Login Instead…", async () => await ChooseClaudeCodeLogin(shell, account)));
            entries.AddRange([
                null, new("Move Up", async () => await Move(-1), Enabled: i > 0),
                new("Move Down", async () => await Move(1), Enabled: i < store.Accounts.Count - 1),
                null, new("Remove", RemoveCurrent, "Delete")
            ]);
            return PDMenu.Make(entries);
        }

        card.ContextMenu = Menu();
        card.ContextMenuOpening += (_, _) => card.ContextMenu = Menu();
        card.PreviewKeyDown += (_, e) =>
        {
            if (Keyboard.Modifiers != ModifierKeys.None) return;
            switch (e.Key)
            {
                case Key.F2: RenameCurrent(); break;
                case Key.Delete: RemoveCurrent(); break;
                default: return;
            }
            e.Handled = true;
        };
    }

    private static int Index(AppStore store, Guid id)
    {
        for (var i = 0; i < store.Accounts.Count; i++)
            if (store.Accounts[i].Id == id) return i;
        return -1;
    }

    private static void Rename(AppStore store, Shell shell, Account account)
    {
        shell.ClosePanel();
        PDWindow? window = null;
        var name = account.Name;
        var rename = new PDButton("Rename", async () =>
        {
            if (!AccountChanges.CanRename(name)) return;
            window!.Close();
            await store.RenameAccount(account.Id, name);
        }, "Use this name (Enter)", PDButtonKind.Filled).Default();
        var field = new PDField("Name", name, value =>
        {
            name = value;
            rename.IsEnabled = AccountChanges.CanRename(value);
        });
        var cancel = new PDButton("Cancel", () => window!.Close(), "Close without changes (Esc)").Cancel();
        var email = store.AccountEmails.GetValueOrDefault(account.Id);
        var content = V(8, email is null ? null : Said("Signed in as " + email, PDFont.Small, PDColor.SecondaryInk), field);
        var sheet = new PDSetupSheet("Rename Account", "", content, [cancel, rename]);
        window = new PDWindow("Rename Account", sheet, 340);
        window.Loaded += (_, _) => { field.Box.Focus(); field.Box.SelectAll(); };
        window.ShowDialog();
    }

    private static async Task ChooseClaudeCodeLogin(Shell shell, Account account)
    {
        shell.ClosePanel();
        var folder = new OpenFolderDialog { Title = "Choose a Claude Code folder" };
        if (folder.ShowDialog() == true) await shell.Backend.Changes.UseClaudeCodeLogin(account, folder.FolderName);
    }
}
