import Foundation

public struct InspectorOutputRedactor: Sendable {
    private let semanticRedactor: any InspectorSemanticRedactor
    private let envProvider: @Sendable () -> LocalEnvironmentSnapshot

    public init(semanticRedactor: any InspectorSemanticRedactor,
                envProvider: @escaping @Sendable () -> LocalEnvironmentSnapshot = { LocalEnvironmentSnapshot.current() }) {
        self.semanticRedactor = semanticRedactor
        self.envProvider = envProvider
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
                                 fallbackReason: InspectorRedactionFallbackReason) -> InspectorRedactionResult {
        let layer1 = Layer1RegexRedactor.redact(text, env: envProvider())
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

    public func redact(_ text: String) async -> InspectorRedactionResult {
        let layer1 = Layer1RegexRedactor.redact(text, env: envProvider())

        guard semanticRedactor.isAvailable else {
            return fallbackResult(layer1: layer1, reason: .unavailable)
        }

        if layer1.llmText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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

        let rawSpans: [SemanticRedactionSpan]
        do {
            rawSpans = try await semanticRedactor.detectSensitiveSpans(in: layer1.llmText)
        } catch InspectorSemanticRedactionError.unavailable {
            return fallbackResult(layer1: layer1, reason: .unavailable)
        } catch InspectorSemanticRedactionError.timeout {
            return fallbackResult(layer1: layer1, reason: .timeout)
        } catch {
            return fallbackResult(layer1: layer1, reason: .error)
        }

        let (finalText, layer2Hits) = applySemanticSpans(
            rawSpans,
            to: layer1.finalText,
            initialProtectedRanges: layer1.protectedRanges
        )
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

    private func applySemanticSpans(_ spans: [SemanticRedactionSpan],
                                    to source: String,
                                    initialProtectedRanges: [Range<String.Index>]) -> (String, Int) {
        let validSpans = spans.compactMap { span -> SemanticRedactionSpan? in
            let exact = span.exactText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard SemanticRedactionParser.isValidExactSpan(exact),
                  let placeholder = SemanticRedactionParser.normalizePlaceholder(span.placeholder) else {
                return nil
            }
            return SemanticRedactionSpan(exactText: exact, placeholder: placeholder)
        }
        .sorted { $0.exactText.count > $1.exactText.count }

        guard !validSpans.isEmpty else { return (source, 0) }

        // Operate on UTF-16 integer offsets so protected intervals stay exact across replacements.
        let nsText = NSMutableString(string: source)
        var protected: [NSRange] = initialProtectedRanges.map { NSRange($0, in: source) }
        var totalHits = 0

        for span in validSpans {
            let needle = span.exactText
            let needleLen = (needle as NSString).length
            let placeholderLen = (span.placeholder as NSString).length
            let requiresWordBoundary = isShortASCII(needle)
            var searchStart = 0

            while searchStart < nsText.length {
                let found = nsText.range(of: needle, options: [], range: NSRange(location: searchStart, length: nsText.length - searchStart))
                guard found.location != NSNotFound else { break }
                let foundEnd = found.location + found.length

                if overlapsProtected(found, protected: protected) {
                    searchStart = foundEnd
                    continue
                }
                if requiresWordBoundary && !hasIdentifierBoundary(in: nsText, start: found.location, end: foundEnd) {
                    searchStart = foundEnd
                    continue
                }

                nsText.replaceCharacters(in: found, with: span.placeholder)
                let delta = placeholderLen - needleLen
                protected = protected.map { r in
                    if r.location >= foundEnd {
                        return NSRange(location: r.location + delta, length: r.length)
                    }
                    return r
                }
                protected.append(NSRange(location: found.location, length: placeholderLen))
                totalHits += 1
                searchStart = found.location + placeholderLen
            }
        }
        return (nsText as String, totalHits)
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
