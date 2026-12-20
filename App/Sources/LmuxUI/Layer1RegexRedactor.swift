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

public enum Layer1RedactionError: Error, Sendable, Equatable {
    case budgetExceeded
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
    private static let headerPrefixRegex = try! NSRegularExpression(
        pattern: #"\b(?:authorization|(?:set-)?cookie)[ \t]*:"#,
        options: [.caseInsensitive]
    )

    public static func redact(_ text: String, env: LocalEnvironmentSnapshot = .current()) -> Layer1Output {
        redact(text, requestedRange: text.startIndex..<text.endIndex, env: env)
    }

    public static func redact(_ text: String,
                              requestedRange: Range<String.Index>,
                              env: LocalEnvironmentSnapshot = .current()) -> Layer1Output {
        switch redactBounded(text,
                             requestedRange: requestedRange,
                             env: env,
                             maxIntervals: .max,
                             maxOutputBytes: .max) {
        case .success(let output):
            return output
        case .failure:
            return Layer1Output(finalText: "", llmText: "", hitCount: 0, protectedRanges: [])
        }
    }

    public static func redactBounded(_ text: String,
                                     requestedRange: Range<String.Index>? = nil,
                                     env: LocalEnvironmentSnapshot = .current(),
                                     maxIntervals: Int = 20_000,
                                     maxOutputBytes: Int = 4 * 1024 * 1024) -> Result<Layer1Output, Layer1RedactionError> {
        let range = requestedRange ?? text.startIndex..<text.endIndex
        let clampedLower = max(text.startIndex, min(range.lowerBound, text.endIndex))
        let clampedUpper = max(clampedLower, min(range.upperBound, text.endIndex))
        let clampedRange = clampedLower..<clampedUpper
        guard !text.isEmpty, clampedLower < clampedUpper else {
            return .success(Layer1Output(finalText: "", llmText: "", hitCount: 0, protectedRanges: []))
        }
        let isFullRange = clampedLower == text.startIndex && clampedUpper == text.endIndex
        let windowText = isFullRange ? text : String(text[clampedRange])
        let nsText = text as NSString
        let fullLength = nsText.length
        let reqStart: Int
        let reqEnd: Int
        let reqLen: Int
        if isFullRange {
            reqStart = 0
            reqEnd = fullLength
            reqLen = fullLength
        } else {
            let nsReq = NSRange(clampedRange, in: text)
            reqStart = nsReq.location
            reqEnd = nsReq.location + nsReq.length
            reqLen = nsReq.length
        }

        let flags = InputFlags(text)
        var intervals: [MatchInterval] = []

        // 1. Linear-time PEM/SSH private key scanner (supports truncated blocks without END footer).
        if flags.hasBeginPEM {
            intervals.append(contentsOf: findPEMPrivateKeys(in: nsText))
            if intervals.count > maxIntervals { return .failure(.budgetExceeded) }
        }

        // 2. Syntax-aware HTTP header value scanner and linear IPv6 candidate scanner.
        let fullRange = NSRange(location: 0, length: fullLength)
        if flags.hasColon {
            intervals.append(contentsOf: findHTTPHeaderValues(in: text, nsText: nsText, fullRange: fullRange))
            if intervals.count > maxIntervals { return .failure(.budgetExceeded) }
            intervals.append(contentsOf: findIPv6Addresses(in: text))
            if intervals.count > maxIntervals { return .failure(.budgetExceeded) }
        }

        // 3. Deterministic regex rules (stop immediately on interval overflow).
        var hitBudgetExceeded = false
        for rule in rules {
            if let requires = rule.requires, !requires(flags) { continue }
            rule.regex.enumerateMatches(in: text, options: [], range: fullRange) { match, _, stop in
                guard let match else { return }
                let nsRange = match.range(at: rule.captureGroup)
                guard nsRange.location != NSNotFound, nsRange.length > 0 else { return }
                if let validator = rule.validator, let swiftRange = Range(nsRange, in: text) {
                    guard validator(text[swiftRange]) else { return }
                }
                if intervals.count >= maxIntervals {
                    hitBudgetExceeded = true
                    stop.pointee = true
                    return
                }
                intervals.append(MatchInterval(start: nsRange.location, end: nsRange.location + nsRange.length,
                                               placeholder: rule.placeholder))
            }
            if hitBudgetExceeded { return .failure(.budgetExceeded) }
        }

        // 4. Local environment literals: longest-first ($HOME before $USER, kubeContext literal).
        let envMatches = findLocalEnvMatches(in: nsText, env: env)
        if intervals.count + envMatches.count > maxIntervals {
            return .failure(.budgetExceeded)
        }
        intervals.append(contentsOf: envMatches)

        let merged = mergeNonOverlapping(intervals)
        let windowed: [MatchInterval] = merged.compactMap { item in
            let s = max(item.start, reqStart)
            let e = min(item.end, reqEnd)
            guard s < e else { return nil }
            return MatchInterval(start: s - reqStart, end: e - reqStart, placeholder: item.placeholder)
        }
        if windowed.isEmpty {
            if windowText.utf8.count > maxOutputBytes { return .failure(.budgetExceeded) }
            return .success(Layer1Output(finalText: windowText, llmText: windowText, hitCount: 0, protectedRanges: []))
        }

        // Pre-compute exact finalText byte count before allocating output buffers.
        let nsWindow = isFullRange ? nsText : (windowText as NSString)
        if maxOutputBytes < .max {
            var estimatedBytes = 0
            var estCursor = 0
            for item in windowed {
                if item.start > estCursor {
                    estimatedBytes += nsWindow.substring(with: NSRange(location: estCursor, length: item.start - estCursor)).utf8.count
                }
                estimatedBytes += item.placeholder.utf8.count
                if estimatedBytes > maxOutputBytes { return .failure(.budgetExceeded) }
                estCursor = item.end
            }
            if estCursor < reqLen {
                estimatedBytes += nsWindow.substring(with: NSRange(location: estCursor, length: reqLen - estCursor)).utf8.count
            }
            if estimatedBytes > maxOutputBytes { return .failure(.budgetExceeded) }
        }

        // Build finalText, protectedRanges, and llmText in a single forward pass over the requested window.
        var finalText = ""
        finalText.reserveCapacity(windowText.utf8.count)
        var protectedRanges: [Range<String.Index>] = []
        protectedRanges.reserveCapacity(windowed.count)
        var llmRaw = ""
        llmRaw.reserveCapacity(windowText.utf8.count)

        var cursor = 0
        for item in windowed {
            if item.start > cursor {
                let plain = nsWindow.substring(with: NSRange(location: cursor, length: item.start - cursor))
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
        if cursor < reqLen {
            let tail = nsWindow.substring(with: NSRange(location: cursor, length: reqLen - cursor))
            finalText.append(tail)
            llmRaw.append(tail)
        }

        let llmFiltered = filterPureMaskLines(llmRaw)
        return .success(Layer1Output(finalText: finalText, llmText: llmFiltered,
                                     hitCount: windowed.count, protectedRanges: protectedRanges))
    }

    private static func findIPv6Addresses(in text: String) -> [MatchInterval] {
        var results: [MatchInterval] = []
        let scan: (UnsafeBufferPointer<UInt8>) -> Void = { bytes in
            let len = bytes.count
            var i = 0
            var utf16 = 0
            while i < len {
                let b = bytes[i]
                // Fast check for IPv6 candidate bytes: ':', '.', '0'-'9', 'A'-'F', 'a'-'f'.
                let isStart = b == 0x3A || b == 0x2E || (b >= 0x30 && b <= 0x39)
                    || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66)
                if !isStart {
                    if b < 0x80 { utf16 &+= 1 }
                    else if b >= 0xF0 { utf16 &+= 2 }
                    else if b >= 0xC0 { utf16 &+= 1 }
                    i &+= 1
                    continue
                }
                let startByte = i
                let startUTF16 = utf16
                var colons = 0
                while i < len {
                    let c = bytes[i]
                    if c == 0x3A {
                        colons &+= 1
                    } else if !(c == 0x2E || (c >= 0x30 && c <= 0x39)
                                || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66)) {
                        break
                    }
                    i &+= 1
                    utf16 &+= 1
                }
                let tokenLen = i - startByte
                guard colons >= 2, tokenLen >= 3, tokenLen <= 45 else { continue }
                if startByte > 0 && isIPv6BoundaryRejectByte(bytes[startByte - 1]) { continue }
                if i < len && isIPv6BoundaryRejectByte(bytes[i]) { continue }
                let candidate = String(decoding: UnsafeBufferPointer(rebasing: bytes[startByte..<i]), as: UTF8.self)
                if isValidIPv6(candidate) {
                    results.append(MatchInterval(start: startUTF16, end: utf16, placeholder: "[REDACTED_IP]"))
                }
            }
        }
        var mutable = text
        mutable.withUTF8(scan)
        return results
    }

