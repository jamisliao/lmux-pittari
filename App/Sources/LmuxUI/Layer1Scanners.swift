import Foundation

extension Layer1RegexRedactor {
    struct MatchInterval {
        let start: Int
        let end: Int
        let placeholder: String
    }

    static let pemBeginPrefix = "-----BEGIN "
    static let pemEndPrefix = "-----END "
    static let pemPrivateSuffix = "PRIVATE KEY-----"
    static let headerPrefixRegex = try! NSRegularExpression(
        pattern: #"\b(?:authorization|(?:set-)?cookie)[ \t]*:"#,
        options: [.caseInsensitive]
    )

    /// Exact UTF-8 byte length of `nsText[start..<end]` without allocating temporary substrings.
    static func utf8ByteCount(in nsText: NSString, start: Int, end: Int) -> Int {
        var bytes = 0
        var i = start
        while i < end {
            let u = nsText.character(at: i)
            if u < 0x80 {
                bytes &+= 1
            } else if u < 0x800 {
                bytes &+= 2
            } else if (u & 0xFC00) == 0xD800, i + 1 < end, (nsText.character(at: i + 1) & 0xFC00) == 0xDC00 {
                bytes &+= 4
                i &+= 1
            } else {
                bytes &+= 3
            }
            i &+= 1
        }
        return bytes
    }

