// @feature: ask-context-ai-digest.feature
// @scenario: 背景增量整理新對話回合並更新工作區脈絡總結
// @scenario: 本機模型不可用、逾時或輸出異常時背景整理安全跳過寫入
import Foundation
import LmuxSessions
@testable import LmuxUI

private actor CoordinatorFixture: WorkspaceDigestPersistence {
    let cwd = "/digest"
    var work: [PendingDigestBatch]
    var chunks: [WorkspaceDigestChunk] = []
    var overview: String?
    var revision: Int64 = 0
    private let onBatchRead: @MainActor @Sendable () -> Void
    private let holdWrite: Bool
    private var writeGate: CheckedContinuation<Void, Never>?
    private var writeReleased = false

    init(now: Date, count: Int = 1, holdWrite: Bool = false,
         onBatchRead: @escaping @MainActor @Sendable () -> Void = {}) {
        self.onBatchRead = onBatchRead
        self.holdWrite = holdWrite
        work = (0..<count).map { index in
            PendingDigestBatch(sessionID: "session-\(index)", cwd: "/digest", startTurn: 1, endTurn: 4,
                               startTimestamp: now, endTimestamp: now, turns: [
                                DigestTurnInput(turn: 1, prompt: "prompt-\(index)", reply: "reply", timestamp: now)
                               ])
        }
    }

    func pendingDigestBatches(limit: Int, excluding: Set<DigestBatchKey>, now: Date) async -> [PendingDigestBatch] {
        await onBatchRead()
        return Array(work.filter { !excluding.contains($0.key) }.prefix(limit))
    }

    func pendingWorkspaceOverviews(limit: Int, excluding: Set<DigestOverviewKey>, now: Date) -> [WorkspaceDigestSnapshot] {
        let snap = recentWorkspaceDigest(cwd: cwd, windowSeconds: 10_800, now: now)
        return overview == nil && !chunks.isEmpty && !excluding.contains(snap.overviewWorkKey) ? [snap] : []
    }

    func recentWorkspaceDigest(cwd: String, windowSeconds: TimeInterval, now: Date) -> WorkspaceDigestSnapshot {
        WorkspaceDigestSnapshot(cwd: cwd, overview: overview, chunks: chunks, sourceRevision: revision)
    }

    func workspaceDigestSnapshot(canonicalCwd: String, windowSeconds: TimeInterval, now: Date) -> WorkspaceDigestSnapshot? {
        recentWorkspaceDigest(cwd: canonicalCwd, windowSeconds: windowSeconds, now: now)
    }

    func saveDigestChunk(batch: PendingDigestBatch, summary: String, now: Date) async -> Bool {
        if holdWrite && !writeReleased { await withCheckedContinuation { writeGate = $0 } }
        guard let position = work.firstIndex(of: batch) else { return false }
        work.remove(at: position)
        revision += 1
        chunks.append(WorkspaceDigestChunk(id: revision, sessionID: batch.sessionID, cwd: cwd,
                                           startTurn: 1, endTurn: 4, startTimestamp: batch.startTimestamp,
                                           endTimestamp: batch.endTimestamp, summary: summary, createdAt: now))
        return true
    }

    func saveWorkspaceOverview(cwd: String, overview: String, sourceRevision: Int64,
                               earliestInputEnd: Date, latestInputEnd: Date, now: Date) -> Bool {
        guard sourceRevision == revision else { return false }
        self.overview = overview
        return true
    }

    func removeSource() {
        work.removeAll()
        chunks.removeAll()
        overview = nil
        revision += 1
    }

    func hasAdmittedWrite() -> Bool { writeGate != nil }

    func releaseWrite() {
        writeReleased = true
        writeGate?.resume()
        writeGate = nil
    }
}

private actor CoordinatorModel: LocalDigestModel {
    nonisolated let availability: LocalDigestAvailability
    private(set) var chunkCalls = 0
    private(set) var overviewCalls = 0
    private let badChunks: Int
    private let holdChunk: Bool
    private let holdOverview: Bool
    private let chunkError: DigestInferenceError?
    private let overviewError: DigestInferenceError?
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    init(badChunks: Int = 0, holdChunk: Bool = false, holdOverview: Bool = false,
         availability: LocalDigestAvailability = .available, chunkError: DigestInferenceError? = nil,
         overviewError: DigestInferenceError? = nil) {
        self.badChunks = badChunks
        self.holdChunk = holdChunk
        self.holdOverview = holdOverview
        self.availability = availability
        self.chunkError = chunkError
        self.overviewError = overviewError
    }

    func summarizeChunk(turns: [DigestTurnInput]) async throws -> String {
        chunkCalls += 1
        if holdChunk && !released { await withCheckedContinuation { continuation = $0 } }
        if let chunkError { throw chunkError }
        return chunkCalls <= badChunks ? "{}" : "Updated the index."
    }

    func summarizeOverview(chunks: [WorkspaceDigestChunk]) async throws -> String {
        overviewCalls += 1
        if holdOverview && !released { await withCheckedContinuation { continuation = $0 } }
        if let overviewError { throw overviewError }
        return "Completed work on the index."
    }

    func isWaiting() -> Bool { continuation != nil }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}

