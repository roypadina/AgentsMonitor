namespace AgentsMonitor;

internal static class AnthropicPricing
{
    internal sealed record Tokens(double Input, double Output, double CacheRead, double CacheWrite5m, double CacheWrite1h);

    // Match longer prefixes before their model families.
    private static readonly (string Prefix, double Input, double Output, double CacheRead)[] Rates =
    [
        ("claude-fable-5-2", 8, 40, 0.20),
        ("claude-mythos-5-2", 8, 40, 0.20),
        ("claude-fable-5-1", 10, 50, 0.25),
        ("claude-mythos-5-1", 10, 50, 0.25),
        ("claude-fable-5", 10, 50, 1.00),
        ("claude-mythos-5", 10, 50, 1.00),
        ("claude-opus-5-5", 4, 20, 0.20),
        ("claude-opus-", 5, 25, 0.50),
        ("claude-sonnet-5-5", 2, 10, 0.10),
        ("claude-sonnet-5", 2, 10, 0.20),
        ("claude-sonnet-4", 3, 15, 0.30),
        ("claude-haiku-5-5", 0.10, 0.50, 0.01),
        ("claude-haiku-4", 1, 5, 0.10)
    ];

    // List prices are USD per million tokens. Unknown models use the Opus 4.x rate.
    internal static double Usd(Tokens tokens, string model, bool fast)
    {
        var (_, input, output, cacheRead) = Rates.FirstOrDefault(
            rate => model.StartsWith(rate.Prefix, StringComparison.Ordinal), ("", 5, 25, 0.50));
        var perMillion = tokens.Input * input + tokens.Output * output + tokens.CacheRead * cacheRead
            + tokens.CacheWrite5m * input * 1.25 + tokens.CacheWrite1h * input * 2;
        return perMillion / 1_000_000 * (fast ? 2 : 1);
    }
}
