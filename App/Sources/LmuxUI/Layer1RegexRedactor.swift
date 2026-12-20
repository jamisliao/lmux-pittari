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
    private struct MatchInterval {
        let start: Int
        let end: Int
        let placeholder: String
    }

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
        enum State {
            case outside(orphanBodyStart: Int?)
            case inHeader(start: Int, lastContentEnd: Int)
            case inBody(start: Int, lastContentEnd: Int)
        }

        var results: [MatchInterval] = []
        let len = nsText.length
        var pos = 0
        var state: State = .outside(orphanBodyStart: nil)

        while pos < len {
            let lineStart = pos
            let (contentEnd, nextPos) = scanLineBounds(in: nsText, from: pos)
            let rawLine = nsText.substring(with: NSRange(location: lineStart, length: contentEnd - lineStart))
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            let isBegin = isPEMBeginLine(rawLine, trimmed: trimmed)
            let isEnd = trimmed.hasPrefix(pemEndPrefix) && trimmed.hasSuffix(pemPrivateSuffix)
            let isHeader = isPEMHeaderLine(trimmed)
            let isBody = !trimmed.isEmpty && isPEMBase64Line(trimmed)

            switch state {
            case .outside(let orphanBodyStart):
                if let beginOffset = isBegin {
                    state = .inHeader(start: lineStart + beginOffset, lastContentEnd: contentEnd)
                } else if isEnd {
                    let blockStart = orphanBodyStart ?? lineStart
                    results.append(MatchInterval(start: blockStart, end: contentEnd, placeholder: "[REDACTED_PRIVATE_KEY]"))
                    state = .outside(orphanBodyStart: nil)
                } else if isHeader || isBody {
                    state = .outside(orphanBodyStart: orphanBodyStart ?? lineStart)
                } else {
                    state = .outside(orphanBodyStart: nil)
                }
            case .inHeader(let start, let lastContentEnd):
                if isEnd {
                    results.append(MatchInterval(start: start, end: contentEnd, placeholder: "[REDACTED_PRIVATE_KEY]"))
                    state = .outside(orphanBodyStart: nil)
                } else if let beginOffset = isBegin {
                    results.append(MatchInterval(start: start, end: lastContentEnd, placeholder: "[REDACTED_PRIVATE_KEY]"))
                    state = .inHeader(start: lineStart + beginOffset, lastContentEnd: contentEnd)
                } else if trimmed.isEmpty {
                    state = .inHeader(start: start, lastContentEnd: lastContentEnd)
                } else if isHeader {
                    state = .inHeader(start: start, lastContentEnd: contentEnd)
                } else if isBody {
                    state = .inBody(start: start, lastContentEnd: contentEnd)
                } else {
                    results.append(MatchInterval(start: start, end: lastContentEnd, placeholder: "[REDACTED_PRIVATE_KEY]"))
                    state = .outside(orphanBodyStart: nil)
                }
            case .inBody(let start, let lastContentEnd):
                if isEnd {
                    results.append(MatchInterval(start: start, end: contentEnd, placeholder: "[REDACTED_PRIVATE_KEY]"))
                    state = .outside(orphanBodyStart: nil)
                } else if let beginOffset = isBegin {
                    results.append(MatchInterval(start: start, end: lastContentEnd, placeholder: "[REDACTED_PRIVATE_KEY]"))
                    state = .inHeader(start: lineStart + beginOffset, lastContentEnd: contentEnd)
                } else if isBody {
                    state = .inBody(start: start, lastContentEnd: contentEnd)
                } else {
                    results.append(MatchInterval(start: start, end: lastContentEnd, placeholder: "[REDACTED_PRIVATE_KEY]"))
                    state = .outside(orphanBodyStart: nil)
                }
            }
            pos = nextPos
        }

        switch state {
        case .inHeader(let start, let lastContentEnd), .inBody(let start, let lastContentEnd):
            results.append(MatchInterval(start: start, end: lastContentEnd, placeholder: "[REDACTED_PRIVATE_KEY]"))
        case .outside:
            break
        }
        return results
    }

    private static func isPEMBeginLine(_ rawLine: String, trimmed: String) -> Int? {
        guard trimmed.hasSuffix(pemPrivateSuffix) else { return nil }
        let nsLine = rawLine as NSString
        let r = nsLine.range(of: pemBeginPrefix)
        guard r.location != NSNotFound else { return nil }
        return r.location
    }

    private static func isPEMHeaderLine(_ line: String) -> Bool {
        line.hasPrefix("Proc-Type:") || line.hasPrefix("DEK-Info:") || line.hasPrefix("Comment:")
    }

    private static func isPEMBase64Line(_ line: String) -> Bool {
        line.utf8.allSatisfy { byte in
            (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
                || (byte >= 48 && byte <= 57) || byte == 43 || byte == 47 || byte == 61
        }
    }

    private static func scanLineBounds(in text: NSString, from start: Int) -> (contentEnd: Int, nextPos: Int) {
        let len = text.length
        let nl = text.range(of: "\n", options: [], range: NSRange(location: start, length: len - start))
        if nl.location == NSNotFound {
            let contentEnd = (len > start && text.character(at: len - 1) == 0x0D) ? (len - 1) : len
            return (contentEnd, len)
        }
        let contentEnd = (nl.location > start && text.character(at: nl.location - 1) == 0x0D)
            ? (nl.location - 1)
            : nl.location
        return (contentEnd, nl.location + 1)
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
                if item.end > last.end {
                    result[result.count - 1] = MatchInterval(start: last.start, end: item.end, placeholder: last.placeholder)
                }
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
}
