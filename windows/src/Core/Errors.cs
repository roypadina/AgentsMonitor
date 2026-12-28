namespace AgentsMonitor;

public enum CredentialFault
{
    /// <summary>No sign-in there.</summary>
    NotFound,
    /// <summary>Our own secret file cannot be decrypted, or another program's file cannot be opened.</summary>
    Denied,
    /// <summary>There, but not readable as a sign-in.</summary>
    BadPayload,
    /// <summary>The renewal of an own login was refused or did not come through (`Status`, -1 without an answer).</summary>
    RefreshFailed,
}

public sealed class CredentialException(CredentialFault fault, int status = 0) : Exception(fault.ToString())
{
    public CredentialFault Fault { get; } = fault;
    public int Status { get; } = status;
}

/// <summary>Anthropic asked us to wait: the numbers saved before that, and when asking goes on.</summary>
public sealed class ParkedException(UsageSnapshot last, DateTimeOffset until) : Exception("parked")
{
    public UsageSnapshot Last { get; } = last;
    public DateTimeOffset Until { get; } = until;
}

public enum UsageFault { Unauthorized, Forbidden, RateLimited, Http, Transport, Decode }

/// <summary>A usage check that failed. `Detail`: a short reason ("timed out") for Transport, for the log only for Decode. Never a token or an answer's body.</summary>
public sealed class UsageException(UsageFault fault, int status = 0, string detail = "") : Exception(fault.ToString())
{
    public UsageFault Fault { get; } = fault;
    public int Status { get; } = status;
    public string Detail { get; } = detail;

    /// <summary>The account row's error line, in plain words. `company` runs the endpoint ("Anthropic", "OpenAI").</summary>
    public string Words(string company) => Fault switch
    {
        UsageFault.Unauthorized => $"{company} rejected the login",
        UsageFault.Forbidden => $"{company} says this key can't do that",
        UsageFault.RateLimited => $"{company} is limiting usage checks",
        UsageFault.Http when Status >= 500 => $"{company}'s servers are having problems",
        UsageFault.Http => $"{company} didn't accept the usage check",
        UsageFault.Transport => $"Can't reach {company}: {Detail}",
        _ => $"{company} sent usage data this version can't read",
    };
}
