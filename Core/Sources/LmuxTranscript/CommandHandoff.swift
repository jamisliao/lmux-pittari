import Foundation

/// A command handoff candidate extracted from an assistant's Markdown reply.
public struct CommandHandoff: Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case marked
        case legacy
        case ambiguous
        case beatNext
    }

    public let command: String
    public let sourceText: String
    public let kind: Kind

    public init(command: String, sourceText: String, kind: Kind) {
        self.command = command
        self.sourceText = sourceText
        self.kind = kind
    }

    /// Extracts command handoffs from a complete or streaming Markdown reply.
    public static func extract(from markdown: String) -> [CommandHandoff] {
        extractWithTrace(from: markdown).handoffs
    }

    /// Extracts command handoffs together with a structured trace of parser decisions.
    public static func extractWithTrace(from markdown: String) -> CommandHandoffExtraction {
        guard !markdown.isEmpty else {
            return CommandHandoffExtraction(handoffs: [], trace: CommandHandoffTrace(events: []))
        }
        let fences = MarkdownFenceScanner.scan(markdown)
        var candidates: [ExtractedCommandCandidate] = []
        var traceEvents: [CommandHandoffTraceEvent] = []

        let beatResult = BeatHandoffNext.extract(from: markdown, fences: fences)
        candidates.append(contentsOf: beatResult.candidates)
        for item in beatResult.candidates {
            traceEvents.append(CommandHandoffTraceEvent(
                source: .beatNext,
                outcome: .accepted,
                reason: "beat_handoff_next",
                kind: item.handoff.kind,
                commandPreview: item.handoff.command,
                snippetPreview: item.handoff.sourceText
            ))
        }

        for fence in fences where fence.infoLanguage == "lmux-command" {
            guard fence.isClosed else {
                traceEvents.append(CommandHandoffTraceEvent(
                    source: .marked,
                    outcome: .skipped,
                    reason: "unclosed_marked_fence",
                    snippetPreview: String(markdown[fence.fullRange])
                ))
                continue
            }
            if beatResult.reservedRanges.contains(where: { $0.contains(fence.fullRange.lowerBound) }) {
                traceEvents.append(CommandHandoffTraceEvent(
                    source: .marked,
                    outcome: .skipped,
                    reason: "reserved_in_beat_handoff",
                    snippetPreview: String(markdown[fence.fullRange])
                ))
                continue
            }
            let body = String(markdown[fence.bodyRange])
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                traceEvents.append(CommandHandoffTraceEvent(
                    source: .marked,
                    outcome: .skipped,
                    reason: "empty_marked_fence",
                    snippetPreview: String(markdown[fence.fullRange])
                ))
                continue
            }
            let handoff = CommandHandoff(
                command: body,
                sourceText: String(markdown[fence.fullRange]),
                kind: .marked
            )
            candidates.append(ExtractedCommandCandidate(handoff: handoff, location: fence.fullRange.lowerBound))
            traceEvents.append(CommandHandoffTraceEvent(
                source: .marked,
                outcome: .accepted,
                reason: "marked_fence",
                kind: .marked,
                commandPreview: body,
                snippetPreview: handoff.sourceText
            ))
        }

        let legacy = LegacyCommandHandoff.extract(
            from: markdown,
            fences: fences,
            excludedRanges: beatResult.reservedRanges,
            traceEvents: &traceEvents
        )
        candidates.append(contentsOf: legacy)

        let merged = mergeCandidates(candidates, traceEvents: &traceEvents)
        return CommandHandoffExtraction(handoffs: merged, trace: CommandHandoffTrace(events: traceEvents))
    }

    static func mergeCandidates(
        _ candidates: [ExtractedCommandCandidate],
        traceEvents: inout [CommandHandoffTraceEvent]
    ) -> [CommandHandoff] {
        let sorted = candidates.sorted { $0.location < $1.location }
        var orderedKeys: [String] = []
        var bestByKey: [String: CommandHandoff] = [:]

        for item in sorted {
            let key = deduplicationKey(for: item.handoff.command)
            guard !key.isEmpty else { continue }
            if let existing = bestByKey[key] {
                if priority(of: item.handoff.kind) > priority(of: existing.kind) {
                    bestByKey[key] = item.handoff
                    traceEvents.append(CommandHandoffTraceEvent(
                        source: .merge,
                        outcome: .deduplicated,
                        reason: "dedup_replaced_with_higher_priority",
                        kind: item.handoff.kind,
                        commandPreview: item.handoff.command
                    ))
                } else {
                    traceEvents.append(CommandHandoffTraceEvent(
                        source: .merge,
                        outcome: .deduplicated,
                        reason: "dedup_kept_existing",
                        kind: existing.kind,
                        commandPreview: item.handoff.command
                    ))
                }
            } else {
                orderedKeys.append(key)
                bestByKey[key] = item.handoff
            }
        }

        return orderedKeys.compactMap { bestByKey[$0] }
    }

    private static func deduplicationKey(for command: String) -> String {
        command.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func priority(of kind: Kind) -> Int {
        switch kind {
        case .beatNext: return 4
        case .marked: return 3
        case .legacy: return 2
        case .ambiguous: return 1
        }
    }
}