private func waitForModel(_ model: CoordinatorModel) async -> Bool {
    for _ in 0..<120 {
        if await model.isWaiting() { return true }
        try? await Task.sleep(for: .milliseconds(25))
    }
    return false
}

@MainActor
private final class CoordinatorForeground {
    var active = false
}

@MainActor
private func checkChunkPublicationWhileOverviewRuns(_ report: Report, now: Date) async {
    let storage = CoordinatorFixture(now: now)
    let model = CoordinatorModel(holdOverview: true)
    var notifications: [String] = []
    let coordinator = WorkspaceDigestCoordinator(storage: storage, model: model) { notifications.append($0) }
    let pass = Task { await coordinator.runOnePass(now: now) }
    let overviewStarted = await waitForModel(model)
    let chunk = await storage.recentWorkspaceDigest(cwd: "/digest", windowSeconds: 10_800, now: now)
    report.check("a committed chunk publishes while overview inference is suspended",
                 overviewStarted && chunk.chunks.count == 1 && chunk.overview == nil && notifications == ["/digest"])
    await model.release()
    let saved = await pass.value
    let overview = await storage.recentWorkspaceDigest(cwd: "/digest", windowSeconds: 10_800, now: now)
    report.check("the overview commit publishes a separate update",
                 saved && overview.overview != nil && notifications == ["/digest", "/digest"])
}

@MainActor
private func checkInferencesStayInForeground(_ report: Report, now: Date) async {
    let foreground = CoordinatorForeground()
    foreground.active = true
    let lookupStorage = CoordinatorFixture(now: now, onBatchRead: { foreground.active = false })
    let lookupModel = CoordinatorModel()
    let lookupRun = WorkspaceDigestCoordinator(storage: lookupStorage, model: lookupModel,
                                               isAppActive: { foreground.active }) { _ in }
    let workedAfterLookup = await lookupRun.runOnePass(now: now)
    let lookupChunkCalls = await lookupModel.chunkCalls
    report.check("digest does not start chunk inference after becoming inactive during lookup",
                 !workedAfterLookup && lookupChunkCalls == 0)

    foreground.active = true
    let chunkStorage = CoordinatorFixture(now: now)
    let chunkModel = CoordinatorModel(holdChunk: true)
    var notifications: [String] = []
    let chunkRun = WorkspaceDigestCoordinator(storage: chunkStorage, model: chunkModel,
                                              isAppActive: { foreground.active }) { notifications.append($0) }
    let inFlight = Task { await chunkRun.runOnePass(now: now) }
    let started = await waitForModel(chunkModel)
    foreground.active = false
    await chunkModel.release()
    let saved = await inFlight.value
    let backgroundOverviewCalls = await chunkModel.overviewCalls
    let backgroundSnapshot = await chunkStorage.recentWorkspaceDigest(cwd: "/digest", windowSeconds: 10_800, now: now)
    report.check("an in-flight chunk saves and publishes without starting overview inference in the background",
                 started && saved && backgroundSnapshot.chunks.count == 1 && backgroundSnapshot.overview == nil
                    && backgroundOverviewCalls == 0 && notifications == ["/digest"])

    foreground.active = true
    let resumed = await chunkRun.runOnePass(now: now)
    let resumedSnapshot = await chunkStorage.recentWorkspaceDigest(cwd: "/digest", windowSeconds: 10_800, now: now)
    let chunkCalls = await chunkModel.chunkCalls
    let overviewCalls = await chunkModel.overviewCalls
    report.check("the next foreground pass summarizes the saved chunk once",
                 resumed && resumedSnapshot.chunks == backgroundSnapshot.chunks && resumedSnapshot.overview != nil
                    && chunkCalls == 1 && overviewCalls == 1 && notifications == ["/digest", "/digest"])
}

