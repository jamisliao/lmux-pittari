import Foundation

enum SemanticApplyError: Error {
    case timeout
    case cancelled
    case budget(String)
}

enum SemanticSpanApplier {
    private struct SemanticInterval {
        let start: Int
        let end: Int
        let placeholder: String
    }

    static func apply(
        _ spans: [SemanticRedactionSpan],
        to source: String,
        initialProtectedRanges: [Range<String.Index>],
        preservedUTF16: [NSRange] = [],
        budgets: InspectorRedactionBudgets,
        deadline: ContinuousClock.Instant,
        clock: @Sendable () -> ContinuousClock.Instant
    ) -> Result<(String, Int), SemanticApplyError> {
        // Deduplicate candidates by exact UTF-16 code units (distinguishing NFC vs NFD) with budget enforcement.
        var indexByKey: [[UInt16]: Int] = [:]
        var validSpans: [SemanticRedactionSpan] = []
        var candidateBytes = 0
        for span in spans {
            if Task.isCancelled { return .failure(.cancelled) }
            if clock() >= deadline { return .failure(.timeout) }
            let exact = span.exactText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard SemanticRedactionParser.isValidExactSpan(exact) else { continue }
            let placeholder = SemanticRedactionParser.normalizePlaceholder(span.placeholder)
            let key = Array(exact.utf16)
            if let idx = indexByKey[key] {
                if validSpans[idx].placeholder != placeholder {
                    validSpans[idx] = SemanticRedactionSpan(
                        exactText: validSpans[idx].exactText,
                        placeholder: SemanticRedactionParser.genericPlaceholder
                    )
                }
            } else {
                let exactBytes = exact.utf8.count
                guard validSpans.count < budgets.maxSemanticCandidates,
                      candidateBytes + exactBytes <= budgets.maxSemanticCandidateBytes else {
                    return .failure(.budget("candidate-budget"))
                }
                indexByKey[key] = validSpans.count
                validSpans.append(SemanticRedactionSpan(exactText: exact, placeholder: placeholder))
                candidateBytes += exactBytes
            }
        }
        guard !validSpans.isEmpty, !source.isEmpty else { return .success((source, 0)) }

        // Keep `source` immutable and collect literal UTF-16 intervals outside sorted Layer 1 protected ranges.
        let nsSource = source as NSString
        let totalLen = nsSource.length
        let protected: [NSRange] = initialProtectedRanges
            .map { NSRange($0, in: source) }
            .sorted { $0.location < $1.location }
        let sortedPreserved = mergePreservedRanges(preservedUTF16, maxLength: totalLen)
        var collected: [SemanticInterval] = []
        var iterations = 0

        for span in validSpans {
            if Task.isCancelled { return .failure(.cancelled) }
            if clock() >= deadline { return .failure(.timeout) }
            let needle = span.exactText
            let requiresWordBoundary = isShortASCII(needle)
            var searchStart = 0

            while searchStart < totalLen {
                iterations &+= 1
                if (iterations & 0xFF) == 0 {
                    if Task.isCancelled { return .failure(.cancelled) }
                    if clock() >= deadline { return .failure(.timeout) }
                }
                let found = nsSource.range(
                    of: needle,
                    options: [.literal],
                    range: NSRange(location: searchStart, length: totalLen - searchStart)
                )
                guard found.location != NSNotFound, found.length > 0 else { break }
                let foundEnd = found.location + found.length
                let nextStart = found.location + 1 // Preserve overlapping start positions (e.g. self-overlap).

                if overlapsProtectedBinarySearch(found, sortedProtected: protected) {
                    searchStart = nextStart
                    continue
                }
                if requiresWordBoundary && !hasIdentifierBoundary(in: nsSource, start: found.location, end: foundEnd) {
                    searchStart = nextStart
                    continue
                }
                if sortedPreserved.isEmpty {
                    guard collected.count < budgets.maxSemanticIntervals else {
                        return .failure(.budget("interval-budget"))
                    }
                    collected.append(SemanticInterval(start: found.location, end: foundEnd, placeholder: span.placeholder))
                } else {
                    var pIdx = firstIntersectingPreservedIndex(start: found.location, in: sortedPreserved)
                    var fragStart = found.location
                    while pIdx < sortedPreserved.count {
                        iterations &+= 1
                        if (iterations & 0xFF) == 0 {
                            if Task.isCancelled { return .failure(.cancelled) }
                            if clock() >= deadline { return .failure(.timeout) }
                        }
                        let pRange = sortedPreserved[pIdx]
                        if pRange.location >= foundEnd { break }
                        let pEnd = pRange.location + pRange.length
                        if fragStart < pRange.location {
                            if Task.isCancelled { return .failure(.cancelled) }
                            if clock() >= deadline { return .failure(.timeout) }
                            guard collected.count < budgets.maxSemanticIntervals else {
                                return .failure(.budget("interval-budget"))
                            }
                            collected.append(SemanticInterval(start: fragStart, end: pRange.location, placeholder: span.placeholder))
                        }
                        if pEnd > fragStart { fragStart = pEnd }
                        pIdx &+= 1
                    }
                    if fragStart < foundEnd {
                        if Task.isCancelled { return .failure(.cancelled) }
                        if clock() >= deadline { return .failure(.timeout) }
                        guard collected.count < budgets.maxSemanticIntervals else {
                            return .failure(.budget("interval-budget"))
                        }
                        collected.append(SemanticInterval(start: fragStart, end: foundEnd, placeholder: span.placeholder))
                    }
                }
                searchStart = nextStart
            }
        }

        if Task.isCancelled { return .failure(.cancelled) }
        if clock() >= deadline { return .failure(.timeout) }
        let merged = coalesceIntervals(collected)
        guard !merged.isEmpty else { return .success((source, 0)) }

        // Pre-compute exact UTF-8 output byte count without allocating substrings.
        var outputBytes = 0
        var cursor = 0
        for item in merged {
            if item.start > cursor {
                outputBytes += Layer1RegexRedactor.utf8ByteCount(in: nsSource, start: cursor, end: item.start)
            }
            outputBytes += item.placeholder.utf8.count
            if outputBytes > budgets.maxOutputBytes {
                return .failure(.budget("output-budget"))
            }
            cursor = item.end
        }
        if cursor < totalLen {
            outputBytes += Layer1RegexRedactor.utf8ByteCount(in: nsSource, start: cursor, end: totalLen)
        }
        guard outputBytes <= budgets.maxOutputBytes else {
            return .failure(.budget("output-budget"))
        }

        // Build final output in one forward pass from the immutable source string.
        var output = ""
        output.reserveCapacity(outputBytes)
        cursor = 0
        for item in merged {
            if Task.isCancelled { return .failure(.cancelled) }
            if clock() >= deadline { return .failure(.timeout) }
            if item.start > cursor {
                output.append(nsSource.substring(with: NSRange(location: cursor, length: item.start - cursor)))
            }
            output.append(item.placeholder)
            cursor = item.end
        }
        if cursor < totalLen {
            output.append(nsSource.substring(with: NSRange(location: cursor, length: totalLen - cursor)))
        }
        return .success((output, merged.count))
    }

