import Foundation

/// A single decision recorded while extracting command handoffs from an assistant reply.
public struct CommandHandoffTraceEvent: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Equatable, Sendable {
        case beatNext
        case marked
        case legacy
        case merge
    }

    public enum Outcome: String, Codable, Equatable, Sendable {
        case accepted
        case skipped
        case deduplicated
    }

    public let source: Source
    public let outcome: Outcome
    public let reason: String
    public let marker: String?
    public let kind: CommandHandoff.Kind?
    public let commandPreview: String?
    public let snippetPreview: String?

    public init(
        source: Source,
        outcome: Outcome,
        reason: String,
        marker: String? = nil,
        kind: CommandHandoff.Kind? = nil,
        commandPreview: String? = nil,
        snippetPreview: String? = nil
    ) {
        self.source = source
        self.outcome = outcome
        self.reason = reason
        self.marker = marker
        self.kind = kind
        self.commandPreview = commandPreview.map { Self.preview($0) }
        self.snippetPreview = snippetPreview.map { Self.preview($0) }
    }

    public static let maxPreviewLength = 200

    static func preview(_ raw: String, limit: Int = maxPreviewLength) -> String {
        let collapsed = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > limit else { return collapsed }
        let cutoff = max(0, limit - 1)
        return String(collapsed.prefix(cutoff)) + "…"
    }
}

/// Structured trace of all extraction decisions for a single assistant reply.
public struct CommandHandoffTrace: Codable, Equatable, Sendable {
    public let events: [CommandHandoffTraceEvent]

    public init(events: [CommandHandoffTraceEvent]) {
        self.events = events
    }
}

/// Combined result of extracting command handoffs together with diagnostic trace events.
public struct CommandHandoffExtraction: Equatable, Sendable {
    public let handoffs: [CommandHandoff]
    public let trace: CommandHandoffTrace

    public init(handoffs: [CommandHandoff], trace: CommandHandoffTrace) {
        self.handoffs = handoffs
        self.trace = trace
    }
}