    private static func isIPv6BoundaryRejectByte(_ b: UInt8) -> Bool {
        (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 58 || b == 95
    }

    private static func findHTTPHeaderValues(in text: String,
                                             nsText: NSString,
                                             fullRange: NSRange) -> [MatchInterval] {
        var results: [MatchInterval] = []
        headerPrefixRegex.enumerateMatches(in: text, options: [], range: fullRange) { match, _, _ in
            guard let match else { return }
            let mRange = match.range
            let matchStart = mRange.location
            let matchEnd = matchStart + mRange.length
            let firstChar = nsText.character(at: matchStart)
            let placeholder = (firstChar == 0x61 || firstChar == 0x41)
                ? "[REDACTED_AUTH_HEADER]"
                : "[REDACTED_COOKIE]"

            let (contentEnd, _) = scanLineBounds(in: nsText, from: matchEnd)
            var valueStart = matchEnd
            while valueStart < contentEnd {
                let u = nsText.character(at: valueStart)
                if u == 0x20 || u == 0x09 { valueStart += 1 } else { break }
            }
            guard valueStart < contentEnd else { return }

            // Check if the header name is immediately preceded by an outer shell quote (' or ").
            var back = matchStart
            while back > 0 {
                let u = nsText.character(at: back - 1)
                if u == 0x20 || u == 0x09 { back -= 1 } else { break }
            }
            let outerQuote: unichar? = {
                guard back > 0 else { return nil }
                let u = nsText.character(at: back - 1)
                return (u == 0x22 || u == 0x27) ? u : nil
            }()

            var valueEnd = contentEnd
            if let quote = outerQuote {
                var i = valueStart
                while i < contentEnd {
                    let u = nsText.character(at: i)
                    if quote == 0x22 && u == 0x5C && i + 1 < contentEnd {
                        i += 2
                        continue
                    }
                    if u == quote {
                        valueEnd = i
                        break
                    }
                    i += 1
                }
            } else {
                while valueEnd > valueStart {
                    let u = nsText.character(at: valueEnd - 1)
                    if u == 0x20 || u == 0x09 { valueEnd -= 1 } else { break }
                }
            }
            guard valueEnd > valueStart else { return }
            results.append(MatchInterval(start: valueStart, end: valueEnd, placeholder: placeholder))
        }
        return results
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
            let (trimStart, trimEnd) = trimWhitespaceBounds(in: nsText, start: lineStart, end: contentEnd)
            let trimLen = trimEnd - trimStart
            let startsWithDash = trimLen > 0 && nsText.character(at: trimStart) == 0x2D
            let isEnd = startsWithDash && hasPrefix(nsText, start: trimStart, end: trimEnd, pemEndPrefix)
                && hasSuffix(nsText, start: trimStart, end: trimEnd, pemPrivateSuffix)
            let beginOffset: Int? = hasSuffix(nsText, start: trimStart, end: trimEnd, pemPrivateSuffix)
                ? findSubstringOffset(nsText, start: lineStart, end: contentEnd, needle: pemBeginPrefix)
                : nil
            let isHeader = !startsWithDash && trimLen >= 8 && isPEMHeaderRange(nsText, start: trimStart, end: trimEnd)
            let isBody = trimLen > 0 && !isEnd && beginOffset == nil && !isHeader
                && isPEMBase64Range(nsText, start: trimStart, end: trimEnd)

            switch state {
            case .outside(let orphanBodyStart):
                if let beginOffset {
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
                } else if let beginOffset {
                    results.append(MatchInterval(start: start, end: lastContentEnd, placeholder: "[REDACTED_PRIVATE_KEY]"))
                    state = .inHeader(start: lineStart + beginOffset, lastContentEnd: contentEnd)
                } else if trimLen == 0 {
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
                } else if let beginOffset {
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

    private static func trimWhitespaceBounds(in text: NSString, start: Int, end: Int) -> (Int, Int) {
        var s = start
        var e = end
        while s < e {
            let u = text.character(at: s)
            if u == 0x20 || u == 0x09 { s += 1 } else { break }
        }
        while e > s {
            let u = text.character(at: e - 1)
            if u == 0x20 || u == 0x09 { e -= 1 } else { break }
        }
        return (s, e)
    }

    private static func hasPrefix(_ text: NSString, start: Int, end: Int, _ prefix: String) -> Bool {
        let p = prefix.utf16
        guard end - start >= p.count else { return false }
        var i = start
        for unit in p {
            if text.character(at: i) != unit { return false }
            i += 1
        }
        return true
    }

    private static func hasSuffix(_ text: NSString, start: Int, end: Int, _ suffix: String) -> Bool {
        let p = suffix.utf16
        guard end - start >= p.count else { return false }
        var i = end - p.count
        for unit in p {
            if text.character(at: i) != unit { return false }
            i += 1
        }
        return true
    }

    private static func findSubstringOffset(_ text: NSString, start: Int, end: Int, needle: String) -> Int? {
        let r = text.range(of: needle, options: [], range: NSRange(location: start, length: end - start))
        guard r.location != NSNotFound else { return nil }
        return r.location - start
    }

    private static func isPEMHeaderRange(_ text: NSString, start: Int, end: Int) -> Bool {
        hasPrefix(text, start: start, end: end, "Proc-Type:")
            || hasPrefix(text, start: start, end: end, "DEK-Info:")
            || hasPrefix(text, start: start, end: end, "Comment:")
    }

    private static func isPEMBase64Range(_ text: NSString, start: Int, end: Int) -> Bool {
        for i in start..<end {
            let u = text.character(at: i)
            let ok = (u >= 65 && u <= 90) || (u >= 97 && u <= 122)
                || (u >= 48 && u <= 57) || u == 43 || u == 47 || u == 61
            if !ok { return false }
        }
        return true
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
