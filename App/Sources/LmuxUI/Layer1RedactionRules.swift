import Foundation

extension Layer1RegexRedactor {
    struct InputFlags {
        var hasAt = false
        var hasColon = false
        var hasDoubleColon = false
        var hasDot = false
        var hasDigit = false
        var hasSlash = false
        var hasBeginPEM = false

        init(_ text: String) {
            var prev: UInt8 = 0
            for byte in text.utf8 {
                switch byte {
                case 64: hasAt = true                       // @
                case 58:                                    // :
                    if prev == 58 { hasDoubleColon = true }
                    hasColon = true
                case 46: hasDot = true                      // .
                case 47: hasSlash = true                    // /
                case 48...57: hasDigit = true               // 0-9
                case 45:                                    // -
                    if prev == 45 { hasBeginPEM = true }
                default: break
                }
                prev = byte
            }
        }
    }

    struct Rule {
        let regex: NSRegularExpression
        let placeholder: String
        let captureGroup: Int
        let requires: ((InputFlags) -> Bool)?
        let validator: ((Substring) -> Bool)?

        init(_ pattern: String, placeholder: String, options: NSRegularExpression.Options = [],
             captureGroup: Int = 0, requires: ((InputFlags) -> Bool)? = nil,
             validator: ((Substring) -> Bool)? = nil) {
            self.regex = try! NSRegularExpression(pattern: pattern, options: options)
            self.placeholder = placeholder
            self.captureGroup = captureGroup
            self.requires = requires
            self.validator = validator
        }
    }

    // Ordered structurally (longest/highest-specificity first). Patterns use bounded quantifiers
    // and non-nested character classes to remain linear-time on 1 MiB untrusted PTY input.
    static let rules: [Rule] = [
        // Webhook URLs (Slack, Discord, Microsoft Teams)
        Rule(#"https://(?:hooks\.slack\.com/services/[A-Za-z0-9/_\-]{10,120}|(?:ptb\.|canary\.)?discord(?:app)?\.com/api/webhooks/[0-9]{10,30}/[A-Za-z0-9_\-]{16,120}|[A-Za-z0-9\-]+\.webhook\.office\.com/webhookb2/[A-Za-z0-9\-@/]{16,200})"#,
             placeholder: "[REDACTED_WEBHOOK]", options: [.caseInsensitive],
             requires: { $0.hasColon && $0.hasSlash && $0.hasDot }),
        // JWT (3 dot-separated base64url segments starting with eyJ)
        Rule(#"\beyJ[A-Za-z0-9_\-]{4,2048}\.[A-Za-z0-9_\-]{4,4096}\.[A-Za-z0-9_\-]{4,1024}\b"#,
             placeholder: "[REDACTED_JWT]",
             requires: { $0.hasDot }),
        // Cloud / SaaS API keys (no pre-filter: valid keys may be letter-only without digits or "--")
        Rule(#"\b(?:sk-ant-[A-Za-z0-9_\-]{16,200}|sk-(?:proj-|live-|test-)?[A-Za-z0-9_\-]{20,200}|AKIA[0-9A-Z]{16}|ASIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{20,200}|github_pat_[A-Za-z0-9_]{20,255}|xox[baprs]-[A-Za-z0-9\-]{10,200}|AIza[0-9A-Za-z_\-]{30,50})\b"#,
             placeholder: "[REDACTED_API_KEY]"),
        // Case-insensitive HTTP Authorization header (line-start or inline e.g. curl -H "Authorization: Bearer ...")
        Rule(#"\bauthorization\s*:\s*([^\r\n"'`]{6,512})"#,
             placeholder: "[REDACTED_AUTH_HEADER]", options: [.caseInsensitive], captureGroup: 1,
             requires: { $0.hasColon }),
        // Case-insensitive Cookie / Set-Cookie header values
        Rule(#"\b(?:set-)?cookie\s*:\s*([^\r\n"'`]{4,1024})"#,
             placeholder: "[REDACTED_COOKIE]", options: [.caseInsensitive], captureGroup: 1,
             requires: { $0.hasColon }),
        // Email address
        Rule(#"\b[A-Za-z0-9._%+\-]{1,64}@[A-Za-z0-9\-]{1,63}(?:\.[A-Za-z0-9\-]{1,63}){1,6}\b"#,
             placeholder: "[REDACTED_EMAIL]",
             requires: { $0.hasAt && $0.hasDot }),
        // Full IPv6 address (8 colon-separated hex groups; avoids matching 12:34:56 or Foo::Bar)
        Rule(#"(?<![0-9A-Za-z:])(?:[0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}(?![0-9A-Za-z:])"#,
             placeholder: "[REDACTED_IP]",
             requires: { $0.hasColon && $0.hasDigit }),
        // Compressed IPv6 address containing :: where both sides are valid hex groups (avoids Foo::Bar::baz)
        Rule(#"(?<![0-9A-Za-z:_])(?:[0-9A-Fa-f]{1,4}:){1,6}:(?:[0-9A-Fa-f]{1,4}:){0,5}[0-9A-Fa-f]{1,4}(?![0-9A-Za-z:_])"#,
             placeholder: "[REDACTED_IP]",
             requires: { $0.hasDoubleColon && $0.hasDigit },
             validator: { isValidIPv6(String($0)) }),
        // IPv4 address (each octet 0..255)
        Rule(#"(?<![0-9.])(?:(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(?![0-9.])"#,
             placeholder: "[REDACTED_IP]",
             requires: { $0.hasDot && $0.hasDigit }),
        // Credit card (13..19 digits with optional single space/hyphen separators, Luhn validated)
        Rule(#"(?<![0-9A-Za-z])(?:[0-9][ \-]?){12,18}[0-9](?![0-9A-Za-z])"#,
             placeholder: "[REDACTED_CARD]",
             requires: { $0.hasDigit },
             validator: { isValidLuhnCard(String($0)) }),
        // Taiwan National ID (1 uppercase letter + 1/2/8/9 + 8 digits)
        Rule(#"(?<![A-Za-z0-9])[A-Z][1289][0-9]{8}(?![A-Za-z0-9])"#,
             placeholder: "[REDACTED_TW_ID]",
             requires: { $0.hasDigit }),
        // Taiwan mobile phone (09xx-xxx-xxx or +8869xxxxxxxx)
        Rule(#"(?<![0-9])(?:\+886[\- ]?9|09)[0-9]{2}[\- ]?[0-9]{3}[\- ]?[0-9]{3}(?![0-9])"#,
             placeholder: "[REDACTED_PHONE]",
             requires: { $0.hasDigit }),
    ]

    static func isValidLuhnCard(_ raw: String) -> Bool {
        let digits = raw.utf8.compactMap { byte -> Int? in
            (byte >= 48 && byte <= 57) ? Int(byte - 48) : nil
        }
        guard digits.count >= 13, digits.count <= 19 else { return false }
        var sum = 0
        for (idx, digit) in digits.reversed().enumerated() {
            if idx % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    static func isValidIPv6(_ raw: String) -> Bool {
        let halves = raw.components(separatedBy: "::")
        guard halves.count == 2 else { return false }
        let left = halves[0].isEmpty ? [] : halves[0].split(separator: ":")
        let right = halves[1].isEmpty ? [] : halves[1].split(separator: ":")
        guard left.count + right.count < 8 else { return false }
        let groups = left + right
        return groups.contains { group in group.contains { $0.isNumber } }
    }
}