    /// Scans IPv6 candidates linearly without digit pre-filtering, returning `nil` immediately on budget overflow or stop signal.
    static func findIPv6Addresses(in text: String,
                                  remainingBudget: Int,
                                  shouldStop: () -> Bool = { Task.isCancelled }) -> [MatchInterval]? {
        if shouldStop() { return nil }
        var results: [MatchInterval] = []
        var exceeded = false
        func scan(_ bytes: UnsafeBufferPointer<UInt8>) {
            let len = bytes.count
            var i = 0
            var utf16 = 0
            var iterations = 0
            while i < len {
                iterations &+= 1
                if (iterations & 0xFF) == 0 && shouldStop() {
                    exceeded = true
                    return
                }
                let b = bytes[i]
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
                var compressed = false
                while i < len {
                    let c = bytes[i]
                    if c == 0x3A {
                        if i > startByte && bytes[i - 1] == 0x3A { compressed = true }
                        colons &+= 1
                    } else if !(c == 0x2E || (c >= 0x30 && c <= 0x39)
                                || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66)) {
                        break
                    }
                    i &+= 1
                    utf16 &+= 1
                }
                let tokenLen = i - startByte
                // Without :: even the mixed IPv4 form needs six colons. Avoid allocating invalid candidates.
                guard compressed || colons >= 6, tokenLen <= 45 else { continue }
                if startByte > 0 && isIPv6BoundaryRejectByte(bytes[startByte - 1]) { continue }
                if i < len && isIPv6BoundaryRejectByte(bytes[i]) { continue }
                let candidate = String(decoding: UnsafeBufferPointer(rebasing: bytes[startByte..<i]), as: UTF8.self)
                if isValidIPv6(candidate) {
                    if shouldStop() || results.count >= remainingBudget {
                        exceeded = true
                        return
                    }
                    results.append(MatchInterval(start: startUTF16, end: utf16, placeholder: "[REDACTED_IP]"))
                }
            }
        }
        let ran = text.utf8.withContiguousStorageIfAvailable { bytes -> Bool in
            scan(bytes)
            return true
        } ?? false
        if !ran {
            let fallback = Array(text.utf8)
            fallback.withUnsafeBufferPointer(scan)
        }
        return exceeded ? nil : results
    }

    private static func isIPv6BoundaryRejectByte(_ b: UInt8) -> Bool {
        (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 58 || b == 95
    }

    /// Scans HTTP Authorization / Cookie / Set-Cookie values to EOL or unescaped outer shell quote.
    static func findHTTPHeaderValues(in text: String,
                                     nsText: NSString,
                                     fullRange: NSRange,
                                     remainingBudget: Int,
                                     shouldStop: () -> Bool = { Task.isCancelled }) -> [MatchInterval]? {
        if shouldStop() { return nil }
        var results: [MatchInterval] = []
        var exceeded = false
        var contentEnd = 0
        headerPrefixRegex.enumerateMatches(in: text, options: [], range: fullRange) { match, _, stop in
            if shouldStop() {
                exceeded = true
                stop.pointee = true
                return
            }
            guard let match else { return }
            let mRange = match.range
            let matchStart = mRange.location
            // A prefix inside the preceding value cannot start a separate shell argument.
            if let last = results.last, matchStart < last.end { return }
            let matchEnd = matchStart + mRange.length
            let firstChar = nsText.character(at: matchStart)
            let placeholder = (firstChar == 0x61 || firstChar == 0x41)
                ? "[REDACTED_AUTH_HEADER]"
                : "[REDACTED_COOKIE]"

            if matchEnd > contentEnd {
                contentEnd = scanLineBounds(in: nsText, from: matchEnd).contentEnd
            }
            var valueStart = matchEnd
            while valueStart < contentEnd {
                let u = nsText.character(at: valueStart)
                if u == 0x20 || u == 0x09 { valueStart += 1 } else { break }
            }
            guard valueStart < contentEnd else { return }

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
            if results.count >= remainingBudget {
                exceeded = true
                stop.pointee = true
                return
            }
            results.append(MatchInterval(start: valueStart, end: valueEnd, placeholder: placeholder))
        }
        return exceeded ? nil : results
    }

    /// Linear-time PEM/SSH private key scanner handling encrypted header blank lines, CRLF, adjacent BEGIN, and orphan END.
    static func findPEMPrivateKeys(in nsText: NSString,
                                   remainingBudget: Int,
                                   shouldStop: () -> Bool = { Task.isCancelled }) -> [MatchInterval]? {
        if shouldStop() { return nil }
        enum State {
            case outside(orphanBodyStart: Int?)
            case inHeader(start: Int, lastContentEnd: Int)
            case inBody(start: Int, lastContentEnd: Int)
        }

        var results: [MatchInterval] = []
        func appendMatch(_ start: Int, _ end: Int) -> Bool {
            guard results.count < remainingBudget else { return false }
            results.append(MatchInterval(start: start, end: end, placeholder: "[REDACTED_PRIVATE_KEY]"))
            return true
        }

        let len = nsText.length
        var pos = 0
        var iterations = 0
        var state: State = .outside(orphanBodyStart: nil)

        while pos < len {
            iterations &+= 1
            if (iterations & 0xFF) == 0 && shouldStop() { return nil }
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
                    if !appendMatch(orphanBodyStart ?? lineStart, contentEnd) { return nil }
                    state = .outside(orphanBodyStart: nil)
                } else if isHeader || isBody {
                    state = .outside(orphanBodyStart: orphanBodyStart ?? lineStart)
                } else {
                    state = .outside(orphanBodyStart: nil)
                }
            case .inHeader(let start, let lastContentEnd):
                if isEnd {
                    if !appendMatch(start, contentEnd) { return nil }
                    state = .outside(orphanBodyStart: nil)
                } else if let beginOffset {
                    if !appendMatch(start, lastContentEnd) { return nil }
                    state = .inHeader(start: lineStart + beginOffset, lastContentEnd: contentEnd)
                } else if trimLen == 0 {
                    state = .inHeader(start: start, lastContentEnd: lastContentEnd)
                } else if isHeader {
                    state = .inHeader(start: start, lastContentEnd: contentEnd)
                } else if isBody {
                    state = .inBody(start: start, lastContentEnd: contentEnd)
                } else {
                    if !appendMatch(start, lastContentEnd) { return nil }
                    state = .outside(orphanBodyStart: nil)
                }
            case .inBody(let start, let lastContentEnd):
                if isEnd {
                    if !appendMatch(start, contentEnd) { return nil }
                    state = .outside(orphanBodyStart: nil)
                } else if let beginOffset {
                    if !appendMatch(start, lastContentEnd) { return nil }
                    state = .inHeader(start: lineStart + beginOffset, lastContentEnd: contentEnd)
                } else if isBody {
                    state = .inBody(start: start, lastContentEnd: contentEnd)
                } else {
                    if !appendMatch(start, lastContentEnd) { return nil }
                    state = .outside(orphanBodyStart: nil)
                }
            }
            pos = nextPos
        }

        switch state {
        case .inHeader(let start, let lastContentEnd), .inBody(let start, let lastContentEnd):
            if !appendMatch(start, lastContentEnd) { return nil }
        case .outside:
            break
        }
        return results
    }

    static func findLocalEnvMatches(in nsText: NSString,
                                    env: LocalEnvironmentSnapshot,
                                    remainingBudget: Int,
                                    shouldStop: () -> Bool = { Task.isCancelled }) -> [MatchInterval]? {
        if shouldStop() { return nil }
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
        var iterations = 0
        for (needle, placeholder, requireWordBoundary) in candidates {
            if shouldStop() { return nil }
            var searchStart = 0
            while searchStart < total {
                iterations &+= 1
                if (iterations & 0xFF) == 0 && shouldStop() { return nil }
                let r = nsText.range(of: needle, options: [], range: NSRange(location: searchStart, length: total - searchStart))
                guard r.location != NSNotFound else { break }
                let end = r.location + r.length
                if !requireWordBoundary || hasIdentifierBoundary(in: nsText, start: r.location, end: end) {
                    if shouldStop() || found.count >= remainingBudget { return nil }
                    found.append(MatchInterval(start: r.location, end: end, placeholder: placeholder))
                }
                searchStart = max(end, r.location + 1)
            }
        }
        return found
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

    private static func hasIdentifierBoundary(in nsText: NSString, start: Int, end: Int) -> Bool {
        let leftOK = start == 0 || !isIdentChar(nsText.character(at: start - 1))
        let rightOK = end >= nsText.length || !isIdentChar(nsText.character(at: end))
        return leftOK && rightOK
    }

    private static func isIdentChar(_ unit: unichar) -> Bool {
        (unit >= 48 && unit <= 57) || (unit >= 65 && unit <= 90)
            || (unit >= 97 && unit <= 122) || unit == 95
    }
}
