import Foundation

public struct InspectorOutputRedactor: Sendable {
    private static let slowHybridLogThresholdMs = 2000
    private static let allowedDiagnosticDetails: Set<String> = [
        "model-unavailable",
        "assets-unavailable",
        "timeout",
        "busy",
        "invalid-json",
        "context-window",
        "guardrail",
        "generation-error",
        "inference-error",
        "cancelled",
        "unexpected-error",
        "candidate-budget",
        "interval-budget",
        "output-budget",
        "layer1-budget",
        "slow",
        "unknown",
    ]

    private let semanticRedactor: any InspectorSemanticRedactor
    private let envProvider: @Sendable () -> LocalEnvironmentSnapshot
    private let logSink: @Sendable (String) -> Void

    public init(semanticRedactor: any InspectorSemanticRedactor,
                envProvider: @escaping @Sendable () -> LocalEnvironmentSnapshot = { LocalEnvironmentSnapshot.current() },
                logSink: @escaping @Sendable (String) -> Void = { NSLog("%@", $0) }) {
        self.semanticRedactor = semanticRedactor
        self.envProvider = envProvider
        self.logSink = logSink
    }

    public static var live: InspectorOutputRedactor {
        InspectorOutputRedactor(semanticRedactor: makeDefaultSemanticRedactor())
    }

    public static func `default`(headless: Bool) -> InspectorOutputRedactor {
        if headless {
            return InspectorOutputRedactor(semanticRedactor: UnavailableSemanticRedactor())
        }
        return .live
    }

    public func redactLayer1Only(_ text: String,
                                 requestedRange: Range<String.Index>? = nil,
                                 fallbackReason: InspectorRedactionFallbackReason) -> InspectorRedactionResult {
        let range = requestedRange ?? text.startIndex..<text.endIndex
        let layer1 = Layer1RegexRedactor.redact(text, requestedRange: range, env: envProvider())
        return InspectorRedactionResult(
            text: layer1.finalText,
            metadata: InspectorRedactionMetadata(
                mode: .regexOnly,
                fallbackReason: fallbackReason,
                layer1Hits: layer1.hitCount,
                layer2Hits: 0
            )
        )
    }

