import AppKit
import Foundation
import LmuxSessions

extension LmuxController {
    var selectedDigestDirectory: String? {
        model.selected?.focusedPane?.cwd ?? model.selected?.panes.first?.cwd
    }

    var digestAvailability: LocalDigestAvailability { model.digestAvailability }
    var digestCoordinator: WorkspaceDigestCoordinator? { workspaceDigestRuntime?.coordinator }

    func warmWorkspaceDigest(for cwd: String) -> WorkspaceDigestSnapshot? {
        workspaceDigestRuntime?.warmSnapshot(canonicalDigestCwd(cwd))
    }

    func configureAskContextLoader() {
        askStore.onContextPromotion = { [weak self] session, refreshDigest in
            if session.contextSource?.transcriptPath != nil { self?.populateLegacyAskContext(session) }
            if refreshDigest { self?.refreshAskWorkspaceDigest(for: session) }
        }
        askContextLoader = AskSessionContextLoader(
            warmSnapshot: { [weak self] key in self?.workspaceDigestRuntime?.warmSnapshot(key) },
            loadSnapshot: { [weak self] key in await self?.workspaceDigestRuntime?.snapshot(forKey: key) },
            availability: { [weak self] in self?.digestAvailability ?? .unsupportedOS },
            transcriptAccess: { [weak self] source in
                guard let self else { return .blocked }
                guard let sessionID = source.sessionID, let path = source.transcriptPath else { return .unrestricted }
                return await self.history.askTranscriptAccess(sessionID: sessionID, path: path)
            }
        )
    }

    func beginStoppingWorkspaceDigest() {
        guard digestShutdownTask == nil, let workspaceDigestRuntime else { return }
        digestShutdownTask = Task { await workspaceDigestRuntime.stop() }
    }

    public func waitForWorkspaceDigestShutdown() async {
        beginStoppingWorkspaceDigest()
        await digestShutdownTask?.value
    }

    public var hasWorkspaceDigestRuntime: Bool { workspaceDigestRuntime != nil }

    func reloadStaleInspectorDigest() {
        switch model.inspectorTab {
        case .digest:
            workspaceDigestRuntime?.reloadStaleSelection()
        case .ask:
            guard let paneID = model.selected?.focusedPane?.id,
                  let session = askStore.activeSession(for: paneID) else { return }
            reloadStaleAskDigest(for: session)
        default:
            break
        }
    }

    func reloadStaleAskDigest(for session: AskSession) {
        guard askStore.discardInvalidWorkspaceDigest(for: session) else { return }
        refreshAskWorkspaceDigest(for: session)
    }
}

@MainActor
final class WorkspaceDigestRuntime {
    private weak var controller: LmuxController?
    private let history: HistoryModel
    private let model: any LocalDigestModel
    let coordinator: WorkspaceDigestCoordinator
    private var snapshots: [String: WorkspaceDigestSnapshot] = [:]
    private var revisions: [String: Int] = [:]
    private var selectedKey: String?
    private var selectedReloadGeneration = 0
    private var expiryTask: Task<Void, Never>?
    private var availabilityTask: Task<Void, Never>?
    private var stopped = false
    private var started = false
    private var historyLaunched = false

    init(controller: LmuxController, history: HistoryModel, model: any LocalDigestModel) {
        self.controller = controller
        self.history = history
        self.model = model
        self.coordinator = WorkspaceDigestCoordinator(storage: history, model: model, isAppActive: { [weak controller] in
            controller?.isAppActive == true
        }, onDigestUpdated: { [weak controller] cwd in
            controller?.workspaceDigestRuntime?.digestDidChange(cwd)
        })
    }

    static func defaultModel(headless: Bool) -> any LocalDigestModel {
        #if canImport(FoundationModels)
        if !headless, #available(macOS 26.0, *) { return AppleIntelligenceDigestModel() }
        #endif
        return UnavailableDigestModel()
    }

