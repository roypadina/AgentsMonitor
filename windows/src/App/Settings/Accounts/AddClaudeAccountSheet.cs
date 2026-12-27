using System.Windows;
using System.Windows.Controls;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

internal static class AddClaudeAccountSheet
{
    public const double Width = 540;
    private const string Title = "Add Claude Account";
    private const string Intro = "Claude Code profile folders on this PC. Add reads the login Claude Code keeps in that folder. A profile that runs on a setup-token or API key needs Sign In instead: one sign-in in your browser, then Agents Monitor keeps that login fresh itself.";

    internal sealed record ProfileRow(ClaudeProfile Profile, LoginStatus? Status, bool Added);

    public static void Show(Shell shell, Window? owner)
    {
        var flow = shell.Backend.NewSignInFlow();
        AccountSheet.Open(shell, owner, Title, Width, close => Build(shell, close, flow), () => !flow.Running);
    }

    public static PDSetupSheet Build(Shell shell, Action close, SignInFlow? flow = null,
        Seq<ProfileRow>? preset = null, bool running = false, Uri? page = null)
    {
        var backend = shell.Backend;
        var profiles = new List<ClaudeProfile>();
        var statuses = new Dictionary<ClaudeProfile, LoginStatus>();
        var scroller = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Focusable = false };
        var rows = new Live<(Seq<ProfileRow> Profiles, bool Running)>(shell.Store,
            () => (preset ?? profiles.Select(profile => new ProfileRow(profile,
                statuses.TryGetValue(profile, out var status) ? status : null,
                AccountChanges.IsAdded(profile, shell.Store.Accounts, shell.Store.AccountEmails))).ToSeq(),
                flow?.Running ?? running),
            snapshot =>
            {
                scroller.MaxHeight = snapshot.Profiles.Count > 5 ? 230 : double.PositiveInfinity;
                return ProfileList(snapshot.Profiles, snapshot.Running, backend, flow);
            });
        scroller.Content = rows;

        async Task Load(IEnumerable<ClaudeProfile> found)
        {
            var added = found.Where(p => !profiles.Any(existing => Paths.Same(existing.Path, p.Path))).ToArray();
            profiles.AddRange(added);
            rows.Look();
            foreach (var profile in added)
            {
                statuses[profile] = await backend.Profiles.Status(profile.Path);
                rows.Look();
            }
        }

        async void OtherFolder()
        {
            if (ProfileFolderDialog.Pick(Window.GetWindow(rows), backend.Home.UserHome) is { } folder
                && await backend.Changes.OtherFolder(folder) is { } profile)
                await Load([profile]);
        }

        var other = new PDButton("Other Folder…", OtherFolder, "A profile folder kept somewhere else");
        var signIn = new PDButton("Sign In to Another Account…", () => _ = flow?.Start(null, null), "Sign in to any Claude account in your browser");
        var done = new PDButton("Done", close, "Close (Enter)", PDButtonKind.Filled).Default();
        void SetRunning(bool busy)
        {
            (other.IsEnabled, signIn.IsEnabled, done.IsEnabled) = (!busy, !busy, !busy);
            rows.Look();
        }

        SetRunning(running);
        var status = flow is not null ? new SignInStatus(flow, SetRunning)
            : running ? SignInStatus.RunningLine(() => { }, page is null ? null : () => shell.OpenAddress(page))
            : null;
        var sheet = AccountSheet.Build(Title, Intro, V(14, scroller, status), [other, signIn, done]);
        if (preset is null)
        {
            var loading = false;
            sheet.Loaded += async (_, _) =>
            {
                if (loading) return;
                loading = true;
                await Load(await backend.Profiles.Discover());
            };
        }
        return sheet;
    }

    private static UIElement ProfileList(Seq<ProfileRow> profiles, bool running, Backend backend, SignInFlow? flow)
    {
        if (profiles.Count == 0) return new PDGroup("", new PDNothing("No Claude Code profile folders found", PDGlyph.Folder));

        UIElement Row(ProfileRow row)
        {
            var profile = row.Profile;
            var folder = Paths.Short(profile.Path, backend.Home);
            var title = profile.Email ?? folder;
            var caption = profile.Email is null ? "" : folder;
            var actions = AccountChanges.RowActions(row.Status, row.Added).Select<RowAction, UIElement>(action => action switch
            {
                RowAction.Added => new PDPill("Added", PDGlyph.Check, PDRole.Quiet),
                RowAction.Spinner => AccountSheet.Progress($"Checking {title}"),
                RowAction.Add => new PDButton("Add", async () => await backend.Changes.AddLocal(profile),
                    row.Status == LoginStatus.Stale
                        ? $"Claude Code hasn't refreshed the login in {folder} lately. Add reads it anyway: right if you still use /login there, it refreshes when Claude Code next runs"
                        : $"Claude Code keeps this login fresh: Agents Monitor reads it from {folder}", small: true),
                _ => new PDButton("Sign In…", () => _ = flow?.Start(profile.Email, null, profile.Email ?? Paths.Name(profile.Path)),
                    "For a profile that runs on a setup-token or API key: sign in once in your browser, and Agents Monitor keeps that login fresh itself",
                    small: true) { IsEnabled = !running },
            });
            var line = new PDLine(title, caption, H(6, [.. actions]));
            var words = (PDStack)line.Children[0];
            words.Children.Clear();  // WPF does not replace a child in place
            words.Children.Add(Said(title, PDFont.BodyStrong).Tip(title));
            if (caption.Length > 0) words.Children.Add(Said(caption, PDFont.Caption, PDColor.SecondaryInk).Tip(caption));
            return line;
        }

        return new PDGroup("", profiles.Select(Row).ToArray());
    }
}
