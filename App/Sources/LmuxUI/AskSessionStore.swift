import Foundation
import Observation
import LmuxHooks
import LmuxSessions
import LmuxTranscript
import Security

/// Locally loaded file snippet referenced by an ask question.
public struct AskFileRefResult: Sendable, Equatable, Identifiable {
    public var id: String
    public var raw: String
    public var relativePath: String
    public var resolvedURL: URL?
    public var approvedRoot: PreviewRoot?
    public var startLine: Int?
    public var endLine: Int?
    public var lines: [String]
    public var truncated: Bool
    public var errorMessage: String?

    public init(
        id: String,
        raw: String,
        relativePath: String,
        resolvedURL: URL? = nil,
        approvedRoot: PreviewRoot? = nil,
        startLine: Int? = nil,
        endLine: Int? = nil,
        lines: [String] = [],
        truncated: Bool = false,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.raw = raw
        self.relativePath = relativePath
        self.resolvedURL = resolvedURL
        self.approvedRoot = approvedRoot
        self.startLine = startLine
        self.endLine = endLine
        self.lines = lines
        self.truncated = truncated
        self.errorMessage = errorMessage
    }
}

/// Locally loaded git diff hunks referenced by an ask question.
public struct AskGitDiffRefResult: Sendable, Equatable, Identifiable {
    public var id: String
    public var relativePath: String
    public var lines: [GitDiffLine]
    public var truncated: Bool
    public var errorMessage: String?

    public init(
        id: String,
        relativePath: String,
        lines: [GitDiffLine] = [],
        truncated: Bool = false,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.relativePath = relativePath
        self.lines = lines
        self.truncated = truncated
        self.errorMessage = errorMessage
    }
}

/// Zero-token session context assembled locally for display alongside an ask form.
public struct AskSessionContext: Sendable, Equatable {
    public var sessionTitle: String?
    public var initialGoal: String?
    public var recentTurns: [TranscriptTurnDigest]
    public var touchedFiles: [String]
    public var recentTools: [String]
    public var gitBranch: String?
    public var gitChangedCount: Int
    public var workspaceOverview: String?
    public var recentDigestChunks: [WorkspaceDigestChunk]

    public init(
        sessionTitle: String? = nil,
        initialGoal: String? = nil,
        recentTurns: [TranscriptTurnDigest] = [],
        touchedFiles: [String] = [],
        recentTools: [String] = [],
        gitBranch: String? = nil,
        gitChangedCount: Int = 0,
        workspaceOverview: String? = nil,
        recentDigestChunks: [WorkspaceDigestChunk] = []
    ) {
        self.sessionTitle = sessionTitle
        self.initialGoal = initialGoal
        self.recentTurns = recentTurns
        self.touchedFiles = touchedFiles
        self.recentTools = recentTools
        self.gitBranch = gitBranch
        self.gitChangedCount = gitChangedCount
        self.workspaceOverview = workspaceOverview
        self.recentDigestChunks = recentDigestChunks
    }

    public var isEmpty: Bool {
        sessionTitle == nil
            && initialGoal == nil
            && recentTurns.isEmpty
            && touchedFiles.isEmpty
            && recentTools.isEmpty
            && gitBranch == nil
            && gitChangedCount == 0
            && (workspaceOverview?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && recentDigestChunks.isEmpty
    }

    mutating func clearTranscriptFields() {
        sessionTitle = nil
        initialGoal = nil
        recentTurns = []
        touchedFiles = []
        recentTools = []
    }
}

/// The conversation and workspace that issued an Ask, captured before any asynchronous read.
struct AskContextSource: Equatable, Sendable {
    let paneID: String
    let sessionID: String?
    let transcriptPath: String?
    let cwd: String?

    init(paneID: String, sessionID: String?, transcriptPath: String?, cwd: String?) {
        self.paneID = paneID
        self.sessionID = sessionID
        self.transcriptPath = transcriptPath.flatMap { $0.isEmpty ? nil : $0 }
        self.cwd = cwd.map(canonicalDigestCwd).flatMap { $0.isEmpty ? nil : $0 }
    }

