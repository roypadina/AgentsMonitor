using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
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
            if (Current() is not { } account) return;
            shell.ClosePanel();
            RenameAccountSheet.Show(shell, account, null);
        }

        async void RemoveCurrent()
        {
            if (Current() is { } account) await shell.Backend.Changes.Remove(account);
        }

        ContextMenu Menu()
        {
            var account = Current();
            if (account is null) return PDMenu.Make([]);
            var entries = new List<PDMenuEntry?> { new("Rename…", RenameCurrent, "F2") };
            if (account.Provider == Provider.Claude) entries.Add(new("Sign In Again…", () => shell.SignInAgain(id)));
            if (account.Kind is AccountKind.Remote)
                entries.Add(new("Use Claude Code's Login Instead…", async () => await ChooseClaudeCodeLogin(shell, account)));
            entries.AddRange([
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

    private static async Task ChooseClaudeCodeLogin(Shell shell, Account account)
    {
        shell.ClosePanel();
        if (ProfileFolderDialog.Pick(null, shell.Backend.Home.UserHome) is { } folder) await shell.Backend.Changes.UseClaudeCodeLogin(account, folder);
    }
}
