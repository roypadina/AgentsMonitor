using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace AgentsMonitor;

public enum Severity { Normal, Warning, Critical }

/// <summary>Which agent CLI an account belongs to. Stored in lower case ("claude", "codex", "openrouter", "gemini").</summary>
public enum Provider { Claude, Codex, OpenRouter, Gemini }

public static class Providers
{
    public static string Stored(this Provider p) => p.ToString().ToLowerInvariant();
    /// <summary>Case-sensitive, as Swift's raw values.</summary>
    public static Provider? Parse(string? s) => s switch { "claude" => Provider.Claude, "codex" => Provider.Codex, "openrouter" => Provider.OpenRouter, "gemini" => Provider.Gemini, _ => null };
    public static string DisplayName(this Provider p) => p == Provider.Codex ? "OpenAI" : p.ToString();
    public static string Company(this Provider p) => p switch
    {
        Provider.Claude => "Anthropic",
        Provider.Gemini => "Google",
        _ => p.DisplayName(),
    };
    /// <summary>".claude", ".codex"; null for the others.</summary>
    public static string? ConfigDirPrefix(this Provider p) => p switch
    {
        Provider.Claude => ".claude",
        Provider.Codex => ".codex",
        _ => null,
    };
    /// <summary>0xRRGGBB.</summary>
    public static uint Tint(this Provider p) => p switch
    {
        Provider.Claude => 0xD97757,
        Provider.Codex => 0x10A37F,
        Provider.OpenRouter => 0x6366F1,
        Provider.Gemini => 0x009EE6,
        _ => throw new ArgumentOutOfRangeException(nameof(p)),
    };
    public static string ReauthHint(this Provider p) => p switch
    {
        Provider.Claude => "open a Claude Code session for this profile (only /login if that doesn't fix it)",
        Provider.Codex => "run codex in this profile (only codex login if that doesn't fix it)",
        Provider.OpenRouter => "paste a new key in Settings › OpenRouter",
        Provider.Gemini => "sign in with agy login in a terminal",
        _ => throw new ArgumentOutOfRangeException(nameof(p)),
    };
    public static string ReauthHintShort(this Provider p) => p switch
    {
        Provider.Claude => "open Claude Code in this profile",
        Provider.Codex => "run codex in this profile",
        _ => p.ReauthHint(),
    };
}

/// <summary>Where an account, key or balance shows. A ladder: each level includes the ones below it. Stored as "menuBar", "popover", "more", "hidden".</summary>
public enum Placement { MenuBar, Popover, More, Hidden }

public static class Placements
{
    public static string Stored(this Placement p) => Names.Of(p);
    public static Placement? Parse(string? s) => Names.Parse<Placement>(s);
    /// <summary>"Tray and Panel", "Panel", "More Page", "Hidden".</summary>
    public static string Label(this Placement p) => p switch
    {
        Placement.MenuBar => "Tray and Panel",
        Placement.Popover => "Panel",
        Placement.More => "More Page",
        Placement.Hidden => "Hidden",
        _ => throw new ArgumentOutOfRangeException(nameof(p)),
    };
    public static Placement From(bool show, bool collapsed, bool menuBar) =>
        !show ? Placement.Hidden : !collapsed ? Placement.More : menuBar ? Placement.MenuBar : Placement.Popover;
    public static bool ShowsInMenuBar(this Placement p) => p == Placement.MenuBar;
    public static bool ShowsInPopover(this Placement p) => p is Placement.MenuBar or Placement.Popover;
    public static bool ShowsOnMore(this Placement p) => p != Placement.Hidden;
    /// <summary>One check box changed, the others kept (Settings, API Keys).</summary>
    public static Placement WithMenuBar(this Placement p, bool on) => From(p.ShowsOnMore(), p.ShowsInPopover() || on, on);
    public static Placement WithPopover(this Placement p, bool on) => From(p.ShowsOnMore(), on, p.ShowsInMenuBar());
    public static Placement WithMore(this Placement p, bool on) => From(on, p.ShowsInPopover(), p.ShowsInMenuBar());
}

