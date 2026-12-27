using System.Globalization;
using PadinaDesign;

namespace AgentsMonitor.App;

internal static class AlertStyles
{
    internal const string PaymentGlyph = "\uE8C7";
    internal const string AddedGlyph = "\uE74A";

    public static PopupStyle Style(this Alert alert, PopupStyle chosen) =>
        chosen != PopupStyle.Meter || alert.Gauge is not null ? chosen :
        alert.Case == AlertCase.Critical ? PopupStyle.Hairline : PopupStyle.Capsule;

    public static PDRole Role(this AlertCase level) => level == AlertCase.Critical ? PDRole.Fix : PDRole.Turn;
    public static string Glyph(this AlertCase level) => level == AlertCase.Critical ? "\uE783" : AccountRows.WarningGlyph;

    public static PopupContent Popup(this Alert alert, DateTimeOffset now)
    {
        var paid = alert.Key == "spendBurst";
        var word = paid ? "Paid usage" : alert.Case == AlertCase.Critical ? "Critical" : "Warning";
        PopupGauge? gauge = null;
        if (alert.Gauge is { } numbers)
        {
            var money = numbers.Value is not null && numbers.Limit is not null;
            gauge = new(numbers.Percent / 100.0, numbers.Value ?? numbers.Percent.ToString(CultureInfo.InvariantCulture),
                money ? $" of {numbers.Limit}" : "%", numbers.Threshold / 100.0,
                numbers.Threshold is { } threshold ? threshold.ToString(CultureInfo.InvariantCulture) + "%" : null, money ? "cap" : "limit",
                numbers.Note ?? (numbers.ResetsAt is { } date ? ResetNote(date, now) : null),
                numbers.Note is null ? PDGlyph.Clock : AddedGlyph);
        }
        return new(alert.Title, alert.Body, word, paid ? PaymentGlyph : alert.Case.Glyph(), alert.Case.Role(), gauge);
    }

    internal static string ResetNote(DateTimeOffset date, DateTimeOffset now)
    {
        var local = date.ToLocalTime();
        var time = local.ToString("t", CultureInfo.CurrentCulture);
        if (date - now >= TimeSpan.FromDays(1)) time = local.ToString("ddd", CultureInfo.CurrentCulture) + " " + time;
        return $"Resets {time} · in {Words.DayCountdown(date, now)}";
    }
}
