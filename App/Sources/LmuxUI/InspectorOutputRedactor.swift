import Foundation

public struct InspectorRedactionBudgets: Sendable, Equatable {
    public let maxLayer1Intervals: Int
    public let maxLayer1OutputBytes: Int
    public let maxSemanticCandidates: Int
    public let maxSemanticCandidateBytes: Int
    public let maxSemanticIntervals: Int
    public let maxOutputBytes: Int
    public let totalDeadline: Duration

    public init(maxLayer1Intervals: Int = 20_000,
                maxLayer1OutputBytes: Int = 4 * 1024 * 1024,
                maxSemanticCandidates: Int = 512,
                maxSemanticCandidateBytes: Int = 64 * 1024,
                maxSemanticIntervals: Int = 20_000,
                maxOutputBytes: Int = 4 * 1024 * 1024,
                totalDeadline: Duration = .seconds(25)) {
        self.maxLayer1Intervals = maxLayer1Intervals
        self.maxLayer1OutputBytes = maxLayer1OutputBytes
        self.maxSemanticCandidates = maxSemanticCandidates
        self.maxSemanticCandidateBytes = maxSemanticCandidateBytes
        self.maxSemanticIntervals = maxSemanticIntervals
        self.maxOutputBytes = maxOutputBytes
        self.totalDeadline = totalDeadline
    }

