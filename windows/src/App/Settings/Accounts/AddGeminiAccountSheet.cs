using System.Windows;
using System.Windows.Controls;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class AddGeminiAccountSheet
{
    public const double Width = 440;
    private const string Title = "Add Gemini Account";
    private const string Intro = "Agents Monitor asks Google's Antigravity tool for your limits. It runs only agy usage --json, at most every 10 minutes (every 2 after a failed try), and never sees your Google sign-in. Chats in the Gemini app have their own limit, shown only in that app.";

    public static void Show(Shell shell, Window? owner) =>
        AccountSheet.Open(shell, owner, Title, Width, close => Build(shell, close));

    public static PDSetupSheet Build(Shell shell, Action close, string? initialProblem = null)
    {
        var progress = AccountSheet.Progress("Checking");
        progress.Visibility = Visibility.Collapsed;
        var problem = new ContentControl { Focusable = false, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        void Problem(string? message)
        {
            problem.Content = message is null ? null : AccountSheet.Problem(message);
            problem.Visibility = message is null ? Visibility.Collapsed : Visibility.Visible;
        }
        Problem(initialProblem);

        PDButton? check = null;
        async void Check()
        {
            check!.IsEnabled = false;
            Problem(null);
            progress.Visibility = Visibility.Visible;
            var message = await shell.Backend.Changes.AddGemini();
            progress.Visibility = Visibility.Collapsed;
            check.IsEnabled = true;
            if (message is null) close();
            else Problem(message);
        }

        check = new PDButton("Check and Add", Check, "Ask the tool once, then add the account (Enter)", PDButtonKind.Filled).Default();
        var cancel = new PDButton("Cancel", close, "Close without adding (Esc)");
        return AccountSheet.Build(Title, Intro, V(6,
            Step(1, "Install the tool", Command("winget install Google.AntigravityCLI"), last: false),
            Step(2, "Sign in once, in a terminal", V(5, Command("agy login"), problem), last: true)), [cancel, check], progress);
    }

    private static UIElement Command(string command)
    {
        var copy = new PDButton("Copy", () => Clipboard.SetText(command), "Copy this line for a terminal", small: true).Named($"Copy {command}");
        var line = new PDSelectable(command, PDFont.Code).Named(command);
        line.VerticalAlignment = copy.VerticalAlignment = VerticalAlignment.Center;
        return Fill(line, right: copy.Margin(8));
    }

    // not in the library yet
    private static UIElement Step(int number, string title, UIElement content, bool last)
    {
        var badge = new PDCapsule
        {
            Width = 22, Height = 22, VerticalAlignment = VerticalAlignment.Top,
            Child = Text(number.ToString(System.Globalization.CultureInfo.InvariantCulture), PDFont.SmallStrong, PDColor.Accent),
        }.Color(Border.BackgroundProperty, PDColor.AccentPale);
        ((TextBlock)badge.Child).TextAlignment = TextAlignment.Center;
        var tail = last ? null : new Border { Width = 2, HorizontalAlignment = HorizontalAlignment.Center }
            .Margin(0, 3, 0).Color(Border.BackgroundProperty, PDColor.Stroke);
        var marker = Fill(tail ?? new Border(), top: badge).Margin(0, 0, 10);
        var heading = Text(title, PDFont.BodyStrong, wrap: true).Named($"Step {number}: {title}").Heading(2);
        heading.MinHeight = 22;
        return Fill(V(5, heading, content).Margin(0, 0, 0, last ? 0 : 12), left: marker);
    }
}
