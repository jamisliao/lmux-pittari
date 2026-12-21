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
        excludedRanges: [Range<String.Index>]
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
                if isExcludedContext(proseText) || !hasHandoffIntent(proseText) {
                    idx += 1
                    continue
                }

                // Check for an immediately following code fence with no intervening prose.
                if idx + 1 < blocks.count, case .fence(let fenceRange) = blocks[idx + 1],
                   let fence = fenceByStart[fenceRange.lowerBound] {
                    if fence.infoLanguage == "lmux-command" {
                        // Intro prose belongs to the formal lmux-command fence; do not extract inline backticks as a separate legacy item.
                        idx += 2
                        continue
                    }
                    if shellFenceLanguages.contains(fence.infoLanguage.lowercased()) {
                        let body = String(markdown[fence.bodyRange])
                        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedBody.isEmpty && !hasObviousPlaceholder(trimmedBody) {
                            let sourceRange = proseRange.lowerBound..<fence.fullRange.upperBound
                            let handoff = CommandHandoff(
                                command: body,
                                sourceText: String(markdown[sourceRange]),
                                kind: .legacy
                            )
                            results.append(ExtractedCommandCandidate(handoff: handoff, location: proseRange.lowerBound))
                        }
                        idx += 2
                        continue
                    }
                }

                if let candidate = extractInlineOrPlainCommand(from: proseText) {
                    let handoff = CommandHandoff(
                        command: candidate.command,
                        sourceText: proseText,
                        kind: candidate.kind
                    )
                    results.append(ExtractedCommandCandidate(handoff: handoff, location: proseRange.lowerBound))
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

    private static func isExcludedContext(_ text: String) -> Bool {
        let lower = text.lowercased()
        return excludedPhrases.contains { lower.contains($0) }
    }

    private static let markerExcludingPrefixes: [String] = [
        "我", "我會", "我將", "我已", "我剛", "我先", "我來", "讓我", "幫你",
        "會", "已", "剛", "不", "不用", "無須", "別", "勿", "沒", "沒有",
    ]

    private static let englishMarkerExcludingSingleWords: Set<String> = [
        "i", "i'll", "i've", "i'm", "we", "we'll", "we've", "don't", "never", "not",
    ]

    private static let englishMarkerExcludingTwoWords: Set<String> = [
        "do not", "let me", "i will", "we will",
    ]

    private static func hasHandoffIntent(_ text: String) -> Bool {
        intentMarkerRange(in: text) != nil
    }

    private static func intentMarkerRange(in text: String) -> Range<String.Index>? {
        var best: Range<String.Index>?
        for marker in intentMarkers {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text.range(of: marker, options: .caseInsensitive, range: searchStart..<text.endIndex) {
                if !isExcludedMarkerMatch(marker: marker, range: range, in: text) {
                    if best == nil || range.upperBound > best!.upperBound {
                        best = range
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
            guard let lastChar = prefix.last, lastChar.isLetter || lastChar == "'" else {
                return false
            }
            let words = prefix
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

    private static func extractInlineOrPlainCommand(from prose: String) -> (command: String, kind: CommandHandoff.Kind)? {
        // 1. Check for inline backtick spans after the intent phrase.
        let searchSlice: String
        if let markerRange = intentMarkerRange(in: prose) {
            searchSlice = String(prose[markerRange.upperBound...])
        } else {
            searchSlice = prose
        }
        if let inline = extractBacktickSpan(from: searchSlice) {
            switch inline {
            case .empty:
                return nil
            case .unclosed(let snippet):
                let cleaned = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
                return cleaned.isEmpty ? nil : (cleaned, .ambiguous)
            case .closed(let command):
                let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
                return (trimmed.isEmpty || hasObviousPlaceholder(trimmed)) ? nil : (trimmed, .legacy)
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
            guard !snippet.isEmpty,
                  looksLikeShellCommand(snippet),
                  !hasObviousPlaceholder(snippet) else {
                return nil
            }
            return (snippet, .ambiguous)
        }

        // Clear single-line shell command (must look like ASCII command tokens).
        if looksLikeShellCommand(trimmedTail) && !hasObviousPlaceholder(trimmedTail) {
            return (trimmedTail, .legacy)
        }
        return nil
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
        guard let markerRange = intentMarkerRange(in: line) else { return nil }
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
        // Reject bare numbers or numeric counters followed by non-ASCII prose (e.g. "2 次").
        if firstToken.allSatisfy(\.isNumber) {
            if tokens.count == 1 {
                return false
            }
            if tokens[1].unicodeScalars.contains(where: { !$0.isASCII }) {
                return false
            }
        }
        return true
    }
}
