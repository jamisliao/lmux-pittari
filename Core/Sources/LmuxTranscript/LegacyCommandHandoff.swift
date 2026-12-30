import Foundation

struct ExtractedCommandCandidate: Sendable {
    let handoff: CommandHandoff
    let location: String.Index
}

enum LegacyCommandHandoff {
    private static let excludedPhrases: [String] = [
        "我已執行", "已經執行", "已幫你執行", "已跑過", "執行結果",
        "我會執行", "我將執行", "接下來我會", "接下來將", "準備執行",
        "不要執行", "請勿執行", "不用執行", "無須執行",
        "例如", "範例", "舉例", "教學",
        "i ran", "i've run", "i have run", "i executed", "i have executed", "already ran",
        "i will run", "i'll run", "i am going to run", "next i'll run", "let me run",
        "do not run", "don't run", "never run", "avoid running",
        "for example", "e.g.", "example:", "sample:"
    ]

    private static let intentMarkers: [String] = [
        "你自己輸入", "請自己輸入", "自行輸入", "手動輸入", "在終端機輸入",
        "在終端機執行", "於終端機執行", "手動執行", "自行執行", "請自己執行",
        "請執行以下指令", "執行以下指令", "執行下列指令", "請執行", "請輸入",
        "手動跑", "自己跑",
        "run this command in your terminal", "run this in your terminal",
        "run in your terminal", "please run manually", "run manually",
        "type this command yourself", "type this yourself", "type yourself",
        "execute this command yourself", "execute this yourself",
        "run the following command", "please run"
    ]

    private static let shellFenceLanguages: Set<String> = [
        "", "sh", "bash", "zsh", "shell", "fish", "console", "text", "plaintext"
    ]