/// <summary>Whose sign-in an account uses. Stored as {"local":{"configDirPath":"…"}} or {"remote":{}}.</summary>
public abstract record AccountKind
{
    /// <summary>The sign-in belongs to Claude Code, Codex or Google on this PC: only read.</summary>
    public sealed record Local(string ConfigDirPath) : AccountKind;
    /// <summary>Our own sign-in: we renew it.</summary>
    public sealed record Remote : AccountKind;
    private AccountKind() { }
}

/// <summary>NEVER holds a token: accounts are stored in plain text.</summary>
public sealed record Account
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public required string Name { get; init; }
    public required AccountKind Kind { get; init; }
    public Provider Provider { get; init; } = Provider.Claude;
    public bool DesktopAlerts { get; init; } = true;
    public bool NtfyEnabled { get; init; }
    public string? NtfyTopicOverride { get; init; }
    public Placement Placement { get; init; } = Placement.MenuBar;
    /// <summary>The email an own login was signed in as, so Sign in again can check it.</summary>
    public string? LoginEmail { get; init; }

    public string? LocalPath => (Kind as AccountKind.Local)?.ConfigDirPath;
    public bool IsLocal => Kind is AccountKind.Local;

    public JsonObject Write()
    {
        var kind = Kind switch
        {
            AccountKind.Local local => new JsonObject { ["local"] = new JsonObject { ["configDirPath"] = local.ConfigDirPath } },
            _ => new JsonObject { ["remote"] = new JsonObject() },
        };
        var obj = new JsonObject
        {
            ["id"] = Json.Id(Id),
            ["name"] = Name,
            ["kind"] = kind,
            ["desktopAlerts"] = DesktopAlerts,
            ["ntfyEnabled"] = NtfyEnabled,
            ["placement"] = Placement.Stored(),
            ["showInMenuBar"] = Placement.ShowsInMenuBar(),
            ["provider"] = Provider.Stored(),
        };
        if (NtfyTopicOverride is not null) obj["ntfyTopicOverride"] = NtfyTopicOverride;
        if (LoginEmail is not null) obj["loginEmail"] = LoginEmail;
        return obj;
    }
    /// <summary>null when the entry cannot be read.</summary>
    public static Account? Read(JsonNode? n)
    {
        if (n is not JsonObject obj || Json.Id(Json.At(obj, "id")) is not { } id
            || Json.Str(obj, "name") is not { } name || Json.Obj(obj, "kind") is not { } kind)
            return null;

        var local = StoredJson.Contains(kind, "local");
        var remote = StoredJson.Contains(kind, "remote");
        if (local == remote) return null;
        AccountKind accountKind;
        if (local)
        {
            if (Json.Str(Json.Obj(kind, "local"), "configDirPath") is not { } path) return null;
            accountKind = new AccountKind.Local(path);
        }
        else
        {
            if (Json.Obj(kind, "remote") is null) return null;
            accountKind = new AccountKind.Remote();
        }

        try
        {
            var legacyShow = StoredJson.Bool(obj, "showInMenuBar") ?? true;
            return new Account
            {
                Id = id,
                Name = name,
                Kind = accountKind,
                DesktopAlerts = StoredJson.Bool(obj, "desktopAlerts") ?? true,
                NtfyEnabled = StoredJson.Bool(obj, "ntfyEnabled") ?? false,
                NtfyTopicOverride = StoredJson.Text(obj, "ntfyTopicOverride"),
                Placement = StoredJson.Optional(obj, "placement", node => Placements.Parse(Json.Str(node)))
                    ?? (legacyShow ? Placement.MenuBar : Placement.Popover),
                Provider = StoredJson.Optional(obj, "provider", node => Providers.Parse(Json.Str(node))) ?? Provider.Claude,
                LoginEmail = StoredJson.Text(obj, "loginEmail"),
            };
        }
        catch (JsonException) { return null; }
    }
}

/// <summary>How much of the provider is spelled out next to an account name. Stored as "iconAndName", "icon", "name", "hidden".</summary>
public enum ProviderBadgeStyle { IconAndName, Icon, Name, Hidden }

