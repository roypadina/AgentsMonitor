using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class SignInAgainSheet
{
    public const double Width = 440;

    public static void Show(AppStore store, Shell shell, Guid accountId)
    {
        var account = store.Accounts.FirstOrDefault(a => a.Id == accountId);
        if (account is not null) Show(shell, account, Application.Current?.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive && w.IsVisible));
    }

    public static void ShowAdd(Shell shell, Window? owner) => Show(shell, null, owner);

    private static void Show(Shell shell, Account? account, Window? owner)
    {
        var flow = account is null ? null : shell.Backend.NewSignInFlow();
        bool Escape() { flow?.Cancel(); return true; }
        AccountSheet.Open(shell, owner, Title(account), Width, close => Build(shell, account, close, flow), Escape);
    }

    private static string Title(Account? account) => account is null
        ? "Add Claude Account from Another Computer" : $"Sign in again — {account.Name}";

    public static PDSetupSheet Build(Shell shell, Account? account, Action close, SignInFlow? flow = null)
    {
        var paste = AccountChanges.PasteOffered(account);
        var intro = account is null ? "" : paste
            ? "Agents Monitor's own login for this account has run out. Sign in again in your browser:"
            : "Sign in in your browser. Agents Monitor then keeps its own login for this account and stops reading this profile's folder:";
        var editor = paste ? new TextBox
        {
            Height = 140, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, VerticalContentAlignment = VerticalAlignment.Stretch,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, IsUndoEnabled = false,
            FontFamily = PDFont.Code.Family, FontSize = PDFont.Code.Size,
        }.Named("Credentials JSON") : null;
        var error = new ContentControl { Visibility = Visibility.Collapsed, Focusable = false, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        var saving = false;
        var closed = new CancellationTokenSource();
        var running = false;
        PDButton? save = null;
        var start = account is null ? null : new PDButton("Sign In…", () =>
        {
            var current = shell.Store.Accounts.FirstOrDefault(a => a.Id == account.Id) ?? account;
            var expected = SignInFlow.SignInAgainExpectedEmail(current, shell.Store.AccountEmails);
            _ = flow?.Start(expected, account.Id, done: close);
        }, "Sign in to this account in your browser",
            paste ? PDButtonKind.Tinted : PDButtonKind.Filled)
        {
            HorizontalAlignment = HorizontalAlignment.Left,
            IsDefault = !paste,
        };

        void Update()
        {
            if (start is not null) start.IsEnabled = !running && !saving;
            if (save is not null) save.IsEnabled = !running && !saving && editor!.Text.Length > 0;
            if (editor is not null) editor.IsReadOnly = saving;
        }

        async void Save()
        {
            saving = true;
            Update();
            error.Visibility = Visibility.Collapsed;
            var message = await shell.Backend.Changes.SavePasted(account?.Id, editor!.Text, closed.Token);
            if (closed.IsCancellationRequested) return;
            saving = false;
            if (message is null)
            {
                editor.Clear();
                close();
            }
            else
            {
                error.Content = AccountSheet.Problem(message);
                error.Visibility = Visibility.Visible;
            }
            Update();
        }

        var buttons = new List<UIElement> { new PDButton("Cancel", () => { flow?.Cancel(); close(); }, "Close; a sign-in that is running stops (Esc)") };
        if (editor is not null)
        {
            save = new PDButton("Save", Save, "Keep this login encrypted for your Windows account (Enter)", PDButtonKind.Filled).Default();
            buttons.Add(save);
            editor.TextChanged += (_, _) => Update();
            editor.PreviewKeyDown += (_, e) =>
            {
                if (e.Key != Key.Enter || Keyboard.Modifiers != ModifierKeys.None || !save.IsEnabled) return;
                e.Handled = true;
                Save();
            };
        }

        Update();
        var status = flow is null || start is null ? null : new SignInStatus(flow, busy => { running = busy; Update(); });
        var body = V(14, start, status, paste && start is not null ? Hairline() : null,
            paste ? Instructions(account is null) : null, editor, error);
        var sheet = AccountSheet.Build(Title(account), intro, body, [.. buttons],
            titleFont: account is null ? PDFont.Headline with { Weight = PDFont.Sentence.Weight } : null);
        KeySettingsControls.WhenClosed(sheet, () =>
        {
            closed.Cancel();
            flow?.Cancel();  // the title bar's X too
            editor?.Clear();
        });
        return sheet;
    }

    private static UIElement Instructions(bool adding)
    {
        var text = (adding ? "Paste the credentials JSON from the source machine:\n" : "Or paste the credentials JSON from another machine:\n")
            + "macOS: security find-generic-password -s \"Claude Code-credentials\" -w\n"
            + "Linux: cat ~/.claude/.credentials.json\n"
            + "Windows (PowerShell):\n"
            + @"Get-Content -Raw $env:USERPROFILE\.claude\.credentials.json";
        return new PDSelectable(text, PDFont.Small, PDColor.SecondaryInk).Named(text);
    }
}