    func start(cwd: String?) {
        guard !started, !stopped else { return }
        started = true
        history.onDidInvalidateDigest = { [weak self] events in self?.invalidate(events) }
        history.onDidRefresh = { [weak self] in
            guard let self, !self.stopped, let controller = self.controller else { return }
            self.refreshAvailability()
            if let key = self.selectedKey, self.warmSnapshot(key) == nil {
                self.reloadSelected(key)
            }
            if controller.digestAvailability == .available {
                let uncached = controller.askStore.pendingContextCwds.filter { self.warmSnapshot($0) == nil }
                if !uncached.isEmpty { controller.refreshAskWorkspaceDigests(cwds: uncached) }
            }
            Task { await self.coordinator.triggerNow() }
        }
        let initial = setSelection(cwd)
        Task { [weak self] in
            guard let self else { return }
            if let initial { await initial.value }
            guard !self.stopped else { return }
            // Publish the initial persisted snapshot before the helper takes History's queue.
            self.history.launch()
            self.historyLaunched = true
            await self.coordinator.start()
            self.refreshAvailability()
            await self.coordinator.triggerNow()
        }
        if !(model is UnavailableDigestModel) {
            availabilityTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(120)) } catch { return }
                    self?.refreshAvailability()
                }
            }
        }
    }

    func stop() async {
        stopped = true
        expiryTask?.cancel()
        availabilityTask?.cancel()
        snapshots.removeAll()
        await coordinator.stop()
    }

    func refreshAvailability() {
        guard started, !stopped, let controller else { return }
        let availability = model.availability
        let changed = controller.model.digestAvailability != availability
        controller.model.digestAvailability = availability
        if availability == .available, historyLaunched {
            history.start()
            if changed { Task { await coordinator.triggerNow() } }
        }
        if changed { controller.refreshAskWorkspaceDigests() }
    }

    @discardableResult
    func setSelection(_ raw: String?) -> Task<Void, Never>? {
        guard started, !stopped else { return nil }
        let key = raw.map(canonicalDigestCwd).flatMap { $0.isEmpty ? nil : $0 }
        guard key != selectedKey else { return nil }
        selectedKey = key
        controller?.model.workspaceDigest = key.flatMap(warmSnapshot)
        pruneSnapshots()
        return key.flatMap(reloadSelected)
    }

    func warmSnapshot(_ cwd: String) -> WorkspaceDigestSnapshot? {
        guard !stopped, let snapshot = snapshots[cwd], snapshot.isCurrent() else { return nil }
        return snapshot
    }

    fileprivate func snapshot(forKey cwd: String) async -> WorkspaceDigestSnapshot? {
        guard !cwd.isEmpty, !stopped else { return nil }
        if let cached = warmSnapshot(cwd) { return cached }
        guard FileManager.default.fileExists(atPath: history.databaseURL.path) else { return nil }
        let revision = revisions[cwd, default: 0]
        guard let snapshot = await history.workspaceDigestSnapshot(canonicalCwd: cwd), snapshot.cwd == cwd,
              !stopped, !Task.isCancelled, revision == revisions[cwd, default: 0], snapshot.isCurrent() else { return nil }
        if interestedCwds.contains(cwd) {
            // An unindexed source may become verifiable without a digest invalidation.
            snapshots[cwd] = snapshot.hasUnverifiedSources ? nil : snapshot
            scheduleExpiry()
        }
        return snapshot
    }

    @discardableResult
    private func reloadSelected(_ key: String) -> Task<Void, Never> {
        selectedReloadGeneration += 1
        let generation = selectedReloadGeneration
        return Task { [weak self] in
            guard let self else { return }
            let result = await self.snapshot(forKey: key)
            guard !self.stopped, generation == self.selectedReloadGeneration, key == self.selectedKey else { return }
            self.controller?.model.workspaceDigest = result.flatMap { $0.isCurrent() ? $0 : nil }
            self.scheduleExpiry()
        }
    }

    func reloadStaleSelection() {
        guard !stopped, let controller, let selectedKey,
              controller.model.workspaceDigest?.isCurrent() == false else { return }
        controller.model.workspaceDigest = nil
        reloadSelected(selectedKey)
    }

    func digestDidChange(_ cwd: String) {
        guard !stopped, interestedCwds.contains(cwd) else { return }
        revisions[cwd, default: 0] += 1
        snapshots[cwd] = nil
        if selectedKey == cwd { reloadSelected(cwd) }
        controller?.refreshAskWorkspaceDigests(cwds: [cwd])
        scheduleExpiry()
    }

    private func invalidate(_ events: [DigestInvalidation]) {
        guard !stopped, let controller else { return }
        let affected = Set(events.flatMap(\.cwds))
        for cwd in affected {
            revisions[cwd, default: 0] += 1
            snapshots[cwd] = nil
        }
        if let selectedKey, affected.contains(selectedKey) {
            controller.model.workspaceDigest = nil
            reloadSelected(selectedKey)
        }
        controller.invalidateAskContexts(events)
        controller.refreshAskWorkspaceDigests(cwds: affected)
        pruneSnapshots()
    }

    private var interestedCwds: Set<String> {
        var keys = controller?.model.askStore.pendingContextCwds ?? []
        if let selectedKey { keys.insert(selectedKey) }
        return keys
    }

    func pruneSnapshots() {
        let interested = interestedCwds
        snapshots = snapshots.filter { interested.contains($0.key) }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        let expiries = snapshots.values.compactMap(\.nextExpiry)
        let publishedExpiries = [controller?.model.workspaceDigest?.nextExpiry,
                                 controller?.model.askStore.nextWorkspaceDigestExpiry].compactMap { $0 }
        guard let deadline = (expiries + publishedExpiries).min() else { return }
        expiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(deadline.timeIntervalSinceNow, 0))) } catch { return }
            self?.expire()
        }
    }

    private func expire() {
        guard !stopped, let controller else { return }
        let expired = Set(snapshots.filter { !$0.value.isCurrent() }.keys)
        for cwd in expired {
            revisions[cwd, default: 0] += 1
            snapshots[cwd] = nil
        }
        let publishedExpired = controller.model.workspaceDigest?.isCurrent() == false
        if publishedExpired {
            controller.model.workspaceDigest = nil
        }
        if let selectedKey, publishedExpired || expired.contains(selectedKey) {
            reloadSelected(selectedKey)
        }
        controller.model.askStore.expireWorkspaceDigests()
        controller.refreshAskWorkspaceDigests(cwds: expired)
        scheduleExpiry()
    }
}