    static func extract(
        from markdown: String,
        fences: [MarkdownFenceBlock],
        excludedRanges: [Range<String.Index>],
        traceEvents: inout [CommandHandoffTraceEvent]
    ) -> [ExtractedCommandCandidate] {
        let lines = MarkdownFenceScanner.lines(in: markdown)
        let blocks = buildContextBlocks(from: markdown, lines: lines, fences: fences, excludedRanges: excludedRanges)
        let fenceByStart = Dictionary(
            fences.filter(\.isClosed).map { ($0.fullRange.lowerBound, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var results: [ExtractedCommandCandidate] = []
        var idx = 0
        while idx < blocks.count {
            let block = blocks[idx]
            switch block {
            case .fence, .boundary:
                idx += 1
            case .prose(let proseRange):
                let proseText = String(markdown[proseRange])
                if let excludedPhrase = matchingExcludedPhrase(in: proseText) {
                    if let anyMatch = firstRawMarkerMatch(in: proseText) {
                        traceEvents.append(CommandHandoffTraceEvent(
                            source: .legacy,
                            outcome: .skipped,
                            reason: "excluded_context",
                            marker: "\(excludedPhrase) / \(anyMatch.marker)",
                            snippetPreview: proseText
                        ))
                    }
                    idx += 1
                    continue
                }

                guard let intentMatch = intentMarkerMatch(in: proseText) else {
                    if let excludedMatch = firstExcludedMarkerMatch(in: proseText) {
                        traceEvents.append(CommandHandoffTraceEvent(
                            source: .legacy,
                            outcome: .skipped,
                            reason: "excluded_marker_prefix",
                            marker: excludedMatch.marker,
                            snippetPreview: proseText
                        ))
                    }
                    idx += 1
                    continue
                }

                // Check for an immediately following code fence with no intervening prose.
                if idx + 1 < blocks.count, case .fence(let fenceRange) = blocks[idx + 1],
                   let fence = fenceByStart[fenceRange.lowerBound] {
                    if fence.infoLanguage == "lmux-command" {
                        // Intro prose belongs to the formal lmux-command fence; do not extract inline backticks as a separate legacy item.
                        traceEvents.append(CommandHandoffTraceEvent(
                            source: .legacy,
                            outcome: .skipped,
                            reason: "intro_for_marked_fence",
                            marker: intentMatch.marker,
                            snippetPreview: proseText
                        ))
                        idx += 2
                        continue
                    }
                    if shellFenceLanguages.contains(fence.infoLanguage.lowercased()) {
                        let body = String(markdown[fence.bodyRange])
                        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmedBody.isEmpty {
                            traceEvents.append(CommandHandoffTraceEvent(
                                source: .legacy,
                                outcome: .skipped,
                                reason: "empty_legacy_fence",
                                marker: intentMatch.marker,
                                snippetPreview: proseText
                            ))
                        } else if hasObviousPlaceholder(trimmedBody) {
                            traceEvents.append(CommandHandoffTraceEvent(
                                source: .legacy,
                                outcome: .skipped,
                                reason: "placeholder",
                                marker: intentMatch.marker,
                                commandPreview: body,
                                snippetPreview: proseText
                            ))
                        } else {
                            let sourceRange = proseRange.lowerBound..<fence.fullRange.upperBound
                            let handoff = CommandHandoff(
                                command: body,
                                sourceText: String(markdown[sourceRange]),
                                kind: .legacy
                            )
                            results.append(ExtractedCommandCandidate(handoff: handoff, location: proseRange.lowerBound))
                            traceEvents.append(CommandHandoffTraceEvent(
                                source: .legacy,
                                outcome: .accepted,
                                reason: "legacy_fenced",
                                marker: intentMatch.marker,
                                kind: .legacy,
                                commandPreview: body,
                                snippetPreview: proseText
                            ))
                        }
                        idx += 2
                        continue
                    }
                }

                if let candidate = extractInlineOrPlainCommand(
                    from: proseText,
                    intentMatch: intentMatch,
                    traceEvents: &traceEvents
                ) {
                    let handoff = CommandHandoff(
                        command: candidate.command,
                        sourceText: proseText,
                        kind: candidate.kind
                    )
                    results.append(ExtractedCommandCandidate(handoff: handoff, location: proseRange.lowerBound))
                    traceEvents.append(CommandHandoffTraceEvent(
                        source: .legacy,
                        outcome: .accepted,
                        reason: candidate.reason,
                        marker: intentMatch.marker,
                        kind: candidate.kind,
                        commandPreview: candidate.command,
                        snippetPreview: proseText
                    ))
                }
                idx += 1
            }
        }
        return results
    }

    private enum ContextBlock {
        case prose(Range<String.Index>)
        case fence(Range<String.Index>)
        case boundary
    }

    private static func buildContextBlocks(
        from text: String,
        lines: [MarkdownLine],
        fences: [MarkdownFenceBlock],
        excludedRanges: [Range<String.Index>]
    ) -> [ContextBlock] {
        var blocks: [ContextBlock] = []
        var currentStart: String.Index?
        var currentEnd: String.Index?

        func flushProse() {
            if let start = currentStart, let end = currentEnd, start < end {
                blocks.append(.prose(start..<end))
            }
            currentStart = nil
            currentEnd = nil
        }

        var lineIdx = 0
        while lineIdx < lines.count {
            let line = lines[lineIdx]
            let lineStart = line.contentRange.lowerBound

            if let excluded = excludedRanges.first(where: { $0.contains(lineStart) }) {
                flushProse()
                blocks.append(.boundary)
                while lineIdx < lines.count && lines[lineIdx].contentRange.lowerBound < excluded.upperBound {
                    lineIdx += 1
                }
                continue
            }

            if let fence = fences.first(where: { $0.fullRange.contains(lineStart) }) {
                flushProse()
                blocks.append(.fence(fence.fullRange))
                while lineIdx < lines.count && lines[lineIdx].contentRange.lowerBound < fence.fullRange.upperBound {
                    lineIdx += 1
                }
                continue
            }

            let content = String(text[line.contentRange])
            let trimmed = content.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushProse()
                lineIdx += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushProse()
                blocks.append(.boundary)
                lineIdx += 1
                continue
            }

            if isHeadingOrListBoundary(trimmed) {
                flushProse()
                if trimmed.hasPrefix("#") {
                    blocks.append(.boundary)
                    lineIdx += 1
                    continue
                }
            }

            if currentStart == nil {
                currentStart = line.contentRange.lowerBound
            }
            currentEnd = line.contentRange.upperBound
            lineIdx += 1
        }

        flushProse()
        return blocks
    }

    private static func isHeadingOrListBoundary(_ trimmed: String) -> Bool {
        if trimmed.hasPrefix("#") {
            return true
        }
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            return true
        }
        if let dotIdx = trimmed.firstIndex(of: "."), dotIdx > trimmed.startIndex {
            let prefix = trimmed[..<dotIdx]
            if prefix.allSatisfy(\.isNumber) {
                let afterDot = trimmed.index(after: dotIdx)
                if afterDot < trimmed.endIndex && trimmed[afterDot] == " " {
                    return true
                }
            }
        }
        return false
    }

    private static func matchingExcludedPhrase(in text: String) -> String? {
        let lower = text.lowercased()
        return excludedPhrases.first { lower.contains($0) }
    }

    private struct IntentMarkerMatch {
        let marker: String
        let range: Range<String.Index>
    }

    private static let markerExcludingPrefixes: [String] = [
        "我", "我會", "我將", "我已", "我剛", "我先", "我來", "讓我", "幫你",
        "會", "已", "剛", "不", "不要", "不用", "不必", "無須", "無需", "不需要", "別", "勿", "沒", "沒有",
    ]

    private static let englishMarkerExcludingSingleWords: Set<String> = [
        "i", "i'll", "i've", "i'm", "we", "we'll", "we've", "don't", "never", "not",
    ]

    private static let englishMarkerExcludingTwoWords: Set<String> = [
        "do not", "let me", "i will", "we will",
    ]

    private static func firstRawMarkerMatch(in text: String) -> IntentMarkerMatch? {
        for marker in intentMarkers {
            if let range = text.range(of: marker, options: .caseInsensitive) {
                return IntentMarkerMatch(marker: marker, range: range)
            }
        }
        return nil
    }

    private static func firstExcludedMarkerMatch(in text: String) -> IntentMarkerMatch? {
        for marker in intentMarkers {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text.range(of: marker, options: .caseInsensitive, range: searchStart..<text.endIndex) {
                if isExcludedMarkerMatch(marker: marker, range: range, in: text) {
                    return IntentMarkerMatch(marker: marker, range: range)
                }
                searchStart = range.upperBound
            }
        }
        return nil
    }

    private static func intentMarkerMatch(in text: String) -> IntentMarkerMatch? {
        var best: IntentMarkerMatch?
        for marker in intentMarkers {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text.range(of: marker, options: .caseInsensitive, range: searchStart..<text.endIndex) {
                if !isExcludedMarkerMatch(marker: marker, range: range, in: text) {
                    if best == nil || range.upperBound > best!.range.upperBound {
                        best = IntentMarkerMatch(marker: marker, range: range)
                    }
                }
                searchStart = range.upperBound
            }
        }
        return best
    }

    private static func isExcludedMarkerMatch(
        marker: String,
        range: Range<String.Index>,
        in text: String
    ) -> Bool {
        let prefix = text[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        guard !prefix.isEmpty else { return false }
        if marker.unicodeScalars.first?.isASCII == true {
            let normalized = prefix.replacingOccurrences(of: "\u{2019}", with: "'")
            guard let lastChar = normalized.last, lastChar.isLetter || lastChar == "'" else {
                return false
            }
            let words = normalized
                .lowercased()
                .split { !($0.isLetter || $0 == "'") }
            if let last = words.last, englishMarkerExcludingSingleWords.contains(String(last)) {
                return true
            }
            if words.count >= 2 {
                let lastTwo = "\(words[words.count - 2]) \(words[words.count - 1])"
                if englishMarkerExcludingTwoWords.contains(lastTwo) {
                    return true
                }
            }
            return false
        }
        return markerExcludingPrefixes.contains { prefix.hasSuffix($0) }
    }

    private static func extractInlineOrPlainCommand(
        from prose: String,
        intentMatch: IntentMarkerMatch,
        traceEvents: inout [CommandHandoffTraceEvent]
    ) -> (command: String, kind: CommandHandoff.Kind, reason: String)? {
        // 1. Check for inline backtick spans after the intent phrase.
        let searchSlice = String(prose[intentMatch.range.upperBound...])
        if let inline = extractBacktickSpan(from: searchSlice) {
            switch inline {
            case .empty:
                traceEvents.append(CommandHandoffTraceEvent(
                    source: .legacy,
                    outcome: .skipped,
                    reason: "empty_inline_backtick",
                    marker: intentMatch.marker,
                    snippetPreview: prose
                ))
                return nil
            case .unclosed(let snippet):
                let cleaned = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned.isEmpty ? nil : (cleaned, .ambiguous, "legacy_unclosed_backtick")
            case .closed(let command):
                let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    return nil
                }
                if hasObviousPlaceholder(trimmed) {
                    traceEvents.append(CommandHandoffTraceEvent(
                        source: .legacy,
                        outcome: .skipped,
                        reason: "placeholder",
                        marker: intentMatch.marker,
                        commandPreview: trimmed,
                        snippetPreview: prose
                    ))
                    return nil
                }
                return (trimmed, .legacy, "legacy_inline")
            }
        }

        // 2. Single-line plain command after colon or intent phrase.
        let lines = prose.split(whereSeparator: \.isNewline)
        guard lines.count == 1 else { return nil }
        let singleLine = String(lines[0])

        guard let tail = extractPlainTail(from: singleLine) else {
            return nil
        }
        let trimmedTail = tail.trimmingCharacters(in: .whitespaces)
        guard !trimmedTail.isEmpty else { return nil }

        // Check for trailing prose clauses / punctuation indicating uncertain command boundary.
        let ambiguousSeparators = ["，", "。", "、", "；", "（", "(", ", then", " and then", " then "]
        if let sepRange = earliestRange(of: ambiguousSeparators, in: trimmedTail) {
            let snippet = String(trimmedTail[..<sepRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            guard !snippet.isEmpty else { return nil }
            if !looksLikeShellCommand(snippet) {
                traceEvents.append(CommandHandoffTraceEvent(
                    source: .legacy,
                    outcome: .skipped,
                    reason: "ambiguous_not_shell_command",
                    marker: intentMatch.marker,
                    commandPreview: snippet,
                    snippetPreview: prose
                ))
                return nil
            }
            if hasObviousPlaceholder(snippet) {
                traceEvents.append(CommandHandoffTraceEvent(
                    source: .legacy,
                    outcome: .skipped,
                    reason: "placeholder",
                    marker: intentMatch.marker,
                    commandPreview: snippet,
                    snippetPreview: prose
                ))
                return nil
            }
            return (snippet, .ambiguous, "legacy_ambiguous")
        }

        // Clear single-line shell command (must look like ASCII command tokens).
        if !looksLikeShellCommand(trimmedTail) {
            traceEvents.append(CommandHandoffTraceEvent(
                source: .legacy,
                outcome: .skipped,
                reason: "plain_not_shell_command",
                marker: intentMatch.marker,
                commandPreview: trimmedTail,
                snippetPreview: prose
            ))
            return nil
        }
        if hasObviousPlaceholder(trimmedTail) {
            traceEvents.append(CommandHandoffTraceEvent(
                source: .legacy,
                outcome: .skipped,
                reason: "placeholder",
                marker: intentMatch.marker,
                commandPreview: trimmedTail,
                snippetPreview: prose
            ))
            return nil
        }
        return (trimmedTail, .legacy, "legacy_plain")
    }

    private static func hasObviousPlaceholder(_ command: String) -> Bool {
        if command.contains("<...>") { return true }
        // Match unreplaced placeholder tokens like <token>, <path>, <change-name> (no whitespace inside <...>).
        var idx = command.startIndex
        while idx < command.endIndex {
            if command[idx] == "<" {
                let afterOpen = command.index(after: idx)
                if afterOpen < command.endIndex,
                   let firstScalar = command[afterOpen].unicodeScalars.first,
                   CharacterSet.letters.contains(firstScalar) || firstScalar == "_" {
                    var scan = afterOpen
                    var valid = true
                    while scan < command.endIndex && command[scan] != ">" {
                        let ch = command[scan]
                        if ch.isWhitespace || ch == "<" || ch == "/" || ch == "=" {
                            valid = false
                            break
                        }
                        scan = command.index(after: scan)
                    }
                    if valid && scan < command.endIndex && command[scan] == ">" {
                        return true
                    }
                }
            }
            idx = command.index(after: idx)
        }
        return false
    }

    private enum BacktickResult {
        case empty
        case closed(String)
        case unclosed(String)
    }

    private static func extractBacktickSpan(from text: String) -> BacktickResult? {
        guard let firstTick = text.firstIndex(of: "`") else { return nil }
        var tickEnd = firstTick
        while tickEnd < text.endIndex && text[tickEnd] == "`" {
            tickEnd = text.index(after: tickEnd)
        }
        let tickCount = text.distance(from: firstTick, to: tickEnd)
        let delimiter = String(repeating: "`", count: tickCount)

        if let closingRange = text.range(of: delimiter, range: tickEnd..<text.endIndex) {
            let content = String(text[tickEnd..<closingRange.lowerBound])
            if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .empty
            }
            return .closed(content)
        }

        // Handle empty double-backtick `` alone on a line.
        if tickCount >= 2 && tickEnd == text.endIndex {
            return .empty
        }
        let remainder = String(text[tickEnd...])
        return .unclosed(remainder)
    }

    private static func extractPlainTail(from line: String) -> String? {
        guard let markerRange = intentMarkerMatch(in: line)?.range else { return nil }
        var tail = String(line[markerRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        if tail.hasPrefix("：") {
            tail = String(tail.dropFirst()).trimmingCharacters(in: .whitespaces)
        } else if tail.hasPrefix(":") && !tail.hasPrefix("://") {
            tail = String(tail.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return tail.isEmpty ? nil : tail
    }

    private static func earliestRange(of needles: [String], in text: String) -> Range<String.Index>? {
        var earliest: Range<String.Index>?
        for needle in needles {
            if let r = text.range(of: needle, options: .caseInsensitive) {
                if earliest == nil || r.lowerBound < earliest!.lowerBound {
                    earliest = r
                }
            }
        }
        return earliest
    }

    private static func looksLikeShellCommand(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first else { return false }
        let isAsciiStart = first.isASCII && (CharacterSet.alphanumerics.contains(first) || first == "." || first == "/" || first == "~" || first == "_")
        guard isAsciiStart else { return false }
        // Reject obvious non-command prose ending with sentence punctuation.
        if text.hasSuffix(".") && !text.hasSuffix("..") && !text.hasSuffix(" .") {
            return false
        }
        let tokens = text.split(whereSeparator: \.isWhitespace)
        guard let firstToken = tokens.first else { return false }
        // Reject bare variable/parameter assignments without a command (e.g. "N=2").
        if tokens.count == 1 && firstToken.contains("=") {
            return false
        }
        // Reject bare numbers, numeric counters (e.g. "2 次", "2 times"), and digit-leading non-ASCII counters (e.g. "2次").
        if firstToken.allSatisfy(\.isNumber) {
            return false
        }
        if first.isASCII && CharacterSet.decimalDigits.contains(first)
            && firstToken.unicodeScalars.contains(where: { !$0.isASCII }) {
            return false
        }
        return true
    }
}
