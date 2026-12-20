import Foundation

public struct InspectorRedactionBudgets: Sendable, Equatable {
    public let maxLayer1Intervals: Int
    public let maxLayer1OutputBytes: Int
    public let maxSemanticCandidates: Int
    public let maxSemanticCandidateBytes: Int
    public let maxSemanticIntervals: Int
    public let maxOutputBytes: Int
    public let totalDeadline: Duration
    public let semanticTotalTimeout: Duration

    public init(maxLayer1Intervals: Int = 20_000,
                maxLayer1OutputBytes: Int = 4 * 1024 * 1024,
                maxSemanticCandidates: Int = 512,
                maxSemanticCandidateBytes: Int = 64 * 1024,
                maxSemanticIntervals: Int = 20_000,
                maxOutputBytes: Int = 4 * 1024 * 1024,
                totalDeadline: Duration = .seconds(25),
                semanticTotalTimeout: Duration = .seconds(15)) {
        self.maxLayer1Intervals = maxLayer1Intervals
        self.maxLayer1OutputBytes = maxLayer1OutputBytes
        self.maxSemanticCandidates = maxSemanticCandidates
        self.maxSemanticCandidateBytes = maxSemanticCandidateBytes
        self.maxSemanticIntervals = maxSemanticIntervals
        self.maxOutputBytes = maxOutputBytes
        self.totalDeadline = totalDeadline
        self.semanticTotalTimeout = semanticTotalTimeout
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
                                        fallbackReason: InspectorRedactionFallbackReason,
                                        deadline: ContinuousClock.Instant? = nil) -> Result<InspectorRedactionResult, Layer1RedactionError> {
        let range = requestedRange ?? text.startIndex..<text.endIndex
        let effectiveDeadline = deadline ?? clock().advanced(by: budgets.totalDeadline)
        let shouldStop: () -> Bool = { Task.isCancelled || self.clock() >= effectiveDeadline }
        switch Layer1RegexRedactor.redactBounded(text,
                                                 requestedRange: range,
                                                 env: envProvider(),
                                                 maxIntervals: budgets.maxLayer1Intervals,
                                                 maxOutputBytes: budgets.maxLayer1OutputBytes,
                                                 shouldStop: shouldStop) {
        case .failure(let err):
            let detail = Task.isCancelled ? "cancelled" : (clock() >= effectiveDeadline ? "timeout" : "layer1-budget")
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: detail,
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
        let shouldStop: () -> Bool = { Task.isCancelled || self.clock() >= effectiveDeadline }
        let layer1: Layer1Output
        switch Layer1RegexRedactor.redactBounded(text,
                                                 requestedRange: range,
                                                 env: envProvider(),
                                                 maxIntervals: budgets.maxLayer1Intervals,
                                                 maxOutputBytes: budgets.maxLayer1OutputBytes,
                                                 shouldStop: shouldStop) {
        case .failure(let err):
            let now = clock()
            let l1Ms = Self.elapsedMilliseconds(since: l1Start, now: now)
            let detail = Task.isCancelled ? "cancelled" : (now >= effectiveDeadline ? "timeout" : "layer1-budget")
            emitDiagnostic(mode: .regexOnly, reason: .error, detail: detail,
                           inBytes: inBytes, llmChars: 0, chunks: 0,
                           l1Ms: l1Ms, l2Ms: 0, l1Hits: 0, l2Hits: 0)
            return .failure(err)
        case .success(let out):
            layer1 = out
        }
        let l1Ms = Self.elapsedMilliseconds(since: l1Start, now: clock())
        let llmChars = layer1.llmText.count

        // Skip eager chunking of up to 1 MiB when semantic redaction is unavailable.
        guard semanticRedactor.isAvailable else {
            emitDiagnostic(mode: .regexOnly, reason: .unavailable, detail: "model-unavailable",
                           inBytes: inBytes, llmChars: llmChars, chunks: 0,
                           l1Ms: l1Ms, l2Ms: 0, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .unavailable))
        }

        let chunkCount = layer1.llmText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? 0
            : SemanticRedactionChunker.chunk(layer1.llmText).count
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

        let remainingBudget = clock().duration(to: effectiveDeadline)
        guard remainingBudget > .zero else {
            emitDiagnostic(mode: .regexOnly, reason: .timeout, detail: "timeout",
                           inBytes: inBytes, llmChars: llmChars, chunks: chunkCount,
                           l1Ms: l1Ms, l2Ms: 0, l1Hits: layer1.hitCount, l2Hits: 0)
            return .success(fallbackResult(layer1: layer1, reason: .timeout))
        }
        let semanticTimeout = min(remainingBudget, budgets.semanticTotalTimeout)

        let l2Start = clock()
        let rawSpans: [SemanticRedactionSpan]
        do {
            rawSpans = try await semanticRedactor.detectSensitiveSpans(
                in: layer1.llmText,
                maxCandidates: budgets.maxSemanticCandidates,
                maxCandidateBytes: budgets.maxSemanticCandidateBytes,
                totalTimeout: semanticTimeout
            )
        } catch InspectorSemanticRedactionError.unavailable {
            return .success(logAndFallback(layer1, .unavailable, "assets-unavailable", inBytes, llmChars, chunkCount, l1Ms, l2Start))
        } catch InspectorSemanticRedactionError.timeout {
            return .success(logAndFallback(layer1, .timeout, "timeout", inBytes, llmChars, chunkCount, l1Ms, l2Start))
        } catch InspectorSemanticRedactionError.failed(let detail) {
            return .success(logAndFallback(layer1, .error, detail, inBytes, llmChars, chunkCount, l1Ms, l2Start))
        } catch {
            let detail = (error is CancellationError) ? "cancelled" : "unexpected-error"
            return .success(logAndFallback(layer1, .error, detail, inBytes, llmChars, chunkCount, l1Ms, l2Start))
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

        let applied = SemanticSpanApplier.apply(
            rawSpans,
            to: layer1.finalText,
            initialProtectedRanges: layer1.protectedRanges,
            preservedUTF16: layer1.preservedUTF16,
            budgets: budgets,
            deadline: effectiveDeadline,
            clock: clock
        )
        let finalText: String
        let layer2Hits: Int
        switch applied {
        case .success(let pair):
            (finalText, layer2Hits) = pair
        case .failure(.timeout):
            return .success(logAndFallback(layer1, .timeout, "timeout", inBytes, llmChars, chunkCount, l1Ms, l2Start))
        case .failure(.budget(let detail)):
            return .success(logAndFallback(layer1, .error, detail, inBytes, llmChars, chunkCount, l1Ms, l2Start))
        case .failure(.cancelled):
            return .success(logAndFallback(layer1, .error, "cancelled", inBytes, llmChars, chunkCount, l1Ms, l2Start))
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

    private func logAndFallback(_ layer1: Layer1Output,
                                _ reason: InspectorRedactionFallbackReason,
                                _ detail: String,
                                _ inBytes: Int,
                                _ llmChars: Int,
                                _ chunks: Int,
                                _ l1Ms: Int,
                                _ l2Start: ContinuousClock.Instant) -> InspectorRedactionResult {
        let l2Ms = Self.elapsedMilliseconds(since: l2Start, now: clock())
        emitDiagnostic(mode: .regexOnly, reason: reason, detail: detail,
                       inBytes: inBytes, llmChars: llmChars, chunks: chunks,
                       l1Ms: l1Ms, l2Ms: l2Ms, l1Hits: layer1.hitCount, l2Hits: 0)
        return fallbackResult(layer1: layer1, reason: reason)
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
}