@MainActor
private func checkInferenceFailuresKeepPersistedDigests(_ report: Report, now: Date) async throws {
    let controller = makeController()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("digest-failures-\(UUID().uuidString)", isDirectory: true)
    let projects = root.appendingPathComponent("projects", isDirectory: true)
    let cwd = root.appendingPathComponent("workspace", isDirectory: true)
    let project = projects.appendingPathComponent(SessionIndex.projectDirectoryName(forCwd: cwd.path))
    let history = HistoryModel(paths: LmuxPaths(environment: ["LMUX_STATE_DIR": root.path]), controller: controller)
    defer {
        controller.shutdown()
        try? FileManager.default.removeItem(at: root)
    }
    try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    let sessionID = UUID().uuidString.lowercased()
    let turns = (1...8).map { FixtureTurn(prompt: "Index task \($0)", reply: "Finished task \($0)") }
    try fixtureJSONL(session: sessionID, cwd: cwd.path, turns: turns, start: now.addingTimeInterval(-180))
        .write(to: project.appendingPathComponent(sessionID + ".jsonl"), atomically: true, encoding: .utf8)
    let reader = try SessionIndex(databaseURL: history.databaseURL, projectsRoot: projects, archiveDirectory: nil)
    try reader.refresh()

    var publications: [String] = []
    func coordinator(_ model: CoordinatorModel) -> WorkspaceDigestCoordinator {
        WorkspaceDigestCoordinator(storage: history, model: model, clock: { now }) { publications.append($0) }
    }
    let seeded = await coordinator(CoordinatorModel()).runOnePass(now: now)
    let before = try reader.recentWorkspaceDigest(cwd: cwd.path, now: now)
    let pending = try reader.pendingDigestBatches(now: now)
    guard seeded, before.chunks.count == 1, before.overview != nil, before.updatedAt != nil,
          let nextBatch = pending.first else {
        report.check("SQLite fixture has a valid chunk, overview and pending batch", false)
        return
    }
    publications.removeAll()

    let unavailable = CoordinatorModel(availability: .modelNotReady)
    let skipped = await coordinator(unavailable).runOnePass(now: now)
    let unavailableChunks = await unavailable.chunkCalls
    let unavailableOverviews = await unavailable.overviewCalls
    let afterUnavailable = try reader.recentWorkspaceDigest(cwd: cwd.path, now: now)
    report.check("an unavailable model leaves the persisted digest intact",
                 !skipped && unavailableChunks == 0 && unavailableOverviews == 0
                    && afterUnavailable == before && publications.isEmpty)

    let chunkTimeout = CoordinatorModel(chunkError: .timedOut)
    let timedOutChunkPass = await coordinator(chunkTimeout).runOnePass(now: now)
    let attemptedChunks = await chunkTimeout.chunkCalls
    let afterChunkTimeout = try reader.recentWorkspaceDigest(cwd: cwd.path, now: now)
    let pendingAfterTimeout = try reader.pendingDigestBatches(now: now)
    report.check("a chunk timeout keeps the persisted digest and pending batch intact",
                 !timedOutChunkPass && attemptedChunks == 1 && afterChunkTimeout == before
                    && pendingAfterTimeout == pending && publications.isEmpty)

    let overviewTimeout = CoordinatorModel(overviewError: .timedOut)
    let savedChunk = await coordinator(overviewTimeout).runOnePass(now: now)
    let attemptedOverviews = await overviewTimeout.overviewCalls
    let afterOverviewTimeout = try reader.recentWorkspaceDigest(cwd: cwd.path, now: now)
    let pendingOverview = try reader.pendingWorkspaceOverviews(now: now)
    let preservedOverview = afterOverviewTimeout.overview == before.overview
        && afterOverviewTimeout.updatedAt == before.updatedAt
    let savedNextChunk = afterOverviewTimeout.chunks.count == 2
        && afterOverviewTimeout.chunks.first == before.chunks.first
        && afterOverviewTimeout.chunks.last?.startTurn == nextBatch.startTurn
        && afterOverviewTimeout.chunks.last?.endTurn == nextBatch.endTurn
    report.check("an overview timeout persists the new chunk and retains the previous overview",
                 savedChunk && attemptedOverviews == 1 && preservedOverview && savedNextChunk
                    && pendingOverview == [afterOverviewTimeout] && publications == [before.cwd])
}

