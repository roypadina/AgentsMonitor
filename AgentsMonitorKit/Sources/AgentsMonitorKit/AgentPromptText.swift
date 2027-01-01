// Kit file: no app types, the same bytes in every app that has Copy for Agent
// (finalize-app-release/references/agent-prompt-kit, with its tests). Change it there.
import Foundation

/// The parts of a Copy for Agent prompt that must be right in every app: text from outside stays data, secrets and sign-in
/// codes stay out, and nothing from outside reaches a command line unquoted.
public enum AgentPromptText {
    /// One line for `"…"`: no line breaks, control or invisible characters, no quotes that could end it, at most `max`.
    public static func quoted(_ text: String, max: Int = 120) -> String {
        let line = oneLine(text, max: max + 1)
        let safe = String(String.UnicodeScalarView(line.unicodeScalars.map { "\"“”„‟«»`".unicodeScalars.contains($0) ? "'" : $0 }))
        return safe.count > max ? String(safe.prefix(max - 1)) + "…" : safe
    }

    /// Several lines, each after `| `, so that none can pass for a line of the prompt. At most `max` characters and `lines` lines.
    public static func block(_ text: String, max: Int = 1_500, lines: Int = 30) -> String {
        let all = breaks(String(text.prefix(limit))).split(separator: "\n").map { oneLine(String($0), max: max + 1) }.filter { !$0.isEmpty }
        var out: [String] = [], left = max
        for line in all.prefix(lines) where left > 0 {
            out.append("| " + line.prefix(left))
            left -= line.count
        }
        return (out + (left < 0 || all.count > out.count ? ["| … (cut)"] : [])).joined(separator: "\n")
    }

    /// For a shell line of zsh, bash or sh.
    public static func shellQuoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Tokens, keys and passwords become `[removed]`. A safety net: never copy a field that is meant to hold one.
    public static func withoutSecrets(_ text: String) -> String {
        secrets.reduce(visible(text)) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: [.regularExpression, .caseInsensitive]) }
    }

    /// A sign-in code, or so close to one that its text must not be copied. Wrong the safe way: an order number beside "code" counts.
    public static func looksLikeSignInCode(_ text: String) -> Bool {
        func has(_ pattern: String, in text: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        let plain = visible(text)
            .replacingOccurrences(of: #"\b\d{4}-\d\d-\d\d\b|\b\d{1,2}:\d\d(:\d\d)?\b"#, with: " ", options: .regularExpression)  // dates, times
            .replacingOccurrences(of: #"\b(exit|error|status|return|response|http)[ -]?code\b"#, with: " ", options: [.regularExpression, .caseInsensitive])
        if has(#"^\s*\d(?:[ -]?\d){3,7}\s*$"#, in: plain) { return true }
        let number = #"(?<!\d)\d(?:[ -]?\d){3,7}(?!\d)"#, mixed = #"\b(?=[A-Z0-9-]{0,16}\d)(?=[A-Z0-9-]{0,16}[A-Z])[A-Z0-9]{2,8}(?:-[A-Z0-9]{2,8})?\b"#
        if has(codeWords, in: plain), has(number, in: plain) || plain.range(of: mixed, options: .regularExpression) != nil { return true }
        return has(signInWords, in: plain) && has(#"(?<!\d)(?<!\d\.)\d{3}[ -]?\d{3}(?!\d|\.\d)"#, in: plain)
    }

    private static let codeWords = #"\b(code|passcode|otp|pin|2fa|mfa|tan|verification|one[- ]time|código|codice|kod)\b|קוד|אימות|חד[- ]פעמי|验证码|驗證碼|校验码|动态码|код|コード|코드"#
    private static let signInWords = #"\b(sign(ing)?[- ]?in|log(ging)?[- ]?in|verify|confirm|authenticate)\b|התחבר|כניסה|登录|登入"#

    /// Pattern, replacement; read without letter case. No open-ended repeat before a word that may be missing: long text would take seconds.
    private static let secrets: [(String, String)] = [
        (#"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|\z)"#, "[removed]"),
        (#"(?<=://)(?!git@)[^/\s@]+@"#, "[removed]@"),  // https://name:token@host
        (#"([?&][\w.-]{0,40}(?:key|token|secret|password|pwd|auth|sig|signature|code)=)[^\s&#"']+"#, "$1[removed]"),  // in a web address
        (#"((?:password|passwd|pwd|passphrase|token|secret|api[-_ ]?key|access[-_]?key|authorization|סיסמ[הא]|密码|密碼)[\w-]{0,40}["']?\s{0,8}[:=：]\s{0,8})(?:(?:bearer|basic)\s+)?(?!\[removed\])("[^"]*"|'[^']*'|\S+)"#, "$1[removed]"),
        (#"\b(bearer|basic)\s+[\w.~+/=-]{16,}"#, "$1 [removed]"),
        (#"\b(gh[pousr]_\w{16,}|github_pat_\w{20,}|glpat-[\w-]{16,}|(?:sk|rk|pk)[-_][\w-]{16,}|xox[a-z]-[\w-]{10,}|tk_\w{16,}|npm_\w{20,}|AKIA[0-9A-Z]{16}|AIza[\w-]{30,}|eyJ[\w-]{10,}\.[\w-]{10,}(?:\.[\w-]*)?)"#, "[removed]"),
    ]

    private static func breaks(_ text: String) -> String {
        text.replacingOccurrences(of: #"\r\n|[\r\u000B\u000C\u0085\u2028\u2029]"#, with: "\n", options: .regularExpression)
    }

    private static func oneLine(_ text: String, max: Int) -> String {
        var out = String.UnicodeScalarView()
        for s in breaks(text).unicodeScalars where !isInvisible(s) { out.append(s.value < 0x20 || (0x7F...0x9F).contains(s.value) ? " " : s) }
        return String(String(out).trimmingCharacters(in: .whitespaces).prefix(max))
    }

    /// No prompt needs more of a text, and a click must not wait for a megabyte of it.
    private static let limit = 20_000

    private static func visible(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.prefix(limit).filter { !isInvisible($0) }))
    }

    /// Shows nothing but a model reads it: text direction, zero width, Unicode tags, fillers.
    private static func isInvisible(_ s: Unicode.Scalar) -> Bool {
        s.properties.generalCategory == .format || s.properties.isDefaultIgnorableCodePoint
    }
}