    func matches(_ invalidation: DigestInvalidation) -> Bool {
        if sessionID == invalidation.sessionID { return true }
        guard let transcriptPath, let invalidatedPath = invalidation.path else { return false }
        if transcriptPath == invalidatedPath { return true }
        let canonicalPath = canonicalDigestCwd(transcriptPath)
        return !canonicalPath.isEmpty && canonicalPath == canonicalDigestCwd(invalidatedPath)
    }
}

/// Terminal outcome delivered to a waiting `ask-wait` client.
public struct AskWaitOutcome: Sendable, Equatable {
    public var status: String
    public var answers: [AskAnswer]
    public var note: String?

    public init(status: String, answers: [AskAnswer] = [], note: String? = nil) {
        self.status = status
        self.answers = answers
        self.note = note
    }
}

/// Errors thrown when creating an ask session fails capacity or identity checks.
public enum AskSessionError: Error, Equatable, CustomStringConvertible {
    case paneCapacityExceeded(Int)
    case globalCapacityExceeded(Int)
    case duplicateSessionID(String)

    public var description: String {
        switch self {
        case .paneCapacityExceeded(let cap):
            return "pending ask limit reached for this pane (\(cap))"
        case .globalCapacityExceeded(let cap):
            return "global pending ask limit reached (\(cap))"
        case .duplicateSessionID(let id):
            return "duplicate ask session id: \(id)"
        }
    }
}

/// Observable ask session bound to a single pane with editable answer drafts.
@MainActor
@Observable
public final class AskSession: Identifiable {
    public let id: String
    public let paneID: String
    public let createdInsidePane: Bool
    public let spec: AskSpec
    public var context: AskSessionContext?
    public var isLoadingContext: Bool
    public var loadedFileRefs: [String: [AskFileRefResult]]
    public var loadedGitDiffs: [String: [AskGitDiffRefResult]]
    public var draftSelected: [String: [String]]
    public var draftFreeText: [String: String]
    public var scrollToQuestionID: String?
    private(set) var contextSource: AskContextSource?
    var legacyContextGeneration = UUID()
    var digestContextGeneration = UUID()
    fileprivate var publishedWorkspaceDigest: WorkspaceDigestSnapshot?
    var capturedToolEntries: [ToolCallEntry] = []

    var hasInvalidWorkspaceDigest: Bool { publishedWorkspaceDigest?.isCurrent() == false }

    var contextForPresentation: AskSessionContext? {
        guard var context, hasInvalidWorkspaceDigest else { return context }
        context.workspaceOverview = nil
        context.recentDigestChunks = []
        return context
    }

    public init(
        id: String,
        paneID: String,
        createdInsidePane: Bool,
        spec: AskSpec,
        isLoadingContext: Bool = false
    ) {
        self.id = id
        self.paneID = paneID
        self.createdInsidePane = createdInsidePane
        self.spec = spec
        self.isLoadingContext = isLoadingContext
        self.loadedFileRefs = [:]
        self.loadedGitDiffs = [:]
        self.draftSelected = [:]
        self.draftFreeText = [:]
    }

    convenience init(id: String, paneID: String, createdInsidePane: Bool, spec: AskSpec, source: AskContextSource?) {
        self.init(id: id, paneID: paneID, createdInsidePane: createdInsidePane, spec: spec)
        self.contextSource = source
    }