@MainActor
func runWorkspaceDigestCoordinatorChecks(_ report: Report) async {
    let now = Date()
    await checkChunkPublicationWhileOverviewRuns(report, now: now)
    await checkInferencesStayInForeground(report, now: now)
    do {
        try await checkInferenceFailuresKeepPersistedDigests(report, now: now)
    } catch {
        report.check("coordinator failures can be exercised with SQLite persistence", false, String(describing: error))
    }
    let fixture = CoordinatorFixture(now: now, count: 5)
    let model = CoordinatorModel(badChunks: 4)
    let foreground = CoordinatorForeground()
    var notifications: [String] = []
    let scheduler = WorkspaceDigestCoordinator(storage: fixture, model: model, isAppActive: { foreground.active }) {
        notifications.append($0)
    }
    let inactive = await scheduler.runOnePass(now: now)
    let initialCalls = await model.chunkCalls
    report.check("digest work skips inactive app", !inactive && initialCalls == 0)
    foreground.active = true
    for _ in 0..<4 {
        let result = await scheduler.runOnePass(now: now)
        report.check("malformed digest leaves the batch unwritten", !result)
    }
    let next = await scheduler.runOnePass(now: now)
    let result = await fixture.recentWorkspaceDigest(cwd: "/digest", windowSeconds: 10_800, now: now)
    report.check("cooldown does not starve the next usable batch", next && result.chunks.count == 1
                 && result.overview != nil && notifications == ["/digest", "/digest"])

    let recovery = CoordinatorFixture(now: now)
    let initial = await recovery.pendingDigestBatches(limit: 1, excluding: [], now: now)
    guard let batch = initial.first else { report.check("seed overview recovery", false); return }
    _ = await recovery.saveDigestChunk(batch: batch, summary: "Indexed summary.", now: now)
    let recoveryModel = CoordinatorModel()
    let restarted = WorkspaceDigestCoordinator(storage: recovery, model: recoveryModel) { _ in }
    let rebuilt = await restarted.runOnePass(now: now)
    let repeatPass = await restarted.runOnePass(now: now)
    let chunkCalls = await recoveryModel.chunkCalls
    let overviewCalls = await recoveryModel.overviewCalls
    report.check("restart builds an overview with no pending turns and does not repeat it",
                 rebuilt && !repeatPass && chunkCalls == 0 && overviewCalls == 1)

    let pausedStorage = CoordinatorFixture(now: now)
    let paused = CoordinatorModel(holdChunk: true)
    let singleFlight = WorkspaceDigestCoordinator(storage: pausedStorage, model: paused) { _ in }
    let inFlight = Task { await singleFlight.runOnePass(now: now) }
    let started = await waitForModel(paused)
    let overlap = await singleFlight.runOnePass(now: now)
    let visible = await pausedStorage.recentWorkspaceDigest(cwd: "/digest", windowSeconds: 10_800, now: now)
    report.check("concurrent digest pass skips and History remains readable",
                 started && !overlap && visible.chunks.isEmpty)
    await pausedStorage.removeSource()
    await paused.release()
    let saved = await inFlight.value
    report.check("a removed source cannot return from chunk inference", !saved)

    let overviewStorage = CoordinatorFixture(now: now)
    let overviewModel = CoordinatorModel(holdOverview: true)
    let overviewRun = WorkspaceDigestCoordinator(storage: overviewStorage, model: overviewModel) { _ in }
    let overviewTask = Task { await overviewRun.runOnePass(now: now) }
    let overviewStarted = await waitForModel(overviewModel)
    await overviewStorage.removeSource()
    await overviewModel.release()
    _ = await overviewTask.value
    let clean = await overviewStorage.recentWorkspaceDigest(cwd: "/digest", windowSeconds: 10_800, now: now)
    report.check("a removed source cannot return from overview inference",
                 overviewStarted && clean.chunks.isEmpty && clean.overview == nil)

    let delayedWrite = CoordinatorFixture(now: now, holdWrite: true)
    let writeModel = CoordinatorModel()
    let stopPublication = CoordinatorForeground()
    let stoppable = WorkspaceDigestCoordinator(storage: delayedWrite, model: writeModel) { _ in
        stopPublication.active = true
    }
    let admitted = Task { await stoppable.runOnePass(now: now) }
    for _ in 0..<120 {
        if await delayedWrite.hasAdmittedWrite() { break }
        await sleepMs(25)
    }
    let writeWasAdmitted = await delayedWrite.hasAdmittedWrite()
    let completion = CoordinatorForeground()
    let stop = Task {
        await stoppable.stop()
        completion.active = true
    }
    await sleepMs(30)
    let waitedForWrite = !completion.active
    await delayedWrite.releaseWrite()
    await stop.value
    _ = await admitted.value
    let laterPass = await stoppable.runOnePass(now: now)
    let finalChunks = await delayedWrite.chunks
    report.check("stop waits for admitted writes and discards later work and publications",
                 writeWasAdmitted && waitedForWrite && completion.active && !stopPublication.active
                    && !laterPass && finalChunks.count == 1)
}