    public static let `default` = InspectorRedactionBudgets()
}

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
    public let budgets: InspectorRedactionBudgets
    private let clock: @Sendable () -> ContinuousClock.Instant

    public init(semanticRedactor: any InspectorSemanticRedactor,
                envProvider: @escaping @Sendable () -> LocalEnvironmentSnapshot = { LocalEnvironmentSnapshot.current() },
                logSink: @escaping @Sendable (String) -> Void = { NSLog("%@", $0) },
                budgets: InspectorRedactionBudgets = .default,
                clock: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.semanticRedactor = semanticRedactor
        self.envProvider = envProvider
        self.logSink = logSink
        self.budgets = budgets
        self.clock = clock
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

    public static let layer1BudgetErrorMessage = "redaction failed: Layer 1 budget exceeded"

    public func redactLayer1Only(_ text: String,
                                 requestedRange: Range<String.Index>? = nil,
                                 fallbackReason: InspectorRedactionFallbackReason) -> InspectorRedactionResult {
        switch redactLayer1OnlyBounded(text, requestedRange: requestedRange, fallbackReason: fallbackReason) {
        case .success(let result):
            return result
        case .failure:
            return InspectorRedactionResult(
                text: "",
                metadata: InspectorRedactionMetadata(mode: .regexOnly, fallbackReason: .error, layer1Hits: 0, layer2Hits: 0)
            )
        }
    }

    public func redactLayer1OnlyBounded(_ text: String,
                                        requestedRange: Range<String.Index>? = nil,
                                        fallbackReason: InspectorRedactionFallbackReason) -> Result<InspectorRedactionResult, Layer1RedactionError> {
        let range = requestedRange ?? text.startIndex..<text.endIndex
        switch Layer1RegexRedactor.redactBounded(text,
                                                 requestedRange: range,
                                                 env: envProvider(),
                                                 maxIntervals: budgets.maxLayer1Intervals,
                                                 maxOutputBytes: budgets.maxLayer1OutputBytes) {
        case .failure(let err):
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: "layer1-budget",
                           inBytes: text[range].utf8.count, llmChars: 0, chunks: 0,
                           l1Ms: 0, l2Ms: 0, l1Hits: 0, l2Hits: 0)
            return .failure(err)
        case .success(let layer1):
            return .success(InspectorRedactionResult(
                text: layer1.finalText,
                metadata: InspectorRedactionMetadata(
                    mode: .regexOnly,
                    fallbackReason: fallbackReason,
                    layer1Hits: layer1.hitCount,
                    layer2Hits: 0
                )
            ))
        }
    }

    public func redact(_ text: String,
                       requestedRange: Range<String.Index>? = nil,
                       deadline: ContinuousClock.Instant? = nil) async -> InspectorRedactionResult {
        switch await redactBounded(text, requestedRange: requestedRange, deadline: deadline) {
        case .success(let result):
            return result
        case .failure:
            return InspectorRedactionResult(
                text: "",
                metadata: InspectorRedactionMetadata(mode: .regexOnly, fallbackReason: .error, layer1Hits: 0, layer2Hits: 0)
            )
        }
    }

    public func redactBounded(_ text: String,
                              requestedRange: Range<String.Index>? = nil,
                              deadline: ContinuousClock.Instant? = nil) async -> Result<InspectorRedactionResult, Layer1RedactionError> {
        let range = requestedRange ?? text.startIndex..<text.endIndex
        let inBytes = text[range].utf8.count
        let l1Start = clock()
        let effectiveDeadline = deadline ?? l1Start.advanced(by: budgets.totalDeadline)
        let layer1: Layer1Output
        switch Layer1RegexRedactor.redactBounded(text,
                                                 requestedRange: range,
                                                 env: envProvider(),
                                                 maxIntervals: budgets.maxLayer1Intervals,
                                                 maxOutputBytes: budgets.maxLayer1OutputBytes) {
        case .failure(let err):
            let l1Ms = Self.elapsedMilliseconds(since: l1Start, now: clock())
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: "layer1-budget",
                           inBytes: inBytes, llmChars: 0, chunks: 0,
                           l1Ms: l1Ms, l2Ms: 0, l1Hits: 0, l2Hits: 0)
            return .failure(err)
        case .success(let out):
            layer1 = out
        }
        let l1Ms = Self.elapsedMilliseconds(since: l1Start, now: clock())
        let llmChars = layer1.llmText.count
        let chunkCount = layer1.llmText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? 0
            : SemanticRedactionChunker.chunk(layer1.llmText).count

        guard semanticRedactor.isAvailable else {
            emitDiagnostic(mode: .regexOnly, reason: .unavailable, detail: "model-unavailable",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: 0, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .unavailable))
        }

        if chunkCount == 0 {
            return .success(InspectorRedactionResult(
                text: layer1.finalText,
                metadata: InspectorRedactionMetadata(
                    mode: .hybrid,
                    fallbackReason: nil,
                    layer1Hits: layer1.hitCount,
                    layer2Hits: 0
                )
            ))
        }

        if clock() >= effectiveDeadline {
            emitDiagnostic(mode: .regexOnly, reason: .timeout, detail: "timeout",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: 0, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .timeout))
        }

        let l2Start = clock()
        let rawSpans: [SemanticRedactionSpan]
        do {
            rawSpans = try await semanticRedactor.detectSensitiveSpans(in: layer1.llmText)
        } catch InspectorSemanticRedactionError.unavailable {
            let l2Ms = Self.elapsedMilliseconds(since: l2Start, now: clock())
            emitDiagnostic(mode: .regexOnly, reason: .unavailable, detail: "assets-unavailable",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .unavailable))
        } catch InspectorSemanticRedactionError.timeout {
            let l2Ms = Self.elapsedMilliseconds(since: l2Start, now: clock())
            emitDiagnostic(mode: .regexOnly, reason: .timeout, detail: "timeout",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .timeout))
        } catch InspectorSemanticRedactionError.failed(let detail) {
            let l2Ms = Self.elapsedMilliseconds(since: l2Start, now: clock())
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: detail,
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .error))
        } catch {
            let l2Ms = Self.elapsedMilliseconds(since: l2Start, now: clock())
            let detail = (error is CancellationError) ? "cancelled" : "unexpected-error"
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: detail,
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .error))
        }
        let l2Ms = Self.elapsedMilliseconds(since: l2Start, now: clock())

        if Task.isCancelled {
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: "cancelled",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .error))
        }
        if clock() >= effectiveDeadline {
            emitDiagnostic(mode: .regexOnly, reason: .timeout, detail: "timeout",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .timeout))
        }

        let applied = applySemanticSpans(
            rawSpans,
            to: layer1.finalText,
            initialProtectedRanges: layer1.protectedRanges,
            deadline: effectiveDeadline
        )
        let finalText: String
        let layer2Hits: Int
        switch applied {
        case .success(let pair):
            (finalText, layer2Hits) = pair
        case .failure(.timeout):
            emitDiagnostic(mode: .regexOnly, reason: .timeout, detail: "timeout",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .timeout))
        case .failure(.budget(let detail)):
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: detail,
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .error))
        case .failure(.cancelled):
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: "cancelled",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .error))
        }

        if l2Ms >= Self.slowHybridLogThresholdMs {
            emitDiagnostic(mode: .hybrid, reason: nil, detail: "slow",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: layer2Hits)
        }
        return .success(InspectorRedactionResult(
            text: finalText,
            metadata: InspectorRedactionMetadata(
                mode: .hybrid,
                fallbackReason: nil,
                layer1Hits: layer1.hitCount,
                layer2Hits: layer2Hits
            )
        ))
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

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant,
                                            now: ContinuousClock.Instant) -> Int {
        let c = (now - start).components
        return Int(c.seconds * 1000) + Int(c.attoseconds / 1_000_000_000_000_000)
    }

    private enum SemanticApplyError: Error {
        case timeout
        case cancelled
        case budget(String)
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
                                    initialProtectedRanges: [Range<String.Index>],
                                    deadline: ContinuousClock.Instant) -> Result<(String, Int), SemanticApplyError> {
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

        // Keep `source` immutable and collect literal UTF-16 intervals outside Layer 1 protected ranges.
        let nsSource = source as NSString
        let totalLen = nsSource.length
        let protected: [NSRange] = initialProtectedRanges.map { NSRange($0, in: source) }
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

                if overlapsProtected(found, protected: protected) {
                    searchStart = nextStart
                    continue
                }
                if requiresWordBoundary && !hasIdentifierBoundary(in: nsSource, start: found.location, end: foundEnd) {
                    searchStart = nextStart
                    continue
                }
                guard collected.count < budgets.maxSemanticIntervals else {
                    return .failure(.budget("interval-budget"))
                }
                collected.append(SemanticInterval(start: found.location, end: foundEnd, placeholder: span.placeholder))
                searchStart = nextStart
            }
        }

        if Task.isCancelled { return .failure(.cancelled) }
        if clock() >= deadline { return .failure(.timeout) }
        let merged = Self.coalesceSemanticIntervals(collected)
        guard !merged.isEmpty else { return .success((source, 0)) }

        // Pre-compute exact output byte count before allocating output buffer.
        var outputBytes = 0
        var cursor = 0
        for item in merged {
            if item.start > cursor {
                outputBytes += nsSource.substring(with: NSRange(location: cursor, length: item.start - cursor)).utf8.count
            }
            outputBytes += item.placeholder.utf8.count
            if outputBytes > budgets.maxOutputBytes {
                return .failure(.budget("output-budget"))
            }
            cursor = item.end
        }
        if cursor < totalLen {
            outputBytes += nsSource.substring(with: NSRange(location: cursor, length: totalLen - cursor)).utf8.count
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
