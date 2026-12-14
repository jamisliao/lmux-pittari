import Foundation
import LmuxHooks
import LmuxSessions
import LmuxTranscript

/// Cache reads and transcript eligibility are injected independently of legacy enrichment.
@MainActor
struct AskSessionContextLoader {
    var warmSnapshot: (String) -> WorkspaceDigestSnapshot?
    var loadSnapshot: (String) async -> WorkspaceDigestSnapshot?
    var availability: () -> LocalDigestAvailability
    var transcriptAccess: (AskContextSource) async -> AskTranscriptAccess

    static let legacy = Self(
        warmSnapshot: { _ in nil },
        loadSnapshot: { _ in nil },
        availability: { .unsupportedOS },
        transcriptAccess: { _ in .unrestricted }
    )

    @discardableResult
    func publishWarmDigest(for session: AskSession, in store: AskSessionStore) -> Bool {
        let status = availability()
        guard status == .available, let cwd = session.contextSource?.cwd else {
            store.publishWorkspaceDigest(nil, availability: status, for: session, generation: session.digestContextGeneration)
            return true
        }
        guard let snapshot = warmSnapshot(cwd) else { return false }
        store.publishWorkspaceDigest(snapshot, availability: status, for: session, generation: session.digestContextGeneration)
        return true
    }
}

/// Assembles zero-token `AskSessionContext` from local transcript caches, recent tool calls, and pane-local git state.
enum AskContextBuilder {
    struct PreparedContext {
        fileprivate let context: AskSessionContext
        fileprivate let transcriptRead: (path: String, stamp: FileStamp?)?

        /// Recheck after all asynchronous work, immediately before exposing the captured text.
        func validatedContext() -> AskSessionContext {
            guard let transcriptRead else { return context }
            if let stamp = transcriptRead.stamp, FileStamp.of(transcriptRead.path) == stamp { return context }
            var result = context
            result.clearTranscriptFields()
            return result
        }
    }

    static func applyingWorkspaceDigest(
        _ snapshot: WorkspaceDigestSnapshot?,
        availability: LocalDigestAvailability,
        to context: AskSessionContext,
        now: Date = Date()
    ) -> AskSessionContext {
        var result = context
        result.workspaceOverview = nil
        result.recentDigestChunks = []
        guard availability == .available, let snapshot, snapshot.isCurrent(at: now),
              let overview = snapshot.overview?.trimmingCharacters(in: .whitespacesAndNewlines),
              !overview.isEmpty else { return result }
        result.workspaceOverview = overview
        result.recentDigestChunks = snapshot.chunks
        return result
    }

    @MainActor
    static func captureSource(for pane: Pane) -> AskContextSource {
        AskContextSource(
            paneID: pane.id,
            sessionID: pane.claudeSessionID,
            transcriptPath: pane.agentKind == .agy ? nil : pane.transcriptPath,
            cwd: pane.cwd
        )
    }

    @MainActor
    static func build(
        for pane: Pane,
        transcripts: TranscriptCache,
        activeGitSnapshot: GitDiffSnapshot?
    ) async -> AskSessionContext {
        let prepared = await prepare(
            for: captureSource(for: pane),
            toolEntries: Array(pane.agent.toolStream.entries.suffix(5)),
            transcripts: transcripts,
            activeGitSnapshot: activeGitSnapshot,
            transcriptAccess: { _ in .unrestricted }
        )
        return prepared.validatedContext()
    }