/// <summary>One usage window. `Percent` is held to 0…100.</summary>
public sealed record LimitInfo
{
    public string Kind { get; }
    public string? Group { get; }
    public int Percent { get; }
    public Severity Severity { get; }
    public DateTimeOffset? ResetsAt { get; }
    public string? Model { get; }
    public bool IsActive { get; }
    public string Label { get; }
    public TimeSpan WindowLength { get; }
    public string Id => Kind + "|" + (Model ?? "");
    public string ShortTag => Kind switch
    {
        "session" or "five_hour" => "5h",
        "weekly_all" or "seven_day" => "7d",
        "monthly" => "30d",
        "weekly_scoped" => FirstCharacter(Model) ?? "7d",
        "session_scoped" => "5h " + FirstCharacter(Model),
        "monthly_scoped" => "30d " + FirstCharacter(Model),
        _ => string.Concat(Kind.Split('_', StringSplitOptions.RemoveEmptyEntries).Take(2)
            .Select(part => ExpandCapital(FirstCharacter(part)!).ToUpperInvariant())),
    };

    private static string? FirstCharacter(string? text) =>
        string.IsNullOrEmpty(text) ? null : StringInfo.GetNextTextElement(text);

    public LimitInfo(string kind, int percent, Severity severity = Severity.Normal, DateTimeOffset? resetsAt = null, string? model = null,
        bool isActive = true, string? group = null, TimeSpan? window = null)
    {
        Kind = kind;
        Group = group;
        Percent = Math.Clamp(percent, 0, 100);
        Severity = severity;
        ResetsAt = resetsAt;
        Model = model;
        IsActive = isActive;
        var (label, inferred) = kind switch
        {
            "session" or "five_hour" => ("Session", TimeSpan.FromHours(5)),
            "weekly_all" or "seven_day" => ("Week", TimeSpan.FromDays(7)),
            "weekly_scoped" => (model is null ? "Week" : "Week · " + model, TimeSpan.FromDays(7)),
            "session_scoped" => ("Session · " + (model ?? "other"), TimeSpan.FromHours(5)),
            "monthly_scoped" => ("Month · " + (model ?? "other"), TimeSpan.FromDays(30)),
            "monthly" => ("Month", TimeSpan.FromDays(30)),
            "spend" => ("Spend", TimeSpan.Zero),
            _ => (Capitalized(kind.Replace('_', ' ')) + (model is null ? "" : " · " + model), TimeSpan.Zero),
        };
        Label = label;
        WindowLength = window ?? inferred;
    }

    internal static string Capitalized(string text)
    {
        var result = new StringBuilder();
        var letters = StringInfo.GetTextElementEnumerator(text.ToLowerInvariant());
        var start = true;
        while (letters.MoveNext())
        {
            var letter = letters.GetTextElement();
            if (Rune.IsLetter(Rune.GetRuneAt(letter, 0)))
            {
                result.Append(start ? CultureInfo.InvariantCulture.TextInfo.ToTitleCase(ExpandCapital(letter)) : letter);
                start = false;
            }
            else
            {
                result.Append(letter);
                if (letter is not ("'" or "’")) start = true;
            }
        }
        return result.ToString();
    }

    private static string ExpandCapital(string text)
    {
        // Invariant .NET casing applies single-character mappings.
        var expansion = text[0] switch
        {
            'ß' => "ss",
            'ﬀ' => "ff", 'ﬁ' => "fi", 'ﬂ' => "fl", 'ﬃ' => "ffi", 'ﬄ' => "ffl", 'ﬅ' or 'ﬆ' => "st",
            _ => null,
        };
        return expansion is null ? text : expansion + text[1..];
    }
}

public sealed record SpendInfo
{
    public long UsedMinor { get; }
    public long? LimitMinor { get; }
    public int Exponent { get; }
    public string Currency { get; }
    public int Percent { get; }
    public Severity Severity { get; }
    public bool Enabled { get; }
    public string? DisabledReason { get; }
    public bool IsAlertable => Enabled && LimitMinor is not null;
    public string UsedFormatted => Format(UsedMinor);
    public string? LimitFormatted => LimitMinor is { } l ? Format(l) : null;
    public string UsedCompact => FormatMoney(UsedMinor, compact: true);
    public string StatusLabel => Enabled ? UsedFormatted : DisabledReason == "out_of_credits" ? "Off · out of credits" : "Off";
    /// <summary>Kind "spend"; null when not alertable.</summary>
    public LimitInfo? AsLimit => IsAlertable ? new LimitInfo("spend", Percent, Severity) : null;
    public string Format(long minor) => FormatMoney(minor, compact: false);