    private static func coalesceIntervals(_ intervals: [SemanticInterval]) -> [SemanticInterval] {
        guard !intervals.isEmpty else { return [] }
        let sorted = intervals.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.end > $1.end
        }
        var result: [SemanticInterval] = []
        result.reserveCapacity(sorted.count)
        for item in sorted {
            if let last = result.last, item.start < last.end {
                let placeholder = (last.placeholder == item.placeholder)
                    ? last.placeholder
                    : SemanticRedactionParser.genericPlaceholder
                result[result.count - 1] = SemanticInterval(
                    start: last.start,
                    end: max(last.end, item.end),
                    placeholder: placeholder
                )
            } else {
                result.append(item)
            }
        }
        return result
    }

    private static func mergePreservedRanges(_ ranges: [NSRange], maxLength: Int) -> [NSRange] {
        guard !ranges.isEmpty else { return [] }
        let clamped: [NSRange] = ranges.compactMap { r in
            guard r.length > 0, r.location >= 0, r.location < maxLength else { return nil }
            let end = r.length >= maxLength - r.location ? maxLength : r.location + r.length
            guard end > r.location else { return nil }
            return NSRange(location: r.location, length: end - r.location)
        }.sorted {
            if $0.location != $1.location { return $0.location < $1.location }
            return $0.length > $1.length
        }
        var merged: [NSRange] = []
        merged.reserveCapacity(clamped.count)
        for r in clamped {
            let rEnd = r.location + r.length
            if let last = merged.last {
                let lastEnd = last.location + last.length
                if r.location <= lastEnd {
                    if rEnd > lastEnd {
                        merged[merged.count - 1] = NSRange(location: last.location, length: rEnd - last.location)
                    }
                    continue
                }
            }
            merged.append(r)
        }
        return merged
    }

    /// Binary search for the first range whose end is strictly greater than `start`.
    private static func firstIntersectingPreservedIndex(start: Int, in sorted: [NSRange]) -> Int {
        var lo = 0
        var hi = sorted.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            let rEnd = sorted[mid].location + sorted[mid].length
            if rEnd <= start {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    /// O(log n) overlap test against sorted non-overlapping protected ranges.
    private static func overlapsProtectedBinarySearch(_ candidate: NSRange, sortedProtected: [NSRange]) -> Bool {
        guard !sortedProtected.isEmpty else { return false }
        let candStart = candidate.location
        let candEnd = candStart + candidate.length
        var lo = 0
        var hi = sortedProtected.count - 1
        while lo <= hi {
            let mid = lo + (hi - lo) / 2
            let r = sortedProtected[mid]
            let rEnd = r.location + r.length
            if rEnd <= candStart {
                lo = mid + 1
            } else if r.location >= candEnd {
                hi = mid - 1
            } else {
                return true
            }
        }
        return false
    }

    private static func isShortASCII(_ s: String) -> Bool {
        s.count <= 4 && s.allSatisfy { $0.isASCII }
    }

    private static func hasIdentifierBoundary(in text: NSString, start: Int, end: Int) -> Bool {
        let leftOK = start == 0 || !isIdentChar(text.character(at: start - 1))
        let rightOK = end >= text.length || !isIdentChar(text.character(at: end))
        return leftOK && rightOK
    }

    private static func isIdentChar(_ unit: unichar) -> Bool {
        (unit >= 48 && unit <= 57) || (unit >= 65 && unit <= 90)
            || (unit >= 97 && unit <= 122) || unit == 95
    }
}
