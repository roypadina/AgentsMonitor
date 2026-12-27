using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class RenameAccountSheet
{
    public const double Width = 340;
    private const string Title = "Rename Account";

    public static void Show(Shell shell, Account account, Window? owner) =>
        AccountSheet.Open(shell, owner, Title, Width, close => Build(shell, account, close));

    public static PDSetupSheet Build(Shell shell, Account account, Action close)
    {
        var name = new TextBox { Text = account.Name, FlowDirection = Direction(account.Name), IsInactiveSelectionHighlightEnabled = true }.Named("Name");
        async void Save()
        {
            if (!AccountChanges.CanRename(name.Text)) return;
            var words = name.Text;
            close();  // before the save: one that fails must not leave a dead sheet
            await shell.Backend.Changes.Rename(account.Id, words);
        }

        var rename = new PDButton("Rename", Save, "Use this name (Enter)", PDButtonKind.Filled).Default();
        rename.IsEnabled = AccountChanges.CanRename(name.Text);
        name.TextChanged += (_, _) =>
        {
            name.FlowDirection = Direction(name.Text);
            rename.IsEnabled = AccountChanges.CanRename(name.Text);
        };
        var email = shell.Store.AccountEmails.GetValueOrDefault(account.Id);
        var sheet = AccountSheet.Build(Title, email is null ? "" : $"Signed in as {email}", name,
            [new PDButton("Cancel", close, "Close without changes (Esc)"), rename],
            sign: new PDSign(PDRole.Waiting, PDGlyph.Edit, 36), foldIntro: false, titleFont: PDFont.Headline);
        ((Border)sheet.Children[0]).Padding = new Thickness(20, 20, 20, 0);
        ((Border)sheet.Children[2]).Padding = new Thickness(20, 14, 20, 0);
        ((Border)sheet.Children[1]).Padding = new Thickness(20, 14, 20, 20);
        sheet.Loaded += OnLoaded;
        return sheet;

        void OnLoaded(object sender, RoutedEventArgs e)
        {
            sheet.Loaded -= OnLoaded;
            name.SelectAll();
            if (Window.GetWindow(sheet) is not { } window) return;
            FocusManager.SetFocusedElement(window, name);
            window.ContentRendered += FocusName;

            void FocusName(object? sender, EventArgs e)
            {
                window.ContentRendered -= FocusName;
                name.Focus();
                name.SelectAll();
            }
        }
    }
}