    public SpendInfo(long usedMinor, long? limitMinor, int exponent, string currency, int percent, Severity severity, bool enabled, string? disabledReason = null)
    {
        UsedMinor = usedMinor;
        LimitMinor = limitMinor;
        Exponent = exponent;
        Currency = currency;
        Percent = Math.Clamp(percent, 0, 100);
        Severity = severity;
        Enabled = enabled;
        DisabledReason = enabled ? null : disabledReason;
    }

    private string FormatMoney(long minor, bool compact)
    {
        var scaled = FormattableString.Invariant($"{minor}E{-(long)Exponent}");
        if (!decimal.TryParse(scaled, NumberStyles.Float, CultureInfo.InvariantCulture, out var amount))
            return Currency + "\u00a0" + scaled;

        // .NET exposes currency data by locale. The payload chooses the currency within en_US.
        var code = Currency.ToUpperInvariant();
        var symbol = code switch
        {
            "" or "USD" => "$", "EUR" => "€", "GBP" => "£", "JPY" => "¥",
            "AUD" => "A$", "BRL" => "R$", "CAD" => "CA$", "CNY" => "CN¥",
            "HKD" => "HK$", "ILS" => "₪", "INR" => "₹", "KRW" => "₩",
            "MXN" => "MX$", "NZD" => "NZ$", "PHP" => "₱", "SAR" => "⃁",
            "TWD" => "NT$", "VND" => "₫", "XAF" => "FCFA\u00a0", "XCD" => "EC$",
            "XCG" => "Cg.\u00a0", "XOF" => "F\u202fCFA\u00a0", "XPF" => "CFPF\u00a0", "XXX" => "¤",
            _ => code + "\u00a0",
        };
        var digits = compact ? 0 : code switch
        {
            "ADP" or "AFN" or "ALL" or "BIF" or "BYR" or "CLP" or "COP" or "DJF" or "ESP" or "GNF" or "HUF"
                or "IDR" or "IQD" or "IRR" or "ISK" or "ITL" or "JPY" or "KMF" or "KPW" or "KRW" or "LAK" or "LBP"
                or "LUF" or "MGA" or "MGF" or "MMK" or "MRO" or "PKR" or "PYG" or "RSD" or "RWF" or "SLL" or "SOS"
                or "STD" or "SYP" or "TMM" or "TRL" or "UGX" or "UYI" or "VND" or "VUV" or "XAF" or "XOF"
                or "XPF" or "YER" or "ZMK" or "ZWD" => 0,
            "BHD" or "JOD" or "KWD" or "LYD" or "OMR" or "TND" => 3,
            "CLF" or "UYW" => 4,
            _ => 2,
        };
        var rounded = decimal.Round(decimal.Abs(amount), digits, MidpointRounding.ToEven);
        return (minor < 0 ? "-" : "") + symbol + rounded.ToString("N" + digits, CultureInfo.InvariantCulture);
    }
}

/// <summary>One saved limit reset of the account.</summary>
public sealed record LimitReset(string Id, string Label, int Left, DateTimeOffset? ExpiresAt, bool UsableNow);

public sealed record UsageSnapshot
{
    public Seq<LimitInfo> Limits { get; }
    public SpendInfo? Spend { get; }
    public DateTimeOffset FetchedAt { get; }
    public int WorstPercent { get; }
    public Severity WorstSeverity { get; }
    public Seq<LimitReset> Resets { get; init; } = [];
    public string? Plan { get; init; }
    public string? CreditsLeft { get; init; }
    public bool? RoomOutsideLimits { get; init; }
    public Seq<string> Notes { get; init; } = [];