    public func isQuestionAnswered(_ q: AskQuestion) -> Bool {
        if !(draftSelected[q.id] ?? []).isEmpty { return true }
        if q.allowFreeText {
            let trimmed = (draftFreeText[q.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return true }
        }
        return false
    }

    public var answeredCount: Int {
        spec.questions.reduce(0) { $0 + (isQuestionAnswered($1) ? 1 : 0) }
    }

    public var isAllAnswered: Bool {
        !spec.questions.isEmpty && answeredCount == spec.questions.count
    }

    public var firstUnansweredQuestionID: String? {
        spec.questions.first { !isQuestionAnswered($0) }?.id
    }

    public func buildAnswers() -> [AskAnswer] {
        spec.questions.map { q in
            AskAnswer(
                id: q.id,
                header: q.header,
                question: q.question,
                selected: draftSelected[q.id] ?? [],
                freeText: (draftFreeText[q.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }
}

/// Coordinates per-pane FIFO ask queues, waiter attachment, cancellation, and short-lived outcome caching.
@MainActor
@Observable
public final class AskSessionStore {
    public static let maxPendingPerPane = 16
    public static let maxPendingGlobal = 64
    public static let cacheTTL: TimeInterval = 600
    public static let maxCachedOutcomes = 32

    private struct Waiter {
        let token: UUID
        let requireAck: Bool
        let reply: (AskWaitOutcome) -> Void
    }

    private struct CachedOutcome {
        let sessionID: String
        let paneID: String
        let createdInsidePane: Bool
        let outcome: AskWaitOutcome
        let recordedAt: Date
    }

    private var paneQueues: [String: [String]] = [:]
    private var sessionsByID: [String: AskSession] = [:]
    private var waitersByID: [String: Waiter] = [:]
    private var cachedOutcomes: [CachedOutcome] = []
    private let now: () -> Date

    public var onChange: (() -> Void)?
    var onContextPromotion: ((AskSession, _ refreshDigest: Bool) -> Void)?

    public init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    public var totalPendingCount: Int {
        sessionsByID.count
    }

    public func pendingCount(for paneID: String) -> Int {
        paneQueues[paneID]?.count ?? 0
    }

    public func activeSession(for paneID: String) -> AskSession? {
        guard let firstID = paneQueues[paneID]?.first else { return nil }
        return sessionsByID[firstID]
    }

    public func session(id: String) -> AskSession? {
        sessionsByID[id]
    }

    public func cachedOutcomeMeta(sessionID: String) -> (paneID: String, createdInsidePane: Bool)? {
        pruneExpiredCache()
        guard let hit = cachedOutcomes.first(where: { $0.sessionID == sessionID }) else { return nil }
        return (hit.paneID, hit.createdInsidePane)
    }

    public static func randomSessionID() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255, using: &rng) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    public func create(
        spec: AskSpec,
        paneID: String,
        createdInsidePane: Bool,
        sessionID: String? = nil
    ) throws -> AskSession {
        try create(spec: spec, paneID: paneID, createdInsidePane: createdInsidePane, sessionID: sessionID, source: nil)
    }

    @discardableResult
    func create(
        spec: AskSpec,
        paneID: String,
        createdInsidePane: Bool,
        sessionID: String? = nil,
        source: AskContextSource?
    ) throws -> AskSession {
        let id = sessionID ?? Self.randomSessionID()
        guard sessionsByID[id] == nil else {
            throw AskSessionError.duplicateSessionID(id)
        }
        guard (paneQueues[paneID]?.count ?? 0) < Self.maxPendingPerPane else {
            throw AskSessionError.paneCapacityExceeded(Self.maxPendingPerPane)
        }
        guard sessionsByID.count < Self.maxPendingGlobal else {
            throw AskSessionError.globalCapacityExceeded(Self.maxPendingGlobal)
        }
        let session = AskSession(id: id, paneID: paneID, createdInsidePane: createdInsidePane, spec: spec, source: source)
        sessionsByID[id] = session
        paneQueues[paneID, default: []].append(id)
        onChange?()
        return session
    }

    var pendingContextCwds: Set<String> {
        Set(sessionsByID.values.compactMap { $0.contextSource?.cwd })
    }

    var nextWorkspaceDigestExpiry: Date? {
        sessionsByID.values.compactMap { $0.publishedWorkspaceDigest?.nextExpiry }.min()
    }

    func pendingContextSessions(cwds: Set<String>? = nil) -> [AskSession] {
        sessionsByID.values.filter { session in
            guard let cwd = session.contextSource?.cwd else { return false }
            return cwds?.contains(cwd) ?? true
        }
    }

    /// Clear already published content before starting any replacement reads.
    @discardableResult
    func invalidateContexts(_ invalidations: [DigestInvalidation]) -> [AskSession] {
        let cwds = invalidations.reduce(into: Set<String>()) { $0.formUnion($1.cwds) }
        var transcriptSessions: [AskSession] = []
        for session in sessionsByID.values {
            guard let source = session.contextSource else { continue }
            let matching = invalidations.filter(source.matches)
            if matching.contains(where: { $0.kind == .sourceChanged || $0.kind == .rewindPrepared })
                || (source.cwd.map(cwds.contains) ?? false) {
                clearWorkspaceDigest(for: session)
            }
            if !matching.isEmpty {
                if matching.contains(where: { $0.kind == .sourceChanged }) {
                    session.capturedToolEntries = []
                }
                clearLegacyTranscript(for: session)
                transcriptSessions.append(session)
            }
        }
        return transcriptSessions
    }

    func expireWorkspaceDigests() {
        for session in sessionsByID.values {
            expireWorkspaceDigest(for: session)
        }
    }

    func publishLegacyContext(_ legacy: AskSessionContext, for session: AskSession, generation: UUID) {
        guard sessionsByID[session.id] === session, session.legacyContextGeneration == generation else { return }
        expireWorkspaceDigest(for: session)
        var context = legacy
        context.workspaceOverview = session.context?.workspaceOverview
        context.recentDigestChunks = session.context?.recentDigestChunks ?? []
        session.context = context
    }

    func publishWorkspaceDigest(
        _ snapshot: WorkspaceDigestSnapshot?,
        availability: LocalDigestAvailability,
        for session: AskSession,
        generation: UUID
    ) {
        guard sessionsByID[session.id] === session, session.digestContextGeneration == generation else { return }
        let snapshot = snapshot.flatMap { $0.cwd == session.contextSource?.cwd ? $0 : nil }
        let updated = AskContextBuilder.applyingWorkspaceDigest(
            snapshot, availability: availability, to: session.context ?? AskSessionContext(), now: now()
        )
        session.publishedWorkspaceDigest = updated.workspaceOverview == nil ? nil : snapshot
        if session.context != updated, session.context != nil || !updated.isEmpty {
            session.context = updated
        }
    }

    private func expireWorkspaceDigest(for session: AskSession) {
        guard let expiry = session.publishedWorkspaceDigest?.nextExpiry, expiry <= now() else { return }
        clearWorkspaceDigest(for: session)
    }

    func discardInvalidWorkspaceDigest(for session: AskSession) -> Bool {
        guard let snapshot = session.publishedWorkspaceDigest else { return false }
        guard !snapshot.isCurrent(at: now()) else { return false }
        clearWorkspaceDigest(for: session)
        return true
    }

    private func clearWorkspaceDigest(for session: AskSession) {
        session.digestContextGeneration = UUID()
        session.publishedWorkspaceDigest = nil
        if var context = session.context {
            context.workspaceOverview = nil
            context.recentDigestChunks = []
            if context != session.context { session.context = context }
        }
    }

    private func clearLegacyTranscript(for session: AskSession) {
        session.legacyContextGeneration = UUID()
        session.context?.clearTranscriptFields()
    }

    /// Attaches a waiter to `sessionID` or delivers an unclaimed cached outcome immediately.
    /// When `requireAck` is true, cached outcomes remain retained until `acknowledgeOutcome(sessionID:)` is called.
    /// Returns a detach closure that cleans up only this waiter handle without removing the form.
    @discardableResult
    public func attachWaiter(
        sessionID: String,
        requireAck: Bool = false,
        reply: @escaping (AskWaitOutcome) -> Void
    ) -> (() -> Void)? {
        pruneExpiredCache()
        if let cachedIdx = cachedOutcomes.firstIndex(where: { $0.sessionID == sessionID }) {
            let entry = requireAck ? cachedOutcomes[cachedIdx] : cachedOutcomes.remove(at: cachedIdx)
            reply(entry.outcome)
            return nil
        }

        guard sessionsByID[sessionID] != nil else {
            reply(AskWaitOutcome(status: "not_found", note: "Session not found or expired"))
            return nil
        }

        if let previous = waitersByID.removeValue(forKey: sessionID) {
            previous.reply(AskWaitOutcome(status: "superseded", note: "Waiter superseded by newer request"))
        }

        let token = UUID()
        waitersByID[sessionID] = Waiter(token: token, requireAck: requireAck, reply: reply)
        return { [weak self] in
            self?.detachWaiter(sessionID: sessionID, token: token)
        }
    }

    public func acknowledgeOutcome(sessionID: String) {
        pruneExpiredCache()
        cachedOutcomes.removeAll { $0.sessionID == sessionID }
    }

    @discardableResult
    public func submit(sessionID: String) -> Bool {
        guard let session = sessionsByID[sessionID], session.isAllAnswered else { return false }
        let outcome = AskWaitOutcome(status: "submitted", answers: session.buildAnswers())
        resolveSession(sessionID, outcome: outcome)
        return true
    }

    public func cancel(
        sessionID: String,
        note: String = "使用者在待確認面板點選取消；請勿立即重開相同問題，先在終端機確認使用者意圖。"
    ) {
        guard sessionsByID[sessionID] != nil else { return }
        resolveSession(sessionID, outcome: AskWaitOutcome(status: "cancelled", note: note))
    }

    public func markPaneClosed(_ paneID: String) {
        let ids = paneQueues[paneID] ?? []
        for id in ids {
            resolveSession(id, outcome: AskWaitOutcome(status: "lost", note: "Source pane closed before submission."))
        }
    }

    public func markAllLost() {
        let ids = Array(sessionsByID.keys)
        for id in ids {
            resolveSession(id, outcome: AskWaitOutcome(status: "lost", note: "Application terminated before submission."))
        }
    }

    private func detachWaiter(sessionID: String, token: UUID) {
        guard waitersByID[sessionID]?.token == token else { return }
        waitersByID.removeValue(forKey: sessionID)
    }

    private func resolveSession(_ sessionID: String, outcome: AskWaitOutcome) {
        guard let session = sessionsByID.removeValue(forKey: sessionID) else { return }
        if var queue = paneQueues[session.paneID] {
            let wasActive = queue.first == sessionID
            queue.removeAll { $0 == sessionID }
            if queue.isEmpty {
                paneQueues.removeValue(forKey: session.paneID)
            } else {
                let next = wasActive ? queue.first.flatMap { sessionsByID[$0] } : nil
                let refreshDigest = next.map(discardInvalidWorkspaceDigest) ?? false
                paneQueues[session.paneID] = queue
                if let next, let onContextPromotion {
                    if next.contextSource?.transcriptPath != nil {
                        clearLegacyTranscript(for: next)
                    }
                    onContextPromotion(next, refreshDigest)
                }
            }
        }
        let waiter = waitersByID.removeValue(forKey: sessionID)
        if waiter == nil || waiter?.requireAck == true {
            recordCachedOutcome(
                sessionID: sessionID,
                paneID: session.paneID,
                createdInsidePane: session.createdInsidePane,
                outcome: outcome
            )
        }
        if let waiter {
            waiter.reply(outcome)
        }
        onChange?()
    }

    private func recordCachedOutcome(sessionID: String, paneID: String, createdInsidePane: Bool, outcome: AskWaitOutcome) {
        pruneExpiredCache()
        cachedOutcomes.removeAll { $0.sessionID == sessionID }
        while cachedOutcomes.count >= Self.maxCachedOutcomes {
            cachedOutcomes.removeFirst()
        }
        cachedOutcomes.append(CachedOutcome(
            sessionID: sessionID,
            paneID: paneID,
            createdInsidePane: createdInsidePane,
            outcome: outcome,
            recordedAt: now()
        ))
    }

    private func pruneExpiredCache() {
        let cutoff = now().addingTimeInterval(-Self.cacheTTL)
        cachedOutcomes.removeAll { $0.recordedAt < cutoff }
    }
}
