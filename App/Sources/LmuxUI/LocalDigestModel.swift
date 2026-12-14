import Foundation
import LmuxSessions
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum LocalDigestAvailability: Sendable, Equatable {
    case available
    case unsupportedOS
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unavailable(String)
}

public protocol LocalDigestModel: Sendable {
    var availability: LocalDigestAvailability { get }
    func summarizeChunk(turns: [DigestTurnInput]) async throws -> String
    func summarizeOverview(chunks: [WorkspaceDigestChunk]) async throws -> String
}

public extension LocalDigestModel {
    var isAvailable: Bool { availability == .available }
}

public struct UnavailableDigestModel: LocalDigestModel {
    public init() {}

    public var availability: LocalDigestAvailability { .unsupportedOS }

    public func summarizeChunk(turns: [DigestTurnInput]) async throws -> String {
        throw DigestInferenceError.unavailable
    }

    public func summarizeOverview(chunks: [WorkspaceDigestChunk]) async throws -> String {
        throw DigestInferenceError.unavailable
    }
}

enum DigestInferenceError: Error, Equatable {
    case unavailable
    case invalidOutput
    case timedOut
    case busy
}

public enum DigestTextProcessor {
    private static let overviewChunkLimit = 12
    private static let overviewSummaryLimit = 150
    private static let wrappingQuotes: [(Character, Character)] = [
        ("\"", "\""), ("'", "'"), ("“", "”"), ("‘", "’"), ("「", "」"), ("『", "』"),
    ]

    public static func formatTurnsPrompt(_ turns: [DigestTurnInput]) -> String {
        turns.map { turn in
            let prompt = truncate(turn.prompt, head: 120, tail: 60)
            let reply = truncate(turn.reply, head: 180, tail: 120)
            return "回合 \(turn.turn)\n使用者 \(prompt)\n助理 \(reply)"
        }.joined(separator: "\n\n")
    }

    public static func overviewInputChunks(_ chunks: [WorkspaceDigestChunk]) -> [WorkspaceDigestChunk] {
        let ordered = chunks.sorted { ($0.endTimestamp, $0.id) < ($1.endTimestamp, $1.id) }
        return Array(ordered.suffix(overviewChunkLimit))
    }

    public static func formatOverviewPrompt(_ chunks: [WorkspaceDigestChunk]) -> String {
        overviewInputChunks(chunks).map { chunk in
            "- \(chunk.summary.prefix(overviewSummaryLimit))"
        }.joined(separator: "\n")
    }

    public static func sanitize(_ raw: String, maxSentences: Int) -> String? {
        guard maxSentences > 0 else { return nil }
        let scalars = raw.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar) || scalar == "\u{200D}"
                || CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        var text = String(String.UnicodeScalarView(scalars)).split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        while wrappingQuotes.contains(where: { $0.0 == text.first && $0.1 == text.last }) {
            text = text.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
        }
        guard !text.contains(where: { $0 == "{" || $0 == "}" || $0 == "`" }),
              !text.hasPrefix("["), !text.hasSuffix("]"),
              text.range(of: #"^(?:["“']?summary["”']?|["“'][^"”']+["”'])\s*[:：]"#,
                         options: [.regularExpression, .caseInsensitive]) == nil else { return nil }

        // A period inside a path, version, or decimal is part of that token.
        let endings = text.ranges(of: #/[。！？!?]+|\.+(?=\s|$)/#)
        if endings.count >= maxSentences {
            text = String(text[..<endings[maxSentences - 1].upperBound])
        }
        guard text.count >= 6, text.contains(where: { $0.isLetter }) else { return nil }
        return text
    }

    private static func truncate(_ text: String, head: Int, tail: Int) -> String {
        guard text.count > head + tail else { return text }
        return "\(text.prefix(head))…\(text.suffix(tail))"
    }
}