    public UsageSnapshot(IEnumerable<LimitInfo> limits, SpendInfo? spend, DateTimeOffset fetchedAt)
    {
        Limits = limits.ToSeq();
        Spend = spend;
        FetchedAt = fetchedAt;
        var worst = Limits.Append(Spend?.AsLimit).MaxBy(limit => (limit?.Percent ?? 0, limit?.Severity ?? Severity.Normal));
        WorstPercent = worst?.Percent ?? 0;
        WorstSeverity = worst?.Severity ?? Severity.Normal;
    }

    /// <summary>The windows that stop all work when they are full.</summary>
    public static bool IsBlocking(string kind) => kind is "session" or "weekly_all" or "monthly";
    public int? BlockingPercent => Limits.Where(l => IsBlocking(l.Kind)).Max(l => (int?)l.Percent);
    public Seq<LimitInfo> CompactLimits
    {
        get
        {
            LimitInfo?[] picked =
            [
                Limits.FirstOrDefault(l => l.Kind is "session" or "five_hour"),
                Limits.FirstOrDefault(l => l.Kind is "weekly_all" or "seven_day"),
                Limits.FirstOrDefault(l => l.Kind == "monthly"),
                Limits.Where(l => l.Kind == "weekly_scoped").MaxBy(l => l.Percent),
            ];
            var others = Limits.Where(l => l.Kind is not ("session" or "five_hour" or "weekly_all" or "seven_day"
                or "monthly" or "weekly_scoped" or "spend")).OrderBy(l => l.Kind == "code_review" ? 0 : 1);
            return picked.OfType<LimitInfo>().Concat(others).Take(3).ToSeq();
        }
    }

    /// <summary>Claude's answer. Throws <see cref="UsageException"/> (Decode).</summary>
    public static UsageSnapshot DecodeClaude(ReadOnlySpan<byte> json, DateTimeOffset fetchedAt)
    {
        if (Json.Parse(json) is not JsonObject root) throw new UsageException(UsageFault.Decode);
        try
        {
            var limits = ObjectArray(Json.At(root, "limits")) is { } rawLimits
                ? rawLimits.Cast<JsonObject>().Where(l => Json.Str(l, "kind") is not null).Select(l => ReadLimit(l, fetchedAt))
                : FallbackWindows(root, fetchedAt);
            return new UsageSnapshot(limits, ReadSpend(Json.Obj(root, "spend")), fetchedAt)
            {
                Resets = ReadResets(Json.Obj(root, "cedar_ember")),
            };
        }
        catch (ArgumentException) { throw new UsageException(UsageFault.Decode); }
    }

    private static LimitInfo ReadLimit(JsonObject obj, DateTimeOffset now) =>
        new(Json.Str(obj, "kind")!, Json.Rounded(Json.Num(obj, "percent") ?? 0), ReadSeverity(obj),
            Future(ServiceDate(Json.At(obj, "resets_at")), now),
            Json.Str(Json.Obj(Json.Obj(obj, "scope"), "model"), "display_name"),
            Json.Bool(obj, "is_active") ?? false, Json.Str(obj, "group"));

    private static IEnumerable<LimitInfo> FallbackWindows(JsonObject root, DateTimeOffset now)
    {
        foreach (var (key, value) in root.OrderBy(pair => pair.Key, StringComparer.Ordinal))
        {
            if (value is not JsonObject obj || Json.Num(obj, "utilization") is not { } utilization
                || !StoredJson.Contains(obj, "resets_at")) continue;
            yield return new LimitInfo(key, Json.Rounded(utilization),
                resetsAt: Future(ServiceDate(Json.At(obj, "resets_at")), now), isActive: false);
        }
    }

    private static SpendInfo? ReadSpend(JsonObject? obj)
    {
        if (obj is null) return null;
        var used = Json.Obj(obj, "used");
        var limit = Json.Obj(obj, "limit");
        return new SpendInfo(long.CreateSaturating(Json.Num(used, "amount_minor") ?? 0),
            Json.Num(limit, "amount_minor") is { } amount ? long.CreateSaturating(amount) : null,
            int.CreateSaturating(Json.Num(used, "exponent") ?? 2), Json.Str(used, "currency") ?? "USD",
            Json.Rounded(Json.Num(obj, "percent") ?? 0), ReadSeverity(obj), Json.Bool(obj, "enabled") ?? false,
            Json.Str(obj, "disabled_reason"));
    }

