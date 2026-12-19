import Foundation

public struct Layer1Output: Sendable, Equatable {
    public let finalText: String
    public let llmText: String
    public let hitCount: Int
    public let protectedRanges: [Range<String.Index>]

    public init(finalText: String, llmText: String, hitCount: Int, protectedRanges: [Range<String.Index>]) {
        self.finalText = finalText
        self.llmText = llmText
        self.hitCount = hitCount
        self.protectedRanges = protectedRanges
    }
}

public enum Layer1RegexRedactor {
    private struct InputFlags {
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

    private struct Rule {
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

    private struct MatchInterval {
        let start: Int
        let end: Int
        let placeholder: String
    }

    // Ordered structurally (longest/highest-specificity first). Patterns use bounded quantifiers
    // and non-nested character classes to remain linear-time on 1 MiB untrusted PTY input.
    private static let rules: [Rule] = [
        // Webhook URLs (Slack, Discord, Microsoft Teams)
        Rule(#"https://(?:hooks\.slack\.com/services/[A-Za-z0-9/_\-]{10,120}|(?:ptb\.|canary\.)?discord(?:app)?\.com/api/webhooks/[0-9]{10,30}/[A-Za-z0-9_\-]{16,120}|[A-Za-z0-9\-]+\.webhook\.office\.com/webhookb2/[A-Za-z0-9\-@/]{16,200})"#,
             placeholder: "[REDACTED_WEBHOOK]", options: [.caseInsensitive],
             requires: { $0.hasColon && $0.hasSlash && $0.hasDot }),
        // JWT (3 dot-separated base64url segments starting with eyJ)
        Rule(#"\beyJ[A-Za-z0-9_\-]{4,2048}\.[A-Za-z0-9_\-]{4,4096}\.[A-Za-z0-9_\-]{4,1024}\b"#,
             placeholder: "[REDACTED_JWT]",
             requires: { $0.hasDot }),
        // Cloud / SaaS API keys
        Rule(#"\b(?:sk-ant-[A-Za-z0-9_\-]{16,200}|sk-(?:proj-|live-|test-)?[A-Za-z0-9_\-]{20,200}|AKIA[0-9A-Z]{16}|ASIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{20,200}|github_pat_[A-Za-z0-9_]{20,255}|xox[baprs]-[A-Za-z0-9\-]{10,200}|AIza[0-9A-Za-z_\-]{30,50})\b"#,
             placeholder: "[REDACTED_API_KEY]",
             requires: { $0.hasDigit || $0.hasBeginPEM }),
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

    private static let pemBeginPrefix = "-----BEGIN "
    private static let pemEndPrefix = "-----END "
    private static let pemPrivateSuffix = "PRIVATE KEY-----"

    public static func redact(_ text: String, env: LocalEnvironmentSnapshot = .current()) -> Layer1Output {
        guard !text.isEmpty else {
            return Layer1Output(finalText: "", llmText: "", hitCount: 0, protectedRanges: [])
        }
        let flags = InputFlags(text)
        let nsText = text as NSString
        let fullLength = nsText.length
        var intervals: [MatchInterval] = []

        // 1. Linear-time PEM/SSH private key scanner (supports truncated blocks without END footer).
        if flags.hasBeginPEM {
            intervals.append(contentsOf: findPEMPrivateKeys(in: nsText))
        }

        // 2. Deterministic regex rules.
        let fullRange = NSRange(location: 0, length: fullLength)
        for rule in rules {
            if let requires = rule.requires, !requires(flags) { continue }
            rule.regex.enumerateMatches(in: text, options: [], range: fullRange) { match, _, _ in
                guard let match else { return }
                let nsRange = match.range(at: rule.captureGroup)
                guard nsRange.location != NSNotFound, nsRange.length > 0 else { return }
                if let validator = rule.validator, let swiftRange = Range(nsRange, in: text) {
                    guard validator(text[swiftRange]) else { return }
                }
                intervals.append(MatchInterval(start: nsRange.location, end: nsRange.location + nsRange.length,
                                               placeholder: rule.placeholder))
            }
        }

        // 3. Local environment literals: longest-first ($HOME before $USER, kubeContext literal).
        intervals.append(contentsOf: findLocalEnvMatches(in: nsText, env: env))

        let merged = mergeNonOverlapping(intervals)
        if merged.isEmpty {
            return Layer1Output(finalText: text, llmText: text, hitCount: 0, protectedRanges: [])
        }

        // Build finalText, protectedRanges, and llmText in a single forward pass.
        var finalText = ""
        finalText.reserveCapacity(text.utf8.count)
        var protectedRanges: [Range<String.Index>] = []
        protectedRanges.reserveCapacity(merged.count)
        var llmRaw = ""
        llmRaw.reserveCapacity(text.utf8.count)

        var cursor = 0
        for item in merged {
            if item.start > cursor {
                let plain = nsText.substring(with: NSRange(location: cursor, length: item.start - cursor))
                finalText.append(plain)
                llmRaw.append(plain)
            }
            let startIdx = finalText.endIndex
            finalText.append(item.placeholder)
            let endIdx = finalText.endIndex
            protectedRanges.append(startIdx..<endIdx)
            llmRaw.append("***")
            cursor = item.end
        }
        if cursor < fullLength {
            let tail = nsText.substring(with: NSRange(location: cursor, length: fullLength - cursor))
            finalText.append(tail)
            llmRaw.append(tail)
        }

        let llmFiltered = filterPureMaskLines(llmRaw)
        return Layer1Output(finalText: finalText, llmText: llmFiltered,
                            hitCount: merged.count, protectedRanges: protectedRanges)
    }

    private static func findPEMPrivateKeys(in nsText: NSString) -> [MatchInterval] {
        var results: [MatchInterval] = []
        let len = nsText.length
        var offset = 0
        while offset < len {
            let beginRange = nsText.range(of: pemBeginPrefix, options: [], range: NSRange(location: offset, length: len - offset))
            guard beginRange.location != NSNotFound else { break }
            let lineEnd = endOfLine(in: nsText, from: beginRange.location)
            let headerLine = nsText.substring(with: NSRange(location: beginRange.location, length: lineEnd - beginRange.location))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard headerLine.hasSuffix(pemPrivateSuffix) else {
                offset = max(beginRange.location + pemBeginPrefix.utf16.count, lineEnd)
                continue
            }

            var pos = skipNewline(in: nsText, from: lineEnd)
            var blockEnd = lineEnd
            while pos < len {
                let currLineEnd = endOfLine(in: nsText, from: pos)
                let line = nsText.substring(with: NSRange(location: pos, length: currLineEnd - pos))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix(pemEndPrefix), line.hasSuffix(pemPrivateSuffix) {
                    blockEnd = currLineEnd
                    pos = skipNewline(in: nsText, from: currLineEnd)
                    break
                }
                if line.isEmpty || !isPEMBodyLine(line) {
                    break
                }
                blockEnd = currLineEnd
                pos = skipNewline(in: nsText, from: currLineEnd)
            }
            results.append(MatchInterval(start: beginRange.location, end: blockEnd, placeholder: "[REDACTED_PRIVATE_KEY]"))
            offset = max(pos, blockEnd)
        }
        return results
    }

    private static func isPEMBodyLine(_ line: String) -> Bool {
        if line.hasPrefix("Proc-Type:") || line.hasPrefix("DEK-Info:") || line.hasPrefix("Comment:") {
            return true
        }
        return line.utf8.allSatisfy { byte in
            (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
                || (byte >= 48 && byte <= 57) || byte == 43 || byte == 47 || byte == 61
        }
    }

    private static func endOfLine(in text: NSString, from start: Int) -> Int {
        let nl = text.range(of: "\n", options: [], range: NSRange(location: start, length: text.length - start))
        return nl.location == NSNotFound ? text.length : nl.location
    }

    private static func skipNewline(in text: NSString, from pos: Int) -> Int {
        guard pos < text.length, text.character(at: pos) == 0x0A else { return pos }
        return pos + 1
    }

    private static func findLocalEnvMatches(in nsText: NSString, env: LocalEnvironmentSnapshot) -> [MatchInterval] {
        var candidates: [(String, String, Bool)] = []
        if let home = env.homePath, home.count >= 2 {
            candidates.append((home, "[REDACTED_HOME]", false))
        }
        if let kube = env.kubeContext, kube.count >= 2 {
            candidates.append((kube, "[REDACTED_KUBE_CONTEXT]", false))
        }
        if let user = env.username, user.count >= 3 {
            candidates.append((user, "[REDACTED_USER]", true))
        }
        candidates.sort { $0.0.count > $1.0.count }

        let total = nsText.length
        var found: [MatchInterval] = []
        for (needle, placeholder, requireWordBoundary) in candidates {
            var searchStart = 0
            while searchStart < total {
                let r = nsText.range(of: needle, options: [], range: NSRange(location: searchStart, length: total - searchStart))
                guard r.location != NSNotFound else { break }
                let end = r.location + r.length
                if !requireWordBoundary || hasIdentifierBoundary(in: nsText, start: r.location, end: end) {
                    found.append(MatchInterval(start: r.location, end: end, placeholder: placeholder))
                }
                searchStart = max(end, r.location + 1)
            }
        }
        return found
    }

    private static func hasIdentifierBoundary(in nsText: NSString, start: Int, end: Int) -> Bool {
        let leftOK = start == 0 || !isIdentChar(nsText.character(at: start - 1))
        let rightOK = end >= nsText.length || !isIdentChar(nsText.character(at: end))
        return leftOK && rightOK
    }

    private static func isIdentChar(_ unit: unichar) -> Bool {
        (unit >= 48 && unit <= 57) || (unit >= 65 && unit <= 90)
            || (unit >= 97 && unit <= 122) || unit == 95
    }

    private static func mergeNonOverlapping(_ intervals: [MatchInterval]) -> [MatchInterval] {
        guard !intervals.isEmpty else { return [] }
        let sorted = intervals.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            return ($0.end - $0.start) > ($1.end - $1.start)
        }
        var result: [MatchInterval] = []
        result.reserveCapacity(sorted.count)
        for item in sorted {
            if let last = result.last, item.start < last.end {
                continue
            }
            result.append(item)
        }
        return result
    }

    private static func filterPureMaskLines(_ llmRaw: String) -> String {
        let lines = llmRaw.split(separator: "\n", omittingEmptySubsequences: false)
        let kept = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return true }
            if !trimmed.contains("***") { return true }
            return trimmed.contains { ch in
                !ch.isWhitespace && ch != "*" && !ch.isPunctuation && ch != "=" && ch != "|" && ch != "+"
            }
        }
        return kept.joined(separator: "\n")
    }

    private static func isValidLuhnCard(_ raw: String) -> Bool {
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

    private static func isValidIPv6(_ raw: String) -> Bool {
        let halves = raw.components(separatedBy: "::")
        guard halves.count == 2 else { return false }
        let left = halves[0].isEmpty ? [] : halves[0].split(separator: ":")
        let right = halves[1].isEmpty ? [] : halves[1].split(separator: ":")
        guard left.count + right.count < 8 else { return false }
        let groups = left + right
        return groups.contains { group in group.contains { $0.isNumber } }
    }
}