    public func redact(_ text: String,
                       requestedRange: Range<String.Index>? = nil) async -> InspectorRedactionResult {
        let range = requestedRange ?? text.startIndex..<text.endIndex
        let inBytes = text[range].utf8.count
        let l1Start = ContinuousClock.now
        let layer1 = Layer1RegexRedactor.redact(text, requestedRange: range, env: envProvider())
        let l1Ms = Self.elapsedMilliseconds(since: l1Start)
        let llmChars = layer1.llmText.count
        let chunkCount = layer1.llmText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? 0
            : SemanticRedactionChunker.chunk(layer1.llmText).count

        guard semanticRedactor.isAvailable else {
            emitDiagnostic(mode: .regexOnly, reason: .unavailable, detail: "model-unavailable",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: 0, l1Hits: layer1.hitCount, l2Hits: 0)
            return fallbackResult(layer1: layer1, reason: .unavailable)
        }

        if chunkCount == 0 {
            return InspectorRedactionResult(
                text: layer1.finalText,
                metadata: InspectorRedactionMetadata(
                    mode: .hybrid,
                    fallbackReason: nil,
                    layer1Hits: layer1.hitCount,
                    layer2Hits: 0
                )
            )
        }

        let l2Start = ContinuousClock.now
        let rawSpans: [SemanticRedactionSpan]
        do {
            rawSpans = try await semanticRedactor.detectSensitiveSpans(in: layer1.llmText)
        } catch InspectorSemanticRedactionError.unavailable {
            let l2Ms = Self.elapsedMilliseconds(since: l2Start)
            emitDiagnostic(mode: .regexOnly, reason: .unavailable, detail: "assets-unavailable",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return fallbackResult(layer1: layer1, reason: .unavailable)
        } catch InspectorSemanticRedactionError.timeout {
            let l2Ms = Self.elapsedMilliseconds(since: l2Start)
            emitDiagnostic(mode: .regexOnly, reason: .timeout, detail: "timeout",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return fallbackResult(layer1: layer1, reason: .timeout)
        } catch InspectorSemanticRedactionError.failed(let detail) {
            let l2Ms = Self.elapsedMilliseconds(since: l2Start)
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: detail,
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return fallbackResult(layer1: layer1, reason: .error)
        } catch {
            let l2Ms = Self.elapsedMilliseconds(since: l2Start)
            let detail = (error is CancellationError) ? "cancelled" : "unexpected-error"
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: detail,
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return fallbackResult(layer1: layer1, reason: .error)
        }
        let l2Ms = Self.elapsedMilliseconds(since: l2Start)

        let (finalText, layer2Hits) = applySemanticSpans(
            rawSpans,
            to: layer1.finalText,
            initialProtectedRanges: layer1.protectedRanges
        )
        if l2Ms >= Self.slowHybridLogThresholdMs {
            emitDiagnostic(mode: .hybrid, reason: nil, detail: "slow",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: layer2Hits)
        }
        return InspectorRedactionResult(
            text: finalText,
            metadata: InspectorRedactionMetadata(
                mode: .hybrid,
                fallbackReason: nil,
                layer1Hits: layer1.hitCount,
                layer2Hits: layer2Hits
            )
        )
    }

    private func emitDiagnostic(mode: InspectorRedactionMode,
                                reason: InspectorRedactionFallbackReason?,
                                detail: String,
                                inBytes: Int,
                                llmChars: Int,
                                chunks: Int,
                                l1Ms: Int,
                                l2Ms: Int,
                                l1Hits: Int,
                                l2Hits: Int) {
        let reasonStr = reason?.rawValue ?? "none"
        let safeDetail = Self.allowedDiagnosticDetails.contains(detail) ? detail : "unknown"
        let line = "lmux: inspector-read redaction mode=\(mode.rawValue) reason=\(reasonStr) detail=\(safeDetail) inBytes=\(inBytes) llmChars=\(llmChars) chunks=\(chunks) l1Ms=\(l1Ms) l2Ms=\(l2Ms) l1Hits=\(l1Hits) l2Hits=\(l2Hits)"
        logSink(line)
    }

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let c = (ContinuousClock.now - start).components
        return Int(c.seconds * 1000) + Int(c.attoseconds / 1_000_000_000_000_000)
    }

    private func fallbackResult(layer1: Layer1Output,
                                reason: InspectorRedactionFallbackReason) -> InspectorRedactionResult {
        InspectorRedactionResult(
            text: layer1.finalText,
            metadata: InspectorRedactionMetadata(
                mode: .regexOnly,
                fallbackReason: reason,
                layer1Hits: layer1.hitCount,
                layer2Hits: 0
            )
        )
    }

    private struct SemanticInterval {
        let start: Int
        let end: Int
        let placeholder: String
    }

    private func applySemanticSpans(_ spans: [SemanticRedactionSpan],
                                    to source: String,
                                    initialProtectedRanges: [Range<String.Index>]) -> (String, Int) {
        // Deduplicate candidates by exact UTF-16 code units (distinguishing NFC vs NFD).
        var indexByKey: [[UInt16]: Int] = [:]
        var validSpans: [SemanticRedactionSpan] = []
        for span in spans {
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
                indexByKey[key] = validSpans.count
                validSpans.append(SemanticRedactionSpan(exactText: exact, placeholder: placeholder))
            }
        }
        guard !validSpans.isEmpty, !source.isEmpty else { return (source, 0) }

        // Keep `source` immutable and collect literal UTF-16 intervals outside Layer 1 protected ranges.
        let nsSource = source as NSString
        let totalLen = nsSource.length
        let protected: [NSRange] = initialProtectedRanges.map { NSRange($0, in: source) }
        var collected: [SemanticInterval] = []

        for span in validSpans {
            let needle = span.exactText
            let requiresWordBoundary = isShortASCII(needle)
            var searchStart = 0

            while searchStart < totalLen {
                let found = nsSource.range(
                    of: needle,
                    options: [.literal],
                    range: NSRange(location: searchStart, length: totalLen - searchStart)
                )
                guard found.location != NSNotFound, found.length > 0 else { break }
                let foundEnd = found.location + found.length
                let nextStart = found.location + 1 // Preserve overlapping start positions (e.g. self-overlap).

                if overlapsProtected(found, protected: protected) {
                    searchStart = nextStart
                    continue
                }
                if requiresWordBoundary && !hasIdentifierBoundary(in: nsSource, start: found.location, end: foundEnd) {
                    searchStart = nextStart
                    continue
                }
                collected.append(SemanticInterval(start: found.location, end: foundEnd, placeholder: span.placeholder))
                searchStart = nextStart
            }
        }

        let merged = Self.coalesceSemanticIntervals(collected)
        guard !merged.isEmpty else { return (source, 0) }

        // Build final output in one forward pass from the immutable source string.
        var output = ""
        output.reserveCapacity(source.utf8.count + merged.count * 24)
        var cursor = 0
        for item in merged {
            if item.start > cursor {
                output.append(nsSource.substring(with: NSRange(location: cursor, length: item.start - cursor)))
            }
            output.append(item.placeholder)
            cursor = item.end
        }
        if cursor < totalLen {
            output.append(nsSource.substring(with: NSRange(location: cursor, length: totalLen - cursor)))
        }
        return (output, merged.count)
    }

    private static func coalesceSemanticIntervals(_ intervals: [SemanticInterval]) -> [SemanticInterval] {
        guard !intervals.isEmpty else { return [] }
        let sorted = intervals.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.end > $1.end
        }
        var result: [SemanticInterval] = []
        result.reserveCapacity(sorted.count)
        for item in sorted {
            if let last = result.last, item.start < last.end {
                // Overlapping (NOT merely adjacent): union extent, downgrade conflicting categories to generic mask.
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

    private func isShortASCII(_ s: String) -> Bool {
        s.count <= 4 && s.allSatisfy { $0.isASCII }
    }

    private func overlapsProtected(_ candidate: NSRange, protected: [NSRange]) -> Bool {
        let candEnd = candidate.location + candidate.length
        return protected.contains { r in
            candidate.location < r.location + r.length && r.location < candEnd
        }
    }

    private func hasIdentifierBoundary(in text: NSString, start: Int, end: Int) -> Bool {
        let leftOK = start == 0 || !isIdentChar(text.character(at: start - 1))
        let rightOK = end >= text.length || !isIdentChar(text.character(at: end))
        return leftOK && rightOK
    }

    private func isIdentChar(_ unit: unichar) -> Bool {
        (unit >= 48 && unit <= 57) || (unit >= 65 && unit <= 90)
            || (unit >= 97 && unit <= 122) || unit == 95
    }
}
