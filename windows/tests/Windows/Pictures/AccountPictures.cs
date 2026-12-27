#if DEBUG
using System.IO;
using System.Text.Json;
using AgentsMonitor.App;
using PadinaDesign;

namespace AgentsMonitor.Tests;

public sealed class AccountPictures
{
    [Theory]
    [InlineData("settings-accounts")]
    [InlineData("settings-accounts-own-login")]
    [InlineData("sheet-add-claude")]
    [InlineData("sheet-add-claude-running")]
    [InlineData("sheet-add-gemini")]
    [InlineData("sheet-add-gemini-problem")]
    [InlineData("sheet-add-other")]
    [InlineData("sheet-sign-in-again")]
    [InlineData("sheet-sign-in-again-local")]
    [InlineData("sheet-rename")]
    public Task Picture(string name) => WpfHost.Run(() =>
    {
        using var vectors = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "vectors", "scenes.json")));
        var picture = vectors.RootElement.GetProperty("pictures").EnumerateArray().Single(p => p.GetProperty("name").GetString() == name);
        using var scene = Scenes.Load(picture.GetProperty("scene").GetString());
        if (picture.GetProperty("view").GetString() == "settings")
        {
            WpfHost.Save(name, () => new PDSettings(SettingsWindow.Pages(scene.Store, scene.Shell), picture.GetProperty("page").GetString()!),
                780, picture.GetProperty("height").GetDouble());
            return;
        }

        picture.TryGetProperty("args", out var args);
        Account ReferenceAccount() => scene.Store.Accounts.Single(a => a.Id == args.GetProperty("accountId").GetGuid());
        switch (picture.GetProperty("sheet").GetString())
        {
            case "addClaude":
                var added = args.GetProperty("added").EnumerateArray().Select(a => a.GetString()!).ToArray();
                var profiles = args.GetProperty("profiles").EnumerateArray().Select(p =>
                {
                    var path = p.GetProperty("path").GetString()!;
                    var email = p.TryGetProperty("email", out var e) ? e.GetString() : null;
                    var status = Enum.Parse<LoginStatus>(p.GetProperty("status").GetString()!, ignoreCase: true);
                    return new AddClaudeAccountSheet.ProfileRow(new ClaudeProfile(path, email), status, added.Contains(path, StringComparer.Ordinal));
                }).ToSeq();
                var running = args.TryGetProperty("running", out var busy) && busy.GetBoolean();
                var page = args.TryGetProperty("url", out var url) ? new Uri(url.GetString()!) : null;
                WpfHost.Save(name, () => AddClaudeAccountSheet.Build(scene.Shell, Nothing, preset: profiles, running: running, page: page), AddClaudeAccountSheet.Width);
                break;
            case "addGemini":
                var problem = args.ValueKind == JsonValueKind.Object && args.TryGetProperty("problem", out var p)
                    ? p.GetString()!.Replace("in Terminal", "in a terminal", StringComparison.Ordinal) : null;
                WpfHost.Save(name, () => AddGeminiAccountSheet.Build(scene.Shell, Nothing, problem), AddGeminiAccountSheet.Width);
                break;
            case "addOther":
                WpfHost.Save(name, () => SignInAgainSheet.Build(scene.Shell, null, Nothing), SignInAgainSheet.Width);
                break;
            case "signInAgain":
                WpfHost.Save(name, () => SignInAgainSheet.Build(scene.Shell, ReferenceAccount(), Nothing), SignInAgainSheet.Width);
                break;
            case "rename":
                WpfHost.Save(name, () => RenameAccountSheet.Build(scene.Shell, ReferenceAccount(), Nothing), RenameAccountSheet.Width);
                break;
            default:
                throw new InvalidDataException($"Unknown account picture: {name}");
        }
    });

    private static void Nothing() { }
}
#endif
