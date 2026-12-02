import Foundation

/// List prices (USD per million tokens) used to estimate recent spend from token counts, which the
/// cost report doesn't have yet. Source: Anthropic's model table, 2026-11. An estimate: discounts,
/// credits and web-search fees are not applied, and an unknown model (retired Opus before 4.5, every 3.x)
/// is priced like Opus 4.x.
/// shortcut: Haiku 5.5's long-prompt rate (>100K: $0.50/$2.50) and Batch discounts are not applied; upgrade if those show up.
public enum AnthropicPricing {
    public struct Tokens {
        var input, output, cacheRead, cacheWrite5m, cacheWrite1h: Double
    }

    struct Rate { let input, output, cacheRead: Double }

    /// Longest prefix first: `claude-opus-5-5` before `claude-opus-5`.
    static let rates: [(prefix: String, rate: Rate)] = [
        ("claude-fable-5-2", Rate(input: 8, output: 40, cacheRead: 0.20)),
        ("claude-mythos-5-2", Rate(input: 8, output: 40, cacheRead: 0.20)),
        ("claude-fable-5-1", Rate(input: 10, output: 50, cacheRead: 0.25)),
        ("claude-mythos-5-1", Rate(input: 10, output: 50, cacheRead: 0.25)),
        ("claude-fable-5", Rate(input: 10, output: 50, cacheRead: 1.00)),
        ("claude-mythos-5", Rate(input: 10, output: 50, cacheRead: 1.00)),
        ("claude-opus-5-5", Rate(input: 4, output: 20, cacheRead: 0.20)),
        ("claude-opus-", Rate(input: 5, output: 25, cacheRead: 0.50)),
        ("claude-sonnet-5-5", Rate(input: 2, output: 10, cacheRead: 0.10)),
        ("claude-sonnet-5", Rate(input: 2, output: 10, cacheRead: 0.20)),
        ("claude-sonnet-4", Rate(input: 3, output: 15, cacheRead: 0.30)),
        ("claude-haiku-5-5", Rate(input: 0.10, output: 0.50, cacheRead: 0.01)),
        ("claude-haiku-4", Rate(input: 1, output: 5, cacheRead: 0.10)),
    ]
    static let fallback = Rate(input: 5, output: 25, cacheRead: 0.50)

    /// Cache writes: 5-minute 1.25× input, 1-hour 2× input. Fast mode bills 2× on every token type.
    public static func usd(_ t: Tokens, model: String, fast: Bool) -> Double {
        let r = rates.first { model.hasPrefix($0.prefix) }?.rate ?? fallback
        let perM = t.input * r.input + t.output * r.output + t.cacheRead * r.cacheRead
            + t.cacheWrite5m * r.input * 1.25 + t.cacheWrite1h * r.input * 2
        return perM / 1_000_000 * (fast ? 2 : 1)
    }
}
