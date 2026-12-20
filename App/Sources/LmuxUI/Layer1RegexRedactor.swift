import Foundation

public struct Layer1Output: Sendable, Equatable {
    public let finalText: String
    public let llmText: String
    public let hitCount: Int
    public let protectedRanges: [Range<String.Index>]
    let preservedUTF16: [NSRange]

    public init(finalText: String, llmText: String, hitCount: Int, protectedRanges: [Range<String.Index>]) {
        self.finalText = finalText
        self.llmText = llmText
        self.hitCount = hitCount
        self.protectedRanges = protectedRanges
        self.preservedUTF16 = []
    }

    init(finalText: String,
         llmText: String,
         hitCount: Int,
         protectedRanges: [Range<String.Index>],
         preservedUTF16: [NSRange]) {
        self.finalText = finalText
        self.llmText = llmText
        self.hitCount = hitCount
        self.protectedRanges = protectedRanges
        self.preservedUTF16 = preservedUTF16
    }
}

public enum Layer1RedactionError: Error, Sendable, Equatable {
    case budgetExceeded
}

public enum Layer1RegexRedactor {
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
                                     maxOutputBytes: Int = 4 * 1024 * 1024,
                                     shouldStop: () -> Bool = { Task.isCancelled }) -> Result<Layer1Output, Layer1RedactionError> {
        if shouldStop() { return .failure(.budgetExceeded) }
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

        // 1. Linear-time PEM/SSH private key scanner with early budget enforcement.
        if flags.hasBeginPEM {
            guard let pemMatches = findPEMPrivateKeys(in: nsText,
                                                      remainingBudget: maxIntervals - intervals.count,
                                                      shouldStop: shouldStop) else {
                return .failure(.budgetExceeded)
            }
            intervals.append(contentsOf: pemMatches)
        }

        // 2. Syntax-aware HTTP header value scanner and linear IPv6 scanner with early budget enforcement.
        let fullRange = NSRange(location: 0, length: fullLength)
        if flags.hasColon {
            guard let headerMatches = findHTTPHeaderValues(in: text, nsText: nsText, fullRange: fullRange,
                                                           remainingBudget: maxIntervals - intervals.count,
                                                           shouldStop: shouldStop) else {
                return .failure(.budgetExceeded)
            }
            intervals.append(contentsOf: headerMatches)
            guard let ipv6Matches = findIPv6Addresses(in: text,
                                                      remainingBudget: maxIntervals - intervals.count,
                                                      shouldStop: shouldStop) else {
                return .failure(.budgetExceeded)
            }
            intervals.append(contentsOf: ipv6Matches)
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
                if shouldStop() || intervals.count >= maxIntervals {
                    hitBudgetExceeded = true
                    stop.pointee = true
                    return
                }
                intervals.append(MatchInterval(start: nsRange.location, end: nsRange.location + nsRange.length,
                                               placeholder: rule.placeholder))
            }
            if hitBudgetExceeded || shouldStop() { return .failure(.budgetExceeded) }
        }

        // 4. Local environment literals with early budget enforcement.
        if shouldStop() { return .failure(.budgetExceeded) }
        guard let envMatches = findLocalEnvMatches(in: nsText, env: env,
                                                   remainingBudget: maxIntervals - intervals.count,
                                                   shouldStop: shouldStop) else {
            return .failure(.budgetExceeded)
        }
        intervals.append(contentsOf: envMatches)

        // 5. Inline credential fields and all verbatim copies in this snapshot (KD-13 / KD-14).
        // Run before `.internal` hosts so equal-range ties (e.g. `api_token=foo.internal`) keep [REDACTED_CREDENTIAL].
        guard let fields = scanFields(in: text, limit: maxIntervals, shouldStop: shouldStop) else {
            return .failure(.budgetExceeded)
        }
        if !fields.credentials.isEmpty {
            guard let copyMatches = findCredentialCopies(
                in: text,
                credentials: fields.credentials,
                remainingBudget: maxIntervals - intervals.count,
                shouldStop: shouldStop
            ) else {
                return .failure(.budgetExceeded)
            }
            intervals.append(contentsOf: copyMatches)
        }

        // 6. Explicit `.internal` hostnames (KD-12).
        if flags.hasDot {
            guard let hostMatches = findInternalHosts(in: text,
                                                      remainingBudget: maxIntervals - intervals.count,
                                                      shouldStop: shouldStop) else {
                return .failure(.budgetExceeded)
            }
            intervals.append(contentsOf: hostMatches)
        }
        if shouldStop() { return .failure(.budgetExceeded) }

        let merged = mergeNonOverlapping(intervals)
        let windowed: [MatchInterval] = merged.compactMap { item in
            let s = max(item.start, reqStart)
            let e = min(item.end, reqEnd)
            guard s < e else { return nil }
            return MatchInterval(start: s - reqStart, end: e - reqStart, placeholder: item.placeholder)
        }
        let preservedUTF16 = mapPreservedIdentifiers(
            fields.identifiers,
            reqStart: reqStart,
            reqEnd: reqEnd,
            windowed: windowed
        )
        if windowed.isEmpty {
            if windowText.utf8.count > maxOutputBytes || shouldStop() { return .failure(.budgetExceeded) }
            return .success(Layer1Output(finalText: windowText,
                                         llmText: windowText,
                                         hitCount: 0,
                                         protectedRanges: [],
                                         preservedUTF16: preservedUTF16))
        }

        // Pre-compute exact finalText UTF-8 byte count without allocating substrings.
        let nsWindow = isFullRange ? nsText : (windowText as NSString)
        if maxOutputBytes < .max {
            var estimatedBytes = 0
            var estCursor = 0
            for item in windowed {
                if item.start > estCursor {
                    estimatedBytes += utf8ByteCount(in: nsWindow, start: estCursor, end: item.start)
                }
                estimatedBytes += item.placeholder.utf8.count
                if estimatedBytes > maxOutputBytes { return .failure(.budgetExceeded) }
                estCursor = item.end
            }
            if estCursor < reqLen {
                estimatedBytes += utf8ByteCount(in: nsWindow, start: estCursor, end: reqLen)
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
        var outIters = 0
        for item in windowed {
            outIters &+= 1
            if (outIters & 0xFF) == 0 && shouldStop() { return .failure(.budgetExceeded) }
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
        if shouldStop() { return .failure(.budgetExceeded) }
        return .success(Layer1Output(finalText: finalText, llmText: llmFiltered,
                                     hitCount: windowed.count, protectedRanges: protectedRanges,
                                     preservedUTF16: preservedUTF16))
    }

    private static func mapPreservedIdentifiers(_ identifiers: [NSRange],
                                                reqStart: Int,
                                                reqEnd: Int,
                                                windowed: [MatchInterval]) -> [NSRange] {
        guard !identifiers.isEmpty else { return [] }
        let sorted = identifiers.sorted {
            if $0.location != $1.location { return $0.location < $1.location }
            return $0.length < $1.length
        }
        var mapped: [NSRange] = []
        mapped.reserveCapacity(sorted.count)
        var wIdx = 0
        var delta = 0

        for range in sorted {
            let idStart = range.location
            let idEnd = idStart + range.length
            guard range.length > 0, idStart >= reqStart, idEnd <= reqEnd else { continue }
            let winStart = idStart - reqStart
            let winEnd = idEnd - reqStart

            while wIdx < windowed.count && windowed[wIdx].end <= winStart {
                let w = windowed[wIdx]
                delta += w.placeholder.utf16.count - (w.end - w.start)
                wIdx &+= 1
            }
            if wIdx < windowed.count && windowed[wIdx].start < winEnd {
                // Completely or partially redacted by Layer 1 — never preserve.
                continue
            }
            let outRange = NSRange(location: winStart + delta, length: winEnd - winStart)
            if mapped.last != outRange {
                mapped.append(outRange)
            }
        }
        return mapped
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