    @MainActor
    static func prepare(
        for source: AskContextSource,
        toolEntries: [ToolCallEntry],
        transcripts: TranscriptCache,
        activeGitSnapshot: GitDiffSnapshot?,
        transcriptAccess: (AskContextSource) async -> AskTranscriptAccess
    ) async -> PreparedContext {
        var summary = TranscriptContextSummary()
        var transcriptRead: (path: String, stamp: FileStamp?)?
        let initialAccess: AskTranscriptAccess = source.transcriptPath == nil ? .unrestricted : await transcriptAccess(source)
        if let transcriptPath = source.transcriptPath, initialAccess != .blocked,
           let snap = await transcripts.snapshot(pane: source.paneID, path: transcriptPath,
                                                 withCodexTitle: initialAccess == .unrestricted, verifiedForAsk: true) {
            transcriptRead = (transcriptPath, snap.stamp)
            let title = initialAccess == .unrestricted ? (snap.customTitle ?? snap.aiTitle) : nil
            summary = TranscriptContextExtractor.extract(title: title, turns: snap.turns)
        }

        let (gitBranch, gitChangedCount) = await resolveGitSummary(
            cwd: source.cwd,
            activeGitSnapshot: activeGitSnapshot
        )

        let finalAccess = source.transcriptPath != nil && initialAccess != .blocked ? await transcriptAccess(source) : initialAccess
        let includesMetadata = initialAccess == .unrestricted && finalAccess == .unrestricted
        var context = AskSessionContext(
            sessionTitle: includesMetadata ? summary.sessionTitle : nil,
            initialGoal: summary.initialGoal,
            recentTurns: summary.recentTurns,
            touchedFiles: summary.touchedFiles,
            recentTools: includesMetadata ? formatRecentTools(toolEntries) : [],
            gitBranch: gitBranch,
            gitChangedCount: gitChangedCount
        )
        if finalAccess == .blocked { context.clearTranscriptFields() }
        return PreparedContext(context: context, transcriptRead: transcriptRead)
    }

    private static func formatRecentTools(_ entries: [ToolCallEntry]) -> [String] {
        entries.map { entry in
            let name = PreviewTarget.replacingUnsafeScalars(entry.name)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let arg = entry.argument {
                let cleanArg = PreviewTarget.replacingUnsafeScalars(arg)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanArg.isEmpty {
                    let text = "\(name): \(cleanArg)"
                    return String(text.prefix(80))
                }
            }
            return String(name.prefix(80))
        }.filter { !$0.isEmpty }
    }

    private nonisolated static func resolveGitSummary(
        cwd: String?,
        activeGitSnapshot: GitDiffSnapshot?
    ) async -> (branch: String?, changedCount: Int) {
        guard let cwd, !cwd.isEmpty else { return (nil, 0) }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
            return (nil, 0)
        }

        if let activeGitSnapshot, activeGitSnapshot.cwd == cwd, activeGitSnapshot.isGitRepo {
            return (activeGitSnapshot.branch, activeGitSnapshot.files.count)
        }

        let setup = await GitDiffService.createIsolatedGitContext(in: cwd)
        guard case .ok(let ctx) = setup else { return (nil, 0) }
        defer { ctx.cleanup() }

        let repoRoot = ctx.repoRoot
        var branch: String?
        if let local = GitBranch.readStatus(cwd: repoRoot) ?? GitBranch.readStatus(cwd: cwd) {
            if !local.isDetached {
                let clean = PreviewTarget.replacingUnsafeScalars(local.name).trimmingCharacters(in: .whitespacesAndNewlines)
                branch = clean.isEmpty ? nil : clean
            }
        }
        if branch == nil {
            let bRes = await GitDiffService.runGitHardened(["branch", "--show-current"], env: ctx.env, cwd: cwd)
            let bStr = PreviewTarget.replacingUnsafeScalars(bRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
            if !bStr.isEmpty {
                branch = bStr
            } else {
                let headRes = await GitDiffService.runGitHardened(["rev-parse", "--short", "HEAD"], env: ctx.env, cwd: cwd)
                let hStr = PreviewTarget.replacingUnsafeScalars(headRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
                if !hStr.isEmpty { branch = "(detached: \(hStr))" }
            }
        }

        let statusRes = await GitDiffService.runGitHardened(
            ["status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=all"],
            env: ctx.env,
            cwd: cwd
        )
        let count = statusRes.status == 0 ? countStatusEntries(statusRes.stdout) : 0
        return (branch, count)
    }

    private nonisolated static func countStatusEntries(_ statusStdout: String) -> Int {
        let entries = statusStdout.split(separator: "\0", omittingEmptySubsequences: true)
        var count = 0
        var i = 0
        while i < entries.count {
            let s = entries[i]
            let code = s.count >= 2 ? String(s.prefix(2)) : ""
            let isRenameOrCopy = code.contains("R") || code.contains("C")
            if code != "!!" { count += 1 }
            i += isRenameOrCopy ? 2 : 1
        }
        return count
    }
}