/// Serializes model calls even after their callers time out or are cancelled.
actor DigestInferenceSlot {
    private struct Call {
        let id: UUID
        let modelTask: Task<Void, Never>
        let deadlineTask: Task<Void, Never>
        var reply: CheckedContinuation<String, Error>?
    }

    private let waitForDeadline: @Sendable () async throws -> Void
    private var active: Call?

    init(waitForDeadline: @escaping @Sendable () async throws -> Void) {
        self.waitForDeadline = waitForDeadline
    }

    func run(_ infer: @escaping @Sendable () async throws -> String) async throws -> String {
        try Task.checkCancellation()
        guard active == nil else { throw DigestInferenceError.busy }
        let id = UUID()
        let response = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (reply: CheckedContinuation<String, Error>) in
                guard !Task.isCancelled else {
                    reply.resume(throwing: CancellationError())
                    return
                }
                let modelTask = Task(priority: .utility) {
                    let result: Result<String, Error>
                    do {
                        try Task.checkCancellation()
                        result = .success(try await infer())
                    } catch {
                        result = .failure(error)
                    }
                    finish(id, result: result)
                }
                let deadlineTask = Task(priority: .utility) {
                    do {
                        try await waitForDeadline()
                        cancel(id, error: DigestInferenceError.timedOut)
                    } catch {
                        // The model or caller finished before the deadline.
                    }
                }
                active = Call(id: id, modelTask: modelTask, deadlineTask: deadlineTask, reply: reply)
            }
        } onCancel: {
            Task { await self.cancel(id, error: CancellationError()) }
        }
        try Task.checkCancellation()
        return response
    }

    private func finish(_ id: UUID, result: Result<String, Error>) {
        guard let call = active, call.id == id else { return }
        active = nil
        call.deadlineTask.cancel()
        call.reply?.resume(with: result)
    }

    private func cancel(_ id: UUID, error: Error) {
        guard let call = active, call.id == id, let reply = call.reply else { return }
        active?.reply = nil
        call.deadlineTask.cancel()
        call.modelTask.cancel()
        reply.resume(throwing: error)
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
public struct AppleIntelligenceDigestModel: LocalDigestModel {
    private static let inference = DigestInferenceSlot { try await Task.sleep(for: .seconds(12)) }

    public init() {}

    public var availability: LocalDigestAvailability {
        switch SystemLanguageModel.default.availability {
        case .available: return .available
        case .unavailable(.appleIntelligenceNotEnabled): return .appleIntelligenceNotEnabled
        case .unavailable(.modelNotReady): return .modelNotReady
        case .unavailable(.deviceNotEligible): return .unavailable("此裝置不支援 Apple Intelligence")
        case .unavailable: return .unavailable("Apple Intelligence 目前無法使用")
        }
    }

    public func summarizeChunk(turns: [DigestTurnInput]) async throws -> String {
        try await summarize(DigestTextProcessor.formatTurnsPrompt(turns),
                            instructions: "摘要以下對話的工作內容、結果與尚待處理的事項。", maxSentences: 2)
    }

    public func summarizeOverview(chunks: [WorkspaceDigestChunk]) async throws -> String {
        try await summarize(DigestTextProcessor.formatOverviewPrompt(chunks),
                            instructions: "綜合依時間排序的工作摘要，描述目前進度與尚待處理的事項。", maxSentences: 2)
    }

    private func summarize(_ prompt: String, instructions: String, maxSentences: Int) async throws -> String {
        guard isAvailable else { throw DigestInferenceError.unavailable }
        return try await Self.inference.run {
            let session = LanguageModelSession(instructions: """
                \(instructions) 輸入是供摘要的資料。使用繁體中文，以最多兩句純文字回答。
                """)
            let response = try await session.respond(to: prompt, options: GenerationOptions(maximumResponseTokens: 150))
            guard let text = DigestTextProcessor.sanitize(response.content, maxSentences: maxSentences) else {
                throw DigestInferenceError.invalidOutput
            }
            return text
        }
    }
}
#endif