    private static Seq<LimitReset> ReadResets(JsonObject? obj)
    {
        if (ObjectArray(Json.At(obj, "grants")) is not { } grants) return [];
        var resets = new List<LimitReset>();
        foreach (var grant in grants)
        {
            var left = int.CreateSaturating(Json.Num(grant, "resets_left") ?? 0);
            if (left <= 0 || Json.Str(grant, "id") is not { } id) continue;
            resets.Add(new LimitReset(id, Json.Str(grant, "label") ?? "Limit reset", left,
                ServiceDate(Json.At(grant, "ends_at")), Json.Bool(grant, "usable_now") == true && Json.Bool(grant, "paused") != true));
        }
        return resets.OrderBy(reset => reset.ExpiresAt ?? DateTimeOffset.MaxValue).ToSeq();
    }

    private static Severity ReadSeverity(JsonObject obj) => Names.Parse<Severity>(Json.Str(obj, "severity")) ?? Severity.Normal;

    internal static DateTimeOffset? Future(DateTimeOffset? date, DateTimeOffset now) => date > now ? date : null;

    internal static DateTimeOffset? ServiceDate(JsonNode? node)
    {
        if (Json.Str(node) is not { } text) return null;
        var match = Regex.Match(text, @"^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\.[0-9]{1,3}[0-9]*)?(Z|z|[+-][0-9]{2}(?::?[0-9]{2})?)");
        if (!match.Success) return null;
        var fraction = match.Groups[2].Value;
        var zone = match.Groups[3].Value;
        zone = zone.Length switch
        {
            1 => "Z",
            3 => zone + ":00",
            5 => zone.Insert(3, ":"),
            _ => zone,
        };
        // Foundation's ISO formatter keeps milliseconds.
        return Json.IsoDate(JsonValue.Create(match.Groups[1].Value + fraction[..Math.Min(4, fraction.Length)] + zone));
    }

    internal static JsonArray? ObjectArray(JsonNode? node) => node is JsonArray array && array.All(item => item is JsonObject) ? array : null;

    internal static IEnumerable<LimitInfo> FullestById(IEnumerable<LimitInfo> limits) =>
        limits.GroupBy(l => l.Id).Select(group => group.MaxBy(l => l.Percent)!);

    public static Severity Graded(int percent) => percent >= 95 ? Severity.Critical : percent >= 75 ? Severity.Warning : Severity.Normal;
}

/// <summary>What is known about an account now.</summary>
public abstract record AccountState
{
    public sealed record Idle : AccountState;
    public sealed record Ok(UsageSnapshot Snapshot) : AccountState;
    /// <summary>The last good numbers and the latest failure.</summary>
    public sealed record Stale(UsageSnapshot Snapshot, string Error) : AccountState;
    public sealed record NotLoggedIn : AccountState;
    /// <summary>The Mac's "keychain denied": our own secret file cannot be decrypted, or another program's file cannot be opened.</summary>
    public sealed record Denied : AccountState;
    /// <summary>Another program's sign-in ran out.</summary>
    public sealed record NeedsReauth : AccountState;
    /// <summary>Our own sign-in ran out.</summary>
    public sealed record NeedsSignIn : AccountState;
    public sealed record RateLimited(DateTimeOffset Until) : AccountState;
    public sealed record Failed(string Message) : AccountState;
    private AccountState() { }

    public UsageSnapshot? Numbers => this switch { Ok o => o.Snapshot, Stale s => s.Snapshot, _ => null };
}

public static class Pace
{
    /// <summary>0…1: where an even burn would be now. null without a window length.</summary>
    public static double? Fraction(DateTimeOffset resetsAt, TimeSpan windowLength, DateTimeOffset now) =>
        windowLength > TimeSpan.Zero ? Math.Clamp(1 + (now - resetsAt).TotalSeconds / windowLength.TotalSeconds, 0, 1) : null;
}
