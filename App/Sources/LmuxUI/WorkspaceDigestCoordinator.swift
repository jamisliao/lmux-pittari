import Foundation
import LmuxSessions
import OSLog

protocol WorkspaceDigestPersistence: Sendable {
    func pendingDigestBatches(limit: Int, excluding: Set<DigestBatchKey>, now: Date) async -> [PendingDigestBatch]
    func pendingWorkspaceOverviews(limit: Int, excluding: Set<DigestOverviewKey>, now: Date) async -> [WorkspaceDigestSnapshot]
    func workspaceDigestSnapshot(canonicalCwd: String, windowSeconds: TimeInterval, now: Date) async -> WorkspaceDigestSnapshot?
    func saveDigestChunk(batch: PendingDigestBatch, summary: String, now: Date) async -> Bool
    func saveWorkspaceOverview(cwd: String, overview: String, sourceRevision: Int64,
                               earliestInputEnd: Date, latestInputEnd: Date, now: Date) async -> Bool
}

public actor WorkspaceDigestCoordinator {
    private let storage: any WorkspaceDigestPersistence
    private let model: any LocalDigestModel
    private let isAppActive: @MainActor @Sendable () -> Bool
    private let onDigestUpdated: @MainActor @Sendable (String) -> Void
    private let clock: @Sendable () -> Date
    private let log = Logger(subsystem: "dev.lmux.app", category: "workspace-digest")
    private let cooldown: TimeInterval = 600
    private let window: TimeInterval = 10_800

    private var timer: Task<Void, Never>?
    private var scheduled: Task<Void, Never>?
    private var running = false
    private var stopping = false
    private var enabled = true
    private var rerunRequested = false
    private var generation = 0
    private var writing = false
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []
    private var batchFailures: [DigestBatchKey: Date] = [:]
    private var overviewFailures: [DigestOverviewKey: Date] = [:]

    init(storage: any WorkspaceDigestPersistence, model: any LocalDigestModel,
         isAppActive: @escaping @MainActor @Sendable () -> Bool = { true },
         clock: @escaping @Sendable () -> Date = { Date() },
         onDigestUpdated: @escaping @MainActor @Sendable (String) -> Void) {
        self.storage = storage
        self.model = model
        self.isAppActive = isAppActive
        self.clock = clock
        self.onDigestUpdated = onDigestUpdated
    }

    public func start(intervalSeconds: TimeInterval = 120) {
        guard timer == nil, !stopping, intervalSeconds.isFinite, intervalSeconds > 0 else { return }
        enabled = true
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(intervalSeconds)) } catch { return }
                await self?.triggerNow()
            }
        }
    }

    public func stop() async {
        enabled = false
        generation += 1
        rerunRequested = false
        timer?.cancel()
        timer = nil
        scheduled?.cancel()
        guard writing else { return }
        stopping = true
        await withCheckedContinuation { stopWaiters.append($0) }
    }

    public func triggerNow() {
        guard enabled else { return }
        guard scheduled == nil, !running else {
            rerunRequested = true
            return
        }
        scheduled = Task { [weak self] in
            guard let self else { return }
            _ = await self.runOnePass()
            await self.finishScheduledPass()
        }
    }

    @discardableResult
    public func runOnePass(now: Date? = nil) async -> Bool {
        guard enabled, !running else { return false }
        running = true
        defer {
            running = false
            if scheduled == nil { scheduleRerunIfNeeded() }
        }
        let run = generation
        guard model.availability == .available, await isAppActive(), canContinue(run) else { return false }

        let started = now ?? clock()
        batchFailures = batchFailures.filter { $0.value > started }
        overviewFailures = overviewFailures.filter { $0.value > started }
        let batches = await storage.pendingDigestBatches(limit: 1, excluding: Set(batchFailures.keys), now: started)
        guard canContinue(run) else { return false }

        var changedCwd: String?
        if let batch = batches.first {
            guard await isAppActive(), canContinue(run) else { return false }
            do {
                let text = try await model.summarizeChunk(turns: batch.turns)
                guard canContinue(run) else { return false }
                guard let summary = DigestTextProcessor.sanitize(text, maxSentences: 2) else {
                    throw DigestPassError.invalidOutput
                }
                writing = true
                let saved = await storage.saveDigestChunk(batch: batch, summary: summary, now: clock())
                finishWrite()
                guard saved, canContinue(run) else { return saved }
                changedCwd = batch.cwd
                await onDigestUpdated(batch.cwd)
                guard canContinue(run) else { return true }
            } catch {
                guard canContinue(run) else { return false }
                batchFailures[batch.key] = clock().addingTimeInterval(cooldown)
                log.debug("Chunk inference failed: \(String(describing: error), privacy: .private)")
            }
        }

        let overviewInput: WorkspaceDigestSnapshot?
        if let changedCwd {
            overviewInput = await storage.workspaceDigestSnapshot(canonicalCwd: changedCwd, windowSeconds: window, now: clock())
        } else {
            overviewInput = await storage.pendingWorkspaceOverviews(
                limit: 1, excluding: Set(overviewFailures.keys), now: started
            ).first
        }
        let overviewCwd = await updateOverview(overviewInput, run: run)
        if let cwd = overviewCwd, canContinue(run) {
            await onDigestUpdated(cwd)
        }
        return changedCwd != nil || overviewCwd != nil
    }

    private func updateOverview(_ input: WorkspaceDigestSnapshot?, run: Int) async -> String? {
        guard canContinue(run), let input, !input.hasUnverifiedSources,
              overviewFailures[input.overviewWorkKey] == nil else { return nil }
        let chunks = DigestTextProcessor.overviewInputChunks(input.chunks)
        guard let earliest = chunks.map(\.endTimestamp).min(), let latest = chunks.map(\.endTimestamp).max() else {
            return nil
        }
        guard await isAppActive(), canContinue(run), input.hasCurrentSources else { return nil }
        do {
            let text = try await model.summarizeOverview(chunks: chunks)
            guard canContinue(run), input.hasCurrentSources else { return nil }
            guard let summary = DigestTextProcessor.sanitize(text, maxSentences: 2) else {
                throw DigestPassError.invalidOutput
            }
            writing = true
            let saved = await storage.saveWorkspaceOverview(
                cwd: input.cwd, overview: summary, sourceRevision: input.sourceRevision,
                earliestInputEnd: earliest, latestInputEnd: latest, now: clock()
            )
            finishWrite()
            return saved ? input.cwd : nil
        } catch {
            guard canContinue(run) else { return nil }
            overviewFailures[input.overviewWorkKey] = clock().addingTimeInterval(cooldown)
            log.debug("Overview inference failed: \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    private func canContinue(_ run: Int) -> Bool {
        enabled && run == generation && !Task.isCancelled
    }

    private func finishWrite() {
        writing = false
        stopping = false
        let waiters = stopWaiters
        stopWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func finishScheduledPass() {
        scheduled = nil
        scheduleRerunIfNeeded()
    }

    private func scheduleRerunIfNeeded() {
        guard rerunRequested else { return }
        rerunRequested = false
        triggerNow()
    }
}

private enum DigestPassError: Error {
    case invalidOutput
}
