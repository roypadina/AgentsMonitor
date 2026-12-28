using System.Windows;
using System.Windows.Controls;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal sealed class Questions : IQuestions
{
    public Task<int?> Choose(string title, string text, IReadOnlyList<string> options)
    {
        var choice = new ComboBox { MinWidth = 260, HorizontalAlignment = HorizontalAlignment.Left }.Named("Account");
        foreach (var option in options) choice.Items.Add(new ComboBoxItem { Content = Said(option, PDFont.Body) }.Named(option));
        choice.SelectedIndex = 0;
        return Task.FromResult(Show(title, text, choice, "Continue") ? (int?)choice.SelectedIndex : null);
    }

    public Task<bool> Ask(string title, string text, string yes, bool danger) => Task.FromResult(Show(title, text, null, yes, danger: danger));

    public Task Tell(string title, string text)
    {
        Show(title, text, null, "OK", tell: true);
        return Task.CompletedTask;
    }

    public bool InFront => Active is not null;

    // Not the panel: it closes when it loses the focus and would take the question with it, which would count as Cancel.
    private static Window? Active => Application.Current?.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive && w.IsVisible && w is not PDPanelWindow);

    private static bool Show(string title, string text, Control? choice, string yes, bool tell = false, bool danger = false)
    {
        PDWindow? window = null;
        var accepted = false;
        var ok = new PDButton(yes, () => { accepted = true; window!.Close(); }, tell ? "Close (Enter)" : danger ? yes : $"{yes} (Enter)", danger ? PDButtonKind.Danger : PDButtonKind.Filled);
        var cancel = new PDButton("Cancel", () => window!.Close(), "Close without changes (Esc)").Cancel();
        (danger ? cancel : ok).IsDefault = true;
        ok.IsCancel = tell;
        var owner = Active;
        window = AccountSheet.MakeWindow(PDLook.AppName, AccountSheet.Build(title, text, choice, tell ? [ok] : [cancel, ok], foldIntro: false), 440, owner);
        window.Topmost = owner is null;
        window.ContentRendered += (_, _) =>
        {
            window.Activate();
            (choice ?? (danger ? cancel : ok)).Focus();
        };
        window.ShowDialog();
        return accepted;
    }
}