struct MarkdownLine: Sendable {
    /// Range of line content excluding trailing line ending (`\n` or `\r\n`).
    let contentRange: Range<String.Index>
    /// Range including trailing line ending.
    let fullRange: Range<String.Index>
}

struct MarkdownFenceBlock: Sendable {
    let fullRange: Range<String.Index>
    let bodyRange: Range<String.Index>
    let infoString: String
    let infoLanguage: String
    let fenceChar: Character
    let fenceLength: Int
    let isClosed: Bool
}

enum MarkdownFenceScanner {
    static func lines(in text: String) -> [MarkdownLine] {
        var result: [MarkdownLine] = []
        var index = text.startIndex
        while index < text.endIndex {
            let lineStart = index
            while index < text.endIndex {
                let ch = text[index]
                if ch == "\n" || ch == "\r" || ch == "\r\n" {
                    break
                }
                index = text.index(after: index)
            }
            let contentEnd = index
            if index < text.endIndex {
                index = text.index(after: index)
            }
            result.append(MarkdownLine(contentRange: lineStart..<contentEnd, fullRange: lineStart..<index))
        }
        return result
    }

    static func scan(_ text: String) -> [MarkdownFenceBlock] {
        let allLines = lines(in: text)
        var blocks: [MarkdownFenceBlock] = []
        var openFence: (
            startLine: MarkdownLine,
            char: Character,
            length: Int,
            info: String,
            bodyStart: String.Index
        )?

        for line in allLines {
            let content = text[line.contentRange]
            if let open = openFence {
                if isClosingFence(content, char: open.char, minLength: open.length) {
                    let bodyEnd = line.contentRange.lowerBound > open.bodyStart
                        ? prevLineBreakStart(in: text, before: line.contentRange.lowerBound, floor: open.bodyStart)
                        : open.bodyStart
                    let infoLang = firstInfoToken(open.info)
                    blocks.append(MarkdownFenceBlock(
                        fullRange: open.startLine.contentRange.lowerBound..<line.contentRange.upperBound,
                        bodyRange: open.bodyStart..<bodyEnd,
                        infoString: open.info,
                        infoLanguage: infoLang,
                        fenceChar: open.char,
                        fenceLength: open.length,
                        isClosed: true
                    ))
                    openFence = nil
                }
                continue
            }

            if let opening = parseOpeningFence(content) {
                let bodyStart = line.fullRange.upperBound
                openFence = (
                    startLine: line,
                    char: opening.char,
                    length: opening.length,
                    info: opening.info,
                    bodyStart: bodyStart
                )
            }
        }

        if let open = openFence {
            let infoLang = firstInfoToken(open.info)
            blocks.append(MarkdownFenceBlock(
                fullRange: open.startLine.contentRange.lowerBound..<text.endIndex,
                bodyRange: open.bodyStart..<text.endIndex,
                infoString: open.info,
                infoLanguage: infoLang,
                fenceChar: open.char,
                fenceLength: open.length,
                isClosed: false
            ))
        }

        return blocks
    }

    private static func prevLineBreakStart(
        in text: String,
        before index: String.Index,
        floor: String.Index
    ) -> String.Index {
        guard index > floor else { return floor }
        let prev = text.index(before: index)
        let ch = text[prev]
        if ch == "\r\n" || ch == "\n" || ch == "\r" {
            return prev
        }
        return index
    }

    private static func parseOpeningFence(_ line: Substring) -> (char: Character, length: Int, info: String)? {
        var idx = line.startIndex
        var leadingSpaces = 0
        while idx < line.endIndex && line[idx] == " " && leadingSpaces < 3 {
            leadingSpaces += 1
            idx = line.index(after: idx)
        }
        guard idx < line.endIndex else { return nil }
        let char = line[idx]
        guard char == "`" || char == "~" else { return nil }

        var length = 0
        while idx < line.endIndex && line[idx] == char {
            length += 1
            idx = line.index(after: idx)
        }
        guard length >= 3 else { return nil }

        let info = String(line[idx...]).trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        if char == "`" && info.contains("`") {
            return nil
        }
        return (char, length, info)
    }

    private static func isClosingFence(_ line: Substring, char: Character, minLength: Int) -> Bool {
        var idx = line.startIndex
        var leadingSpaces = 0
        while idx < line.endIndex && line[idx] == " " && leadingSpaces < 3 {
            leadingSpaces += 1
            idx = line.index(after: idx)
        }
        guard idx < line.endIndex && line[idx] == char else { return false }

        var length = 0
        while idx < line.endIndex && line[idx] == char {
            length += 1
            idx = line.index(after: idx)
        }
        guard length >= minLength else { return false }

        while idx < line.endIndex {
            let c = line[idx]
            if c != " " && c != "\t" {
                return false
            }
            idx = line.index(after: idx)
        }
        return true
    }

    private static func firstInfoToken(_ info: String) -> String {
        let trimmed = info.trimmingCharacters(in: .whitespaces)
        guard let spaceIdx = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
            return trimmed
        }
        return String(trimmed[..<spaceIdx])
    }
}
