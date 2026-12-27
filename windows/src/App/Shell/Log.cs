using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;

namespace AgentsMonitor.App;

/// <summary>
/// Errors nobody expected and what was sent to ntfy, in `log\agents-monitor.log`; a full file (1 MB) becomes `agents-monitor.old.log`. Only which error and where in the
/// code: an exception's own text may hold an answer, a path or an address.
/// </summary>
internal sealed class Log(AppHome home)
{
    private const long Full = 1_000_000;
    private readonly Lock gate = new();

    /// <summary>From any thread. Never throws: it runs while something else has just failed.</summary>
    public void Error(string part, Exception error) => Add(() => Line(part, error));

    /// <summary>A line about something that went as it should. No text from outside, no secrets.</summary>
    public void Say(string words) => Add(() => DateTimeOffset.UtcNow.ToString("u", CultureInfo.InvariantCulture) + " " + words);

    private void Add(Func<string> line)
    {
        lock (gate)
        {
            try
            {
                var file = home.File("log", "agents-monitor.log");
                Directory.CreateDirectory(Path.GetDirectoryName(file)!);
                if (new FileInfo(file) is { Exists: true, Length: > Full }) File.Move(file, home.File("log", "agents-monitor.old.log"), overwrite: true);
                File.AppendAllText(file, line() + Environment.NewLine);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }

    internal static string Line(string part, Exception error)
    {
        var line = new StringBuilder(DateTimeOffset.UtcNow.ToString("u", CultureInfo.InvariantCulture)).Append(' ').Append(part);
        for (Exception? e = error; e is not null; e = e.InnerException)
        {
            line.Append(CultureInfo.InvariantCulture, $" | {e.GetType().FullName} 0x{e.HResult:X8}");
            // The first method says what failed, the ones of this app who asked for it.
            var calls = new StackTrace(e).GetFrames().Select(f => f.GetMethod()).Where(m => m?.DeclaringType is not null)
                .Select(m => $"{m!.DeclaringType!.FullName}.{m.Name}").ToArray();
            foreach (var call in calls.Where((c, i) => i == 0 || c.StartsWith("AgentsMonitor.", StringComparison.Ordinal)).Take(6)) line.Append(" < ").Append(call);
        }
        return line.ToString();
    }
}
