import Foundation

/// Hides secrets in text before it leaves this Mac or is written to disk (the idea of OpenJarvis's
/// BoundaryGuard). Each secret becomes a typed placeholder such as `[redacted: api key]`; for a
/// `password=...` style assignment only the value goes, so the text still reads. Pure and
/// deterministic. Built to leave ordinary words, git SHAs, UUIDs and file paths alone: every rule
/// needs a vendor prefix, a key name, or (for card numbers) a Luhn-valid run of digits.
public enum SecretRedactor {
    public static func placeholder(_ kind: String) -> String { "[redacted: \(kind)]" }

    /// The text with every secret replaced, and how many were replaced.
    public static func redact(_ text: String) -> (text: String, count: Int) {
        guard !text.isEmpty else { return (text, 0) }
        var out = text
        var count = 0
        for rule in rules {
            let ns = out as NSString
            let matches = rule.regex.matches(in: out, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let result = NSMutableString(string: out)
            for m in matches.reversed() {
                guard let replacement = rule.replace(m, ns) else { continue }
                result.replaceCharacters(in: m.range, with: replacement)
                count += 1
            }
            out = result as String
        }
        return (out, count)
    }

    /// Just the redacted text.
    public static func clean(_ text: String) -> String { redact(text).text }

    // MARK: Rules

    struct Rule {
        let regex: NSRegularExpression
        /// The replacement for one match, or nil to leave it (a digit run that fails Luhn).
        let replace: (NSTextCheckingResult, NSString) -> String?
    }

    /// The whole match becomes `[redacted: kind]`.
    static func whole(_ pattern: String, _ kind: String, options: NSRegularExpression.Options = []) -> Rule {
        Rule(regex: try! NSRegularExpression(pattern: pattern, options: options)) { _, _ in placeholder(kind) }
    }

    /// Group 1 is kept (the key name or header), the rest becomes `[redacted: kind]`.
    static func keepPrefix(_ pattern: String, _ kind: String, options: NSRegularExpression.Options = []) -> Rule {
        Rule(regex: try! NSRegularExpression(pattern: pattern, options: options)) { m, s in
            s.substring(with: m.range(at: 1)) + placeholder(kind)
        }
    }

    /// Most specific first: a PEM block or a JWT is replaced whole before any rule can nibble at it.
    static let rules: [Rule] = [
        whole(#"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----[\s\S]*?-----END (?:[A-Z0-9]+ )*PRIVATE KEY-----"#, "private key"),
        whole(#"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#, "jwt"),
        keepPrefix(#"(\bauthorization\s*:\s*bearer\s+)[A-Za-z0-9._~+/=-]{8,}"#, "bearer token", options: .caseInsensitive),
        whole(#"\bsk-ant-[A-Za-z0-9_-]{20,}"#, "api key"),
        // OpenAI style; a key always has a digit, which keeps long hyphenated slugs ("sk-some-long-name") out
        whole(#"\bsk-(?=[A-Za-z_-]*[0-9])[A-Za-z0-9_-]{20,}"#, "api key"),
        whole(#"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}\b"#, "github token"),
        whole(#"\bgithub_pat_[A-Za-z0-9_]{22,}"#, "github token"),
        whole(#"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#, "aws key"),
        whole(#"\bxox[abprs]-[A-Za-z0-9-]{10,}"#, "slack token"),
        whole(#"\bAIza[0-9A-Za-z_-]{35}(?![0-9A-Za-z_-])"#, "google api key"),
        // password=..., "client_secret": "...", GITHUB_TOKEN=...: the key must END with the keyword, so
        // max_tokens: 100 or password_hash stay; the value stops at a quote, space, & , or ;
        Rule(regex: try! NSRegularExpression(
            pattern: #"(?i)\b([A-Za-z0-9_.-]*?(?:password|passwd|passphrase|secret|token|api[_-]?key|access[_-]?key|private[_-]?key)["']?\s*[:=]\s*)(["']?)(?!\[redacted)([^\s"'`,;&]+)"#)) { m, s in
            let quote = s.substring(with: m.range(at: 2))
            return s.substring(with: m.range(at: 1)) + quote + placeholder("secret") // a closing quote stays as it was
        },
        // https://user:password@host: the user name stays, the password goes
        Rule(regex: try! NSRegularExpression(pattern: #"(?i)(\b[a-z][a-z0-9+.-]*://[^\s:/@]+:)(?!\[redacted)[^\s@/]+(@)"#)) { m, s in
            s.substring(with: m.range(at: 1)) + placeholder("password") + "@"
        },
        // 13–19 digits, spaces or dashes allowed, a card network's first digit (2–6, which leaves
        // millisecond timestamps out), not glued to letters or more digits, and Luhn-valid
        Rule(regex: try! NSRegularExpression(pattern: #"(?<![\w-])[2-6](?:[ -]?\d){12,18}(?![\w-])"#)) { m, s in
            let digits = s.substring(with: m.range).filter(\.isNumber)
            return (13...19).contains(digits.count) && luhn(digits) ? placeholder("card number") : nil
        },
    ]

    /// The Luhn checksum every payment card number satisfies.
    public static func luhn(_ digits: String) -> Bool {
        let values = digits.compactMap(\.wholeNumberValue)
        guard values.count == digits.count, values.count >= 2 else { return false }
        var sum = 0
        for (i, d) in values.reversed().enumerated() {
            if i % 2 == 1 {
                let doubled = d * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += d
            }
        }
        return sum % 10 == 0
    }
}
