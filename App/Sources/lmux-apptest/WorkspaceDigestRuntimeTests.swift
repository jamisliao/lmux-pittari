import AppKit
import Foundation
import LmuxTerminal
import LmuxSessions
@testable import LmuxUI

@MainActor
func runWorkspaceDigestRuntimeChecks(_ report: Report) async {
    guard let runtime = GhosttyRuntime() else {
        report.check("initializes runtime for digest controller", false)
        return
    }
    let controller = LmuxController(runtime: runtime, headless: true)
    report.check("headless controller defaults to unavailable model", controller.digestAvailability == .unsupportedOS)
    let injected = LmuxController(runtime: runtime, headless: true, digestModel: UnavailableDigestModel())
    report.check("injected deterministic model is available to the digest runtime", injected.digestCoordinator != nil)
    report.check("no working directory yields no cached digest", injected.warmWorkspaceDigest(for: "") == nil)
    await runColdDigestStartupCheck(report)
    await runDigestReadRecoveryCheck(report, runtime: runtime)
    await runAskDigestReadRecoveryCheck(report, runtime: runtime)
    await runProvisionalDigestRecoveryCheck(report, runtime: runtime)
    await runWarmAskDigestAfterSourceMoveCheck(report, runtime: runtime)
    await runStaleDigestOnWorkspaceSwitchCheck(report, runtime: runtime)
    await runDigestReadWhileHistoryBusyCheck(report, runtime: runtime)
    await runDigestSelectionSymlinkCheck(report, runtime: runtime)
    await runPublishedDigestExpiryCheck(report, runtime: runtime)
}

@MainActor
private func runDigestReadRecoveryCheck(_ report: Report, runtime: GhosttyRuntime) async {
    await withDigestReadFixture(runtime: runtime) { controller, digestRuntime, cwd, project in
        let fm = FileManager.default
        try fm.createDirectory(at: controller.history.databaseURL, withIntermediateDirectories: false)
        digestRuntime.start(cwd: nil)
        await digestRuntime.setSelection(cwd.path)?.value
        await controller.history.refresh()
        report.check("a failed SQLite digest read leaves the selected workspace uncached",
                     controller.history.lastError != nil && controller.model.workspaceDigest == nil
                        && controller.warmWorkspaceDigest(for: cwd.path) == nil)

        // Opening the fixture as SQLite applies the database's private file permissions.
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: controller.history.databaseURL.path)
        try fm.removeItem(at: controller.history.databaseURL)
        let summary = try seedDigestReadFixture(history: controller.history, cwd: cwd, project: project)
        await controller.history.refresh()
        let recovered = await waitFor(2) { controller.model.workspaceDigest?.chunks.first?.summary == summary }
        report.check("successful History refresh retries the selected workspace after a failed digest read",
                     controller.history.lastError == nil && recovered)
    } onError: {
        report.check("digest read recovery fixture completes", false, String(describing: $0))
    }
}

@MainActor
private func runAskDigestReadRecoveryCheck(_ report: Report, runtime: GhosttyRuntime) async {
    let model = DelayedAvailabilityModel()
    model.makeAvailable()
    await withDigestReadFixture(runtime: runtime, digestModel: model) { controller, _, cwd, project in
        let fm = FileManager.default
        let database = controller.history.databaseURL
        let selected = cwd.deletingLastPathComponent().appendingPathComponent("selected")
        try fm.createDirectory(at: selected, withIntermediateDirectories: false)
        try fm.createDirectory(at: database, withIntermediateDirectories: false)
        controller.start(openingDirectories: [cwd.path, selected.path])
        let askKey = canonicalDigestCwd(cwd.path)
        let selectedKey = canonicalDigestCwd(selected.path)
        guard let pane = controller.model.workspaces.flatMap(\.panes).first(where: {
            $0.cwd.map(canonicalDigestCwd) == askKey
        }),
              let token = controller.token(for: pane) else {
            report.check("Ask digest recovery fixture has a background pane", false)
            return
        }
        let load = controller.askContextLoader.loadSnapshot
        var failedReads = 0
        controller.askContextLoader.loadSnapshot = { key in
            let result = await load(key)
            if key == askKey, result == nil { failedReads += 1 }
            return result
        }

        let spec: [String: Any] = ["title": "Review progress", "intro": "Review the workspace changes.",
                                  "questions": [["id": "q", "question": "Continue?", "allowFreeText": true]]]
        let asks = (0..<2).compactMap { _ -> AskSession? in
            let response = controller.handleAskCreate(["token": token, "spec": spec])
            return (response["sessionId"] as? String).flatMap { controller.askStore.session(id: $0) }
        }
        guard asks.count == 2 else {
            report.check("Ask digest recovery fixture creates open and queued sessions", false)
            return
        }
        let failed = await waitFor(2) { failedReads == asks.count }
        await controller.history.refresh()
        report.check("A failed read leaves open and queued Ask sessions in the unselected workspace without a digest",
                     failed && controller.history.lastError != nil && controller.askStore.activeSession(for: pane.id) === asks[0]
                        && canonicalDigestCwd(controller.selectedDigestDirectory ?? "") == selectedKey
                        && controller.warmWorkspaceDigest(for: cwd.path) == nil
                        && asks.allSatisfy { $0.context?.workspaceOverview == nil })
        // The failed SQLite open applies the database's private permissions to this fixture directory.
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: database.path)
        try fm.removeItem(at: database)
        let overview = "The background workspace is ready for review."
        let summary = try seedDigestReadFixture(history: controller.history, cwd: cwd, project: project, overview: overview)
        await controller.history.refresh()
        let recovered = await waitFor(2) {
            asks.allSatisfy { $0.context?.workspaceOverview == overview && $0.context?.recentDigestChunks.map(\.summary) == [summary] }
        }
        report.check("Successful History refresh retries digest reads for open and queued Ask sessions in an unselected workspace",
                     controller.history.lastError == nil && recovered
                        && canonicalDigestCwd(controller.selectedDigestDirectory ?? "") == selectedKey)
    } onError: {
        report.check("Ask digest read recovery fixture completes", false, String(describing: $0))
    }
}

@MainActor
private func runProvisionalDigestRecoveryCheck(_ report: Report, runtime: GhosttyRuntime) async {
    await withDigestReadFixture(runtime: runtime) { controller, digestRuntime, cwd, project in
        let changedID = UUID().uuidString.lowercased()
        let overview = "The original persisted workspace overview."
        let retained = try seedDigestReadFixture(history: controller.history, cwd: cwd, project: project,
                                                 summary: "The unchanged transcript summary.")
        let changed = try seedDigestReadFixture(history: controller.history, cwd: cwd, project: project,
                                                overview: overview, sessionID: changedID)
        await controller.history.refresh()
        let source = project.appendingPathComponent(changedID + ".jsonl")
        let file = try FileHandle(forWritingTo: source)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data("""
            {"type":"ai-title","aiTitle":"Appended metadata","sessionId":"\(changedID)"}

            """.utf8))

        digestRuntime.start(cwd: nil)
        await digestRuntime.setSelection(cwd.path)?.value
        report.check("Inspector can show verified chunks while an unindexed append keeps the snapshot out of the warm cache",
                     controller.model.workspaceDigest?.overview == nil
                        && controller.model.workspaceDigest?.chunks.map(\.summary) == [retained]
                        && controller.warmWorkspaceDigest(for: cwd.path) == nil)

        await controller.history.refresh()
        let recovered = await waitFor(2) {
            controller.model.workspaceDigest?.overview == overview
                && Set(controller.model.workspaceDigest?.chunks.map(\.summary) ?? []) == [retained, changed]
                && controller.warmWorkspaceDigest(for: cwd.path)?.overview == overview
        }
        report.check("History refresh restores the original persisted overview and chunks after a metadata-only append",
                     controller.history.lastError == nil && recovered)
    } onError: {
        report.check("Provisional digest recovery fixture completes", false, String(describing: $0))
    }
}

@MainActor
private func runWarmAskDigestAfterSourceMoveCheck(_ report: Report, runtime: GhosttyRuntime) async {
    let model = DelayedAvailabilityModel()
    model.makeAvailable()
    await withDigestReadFixture(runtime: runtime, digestModel: model) { controller, _, cwd, project in
        let sessionID = UUID().uuidString.lowercased()
        let overview = "The indexed source is still in its original location."
        let summary = try seedDigestReadFixture(history: controller.history, cwd: cwd, project: project,
                                                overview: overview, sessionID: sessionID)
        controller.start(openingDirectories: [cwd.path])
        let warmed = await waitFor(2) {
            controller.history.refreshCount > 0 && controller.warmWorkspaceDigest(for: cwd.path)?.overview == overview
        }
        guard warmed, let pane = controller.model.selected?.focusedPane, let token = controller.token(for: pane),
              let window = controller.window else {
            report.check("Moved source Ask fixture opens a pane with a warm persisted digest", false)
            return
        }
        window.setContentSize(NSSize(width: 1180, height: 800))
        controller.model.inspectorWidth = 500

        controller.history.queue.suspend()
        defer { controller.history.queue.resume() }
        let refreshCount = controller.history.refreshCount
        let spec: [String: Any] = ["title": "Review progress", "intro": "Review the workspace changes.",
                                  "questions": [["id": "q", "question": "Continue?", "allowFreeText": true]]]
        let asks = (0..<2).compactMap { _ -> AskSession? in
            let response = controller.handleAskCreate(["token": token, "spec": spec])
            return (response["sessionId"] as? String).flatMap { controller.askStore.session(id: $0) }
        }
        guard asks.count == 2, controller.askStore.activeSession(for: pane.id) === asks[0],
              asks[1].context?.workspaceOverview == overview,
              asks[1].context?.recentDigestChunks.map(\.summary) == [summary] else {
            report.check("Moved source Ask fixture preloads a digest for the queued Ask", false)
            return
        }

        let load = controller.askContextLoader.loadSnapshot
        var completedColdReads = 0
        controller.askContextLoader.loadSnapshot = { key in
            let snapshot = await load(key)
            completedColdReads += 1
            return snapshot
        }
        let host = controller.root.rightInspectorHost
        controller.showInspectorTab(.ask)
        let askInitiallyMounted = await waitFor(2) { traceTexts(in: host).contains(overview) }
        controller.showInspectorTab(.digest)
        let digestInitiallyMounted = await waitFor(2) { traceTexts(in: host).contains(summary) }
        controller.toggleInspector()
        let digestHidden = await waitFor(2) { host.isHidden }

        let source = project.appendingPathComponent(sessionID + ".jsonl")
        try FileManager.default.moveItem(at: source, to: source.appendingPathExtension("moved"))
        let warmIsUnavailable = controller.warmWorkspaceDigest(for: cwd.path) == nil
        let staleDigestWasPublished = controller.model.workspaceDigest?.overview == overview
        controller.toggleInspector()
        let digestReopened = await waitFor(2) {
            let labels = traceTexts(in: host)
            return !host.isHidden && labels.contains("尚無近期脈絡摘要")
                && !labels.contains(overview) && !labels.contains(summary)
        }
        report.check("Reopening Digest drops a published summary after its source moves",
                     digestInitiallyMounted && digestHidden && staleDigestWasPublished && digestReopened)

        let staleAskWasPublished = asks[0].context?.workspaceOverview == overview
        controller.showInspectorTab(.ask)
        let askReopened = await waitFor(2) {
            let labels = traceTexts(in: host)
            return labels.contains("Review progress") && !labels.contains(overview)
                && !labels.contains("最近 3 小時時間軸（1）")
        }
        let askReloaded = await waitFor(2) { completedColdReads == 1 }
        report.check("Returning to an active Ask drops its published digest and retries the read",
                     askInitiallyMounted && staleAskWasPublished && askReopened && askReloaded
                        && controller.askStore.activeSession(for: pane.id) === asks[0]
                        && controller.history.refreshCount == refreshCount)
        let readsBeforePromotion = completedColdReads

        controller.askStore.cancel(sessionID: asks[0].id)
        let promoted = asks[1]
        report.check("A promoted Ask clears its moved-source digest before the replacement read",
                     controller.askStore.activeSession(for: pane.id) === promoted
                        && promoted.context?.workspaceOverview == nil && promoted.context?.recentDigestChunks.isEmpty == true
                        && completedColdReads == readsBeforePromotion && controller.history.refreshCount == refreshCount)
        let promotionReadCompleted = await waitFor(2) { completedColdReads == readsBeforePromotion + 1 }
        report.check("A promoted Ask retries the digest without restoring moved-source content",
                     promotionReadCompleted && promoted.context?.workspaceOverview == nil
                        && promoted.context?.recentDigestChunks.isEmpty == true)

        let expectedColdReads = completedColdReads + 1
        let response = controller.handleAskCreate(["token": token, "spec": spec])
        let ask = (response["sessionId"] as? String).flatMap { controller.askStore.session(id: $0) }
        let hiddenAtCreation = ask != nil && ask?.context?.workspaceOverview == nil
        let readCompleted = await waitFor(2) { completedColdReads == expectedColdReads }
        report.check("A new Ask refuses a warm digest from a moved source while History still has the old index",
                     warmIsUnavailable && hiddenAtCreation && readCompleted
                        && ask?.context?.workspaceOverview == nil && ask?.context?.recentDigestChunks.isEmpty != false
                        && controller.history.refreshCount == refreshCount, "Ask creation: \(response)")
    } onError: {
        report.check("Moved source Ask fixture completes", false, String(describing: $0))
    }
}

/// 兩個 workspace 在同一個目錄，切換時不會重新選取摘要，所以過期的摘要要靠 Inspector 展開時清掉。
@MainActor
private func runStaleDigestOnWorkspaceSwitchCheck(_ report: Report, runtime: GhosttyRuntime) async {
    let model = DelayedAvailabilityModel()
    model.makeAvailable()
    await withDigestReadFixture(runtime: runtime, digestModel: model) { controller, _, cwd, project in
        let sessionID = UUID().uuidString.lowercased()
        let overview = "The digest was published before its source moved."
        _ = try seedDigestReadFixture(history: controller.history, cwd: cwd, project: project,
                                      overview: overview, sessionID: sessionID)
        controller.start(openingDirectories: [cwd.path])
        let published = await waitFor(2) {
            controller.history.refreshCount > 0 && controller.model.workspaceDigest?.overview == overview
        }
        guard published, let expanded = controller.model.selected else {
            report.check("Workspace switch fixture publishes a digest", false)
            return
        }
        controller.history.queue.suspend()
        defer { controller.history.queue.resume() }
        controller.showInspectorTab(.digest)
        let collapsed = controller.newWorkspace(cwd: cwd.path, select: false)
        collapsed.inspectorVisible = false
        controller.select(collapsed)

        let source = project.appendingPathComponent(sessionID + ".jsonl")
        try FileManager.default.moveItem(at: source, to: source.appendingPathExtension("moved"))
        let staleWhileCollapsed = !controller.model.inspectorVisible
            && controller.model.workspaceDigest?.overview == overview
        controller.select(expanded)
        report.check("Switching from a collapsed to an expanded workspace in the same directory drops a stale digest",
                     staleWhileCollapsed && controller.model.inspectorVisible && controller.model.workspaceDigest == nil,
                     "stale=\(staleWhileCollapsed) visible=\(controller.model.inspectorVisible) "
                        + "digest=\(controller.model.workspaceDigest?.overview ?? "nil")")
    } onError: {
        report.check("Workspace switch digest fixture completes", false, String(describing: $0))
    }
}

@MainActor
private func runDigestReadWhileHistoryBusyCheck(_ report: Report, runtime: GhosttyRuntime) async {
    let model = DelayedAvailabilityModel()
    model.makeAvailable()
    await withDigestReadFixture(runtime: runtime, digestModel: model) { controller, _, cwd, project in
        let fm = FileManager.default
        let askCwd = cwd.deletingLastPathComponent().appendingPathComponent("asking")
        let startingCwd = cwd.deletingLastPathComponent().appendingPathComponent("starting")
        let askProject = project.deletingLastPathComponent()
            .appendingPathComponent(SessionIndex.projectDirectoryName(forCwd: askCwd.path))
        try fm.createDirectory(at: askCwd, withIntermediateDirectories: false)
        try fm.createDirectory(at: startingCwd, withIntermediateDirectories: false)
        try fm.createDirectory(at: askProject, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: askProject) }

        let inspectorOverview = "The selected workspace has a persisted overview."
        let askOverview = "The background workspace has a persisted overview."
        let inspectorSummary = try seedDigestReadFixture(history: controller.history, cwd: cwd, project: project,
                                                        overview: inspectorOverview)
        let askSummary = try seedDigestReadFixture(history: controller.history, cwd: askCwd, project: askProject,
                                                  overview: askOverview)
        controller.start(openingDirectories: [cwd.path, askCwd.path, startingCwd.path])
        let startup = await waitFor(2) { controller.history.refreshCount > 0 }
        await controller.history.drain()
        let inspectorKey = canonicalDigestCwd(cwd.path)
        let askKey = canonicalDigestCwd(askCwd.path)
        guard startup, controller.history.lastError == nil,
              let inspectorWorkspace = controller.model.workspaces.first(where: {
                  $0.focusedPane?.cwd.map(canonicalDigestCwd) == inspectorKey
              }), let askPane = controller.model.workspaces.flatMap(\.panes).first(where: {
                  $0.cwd.map(canonicalDigestCwd) == askKey
              }), let token = controller.token(for: askPane) else {
            report.check("Busy History fixture opens an index and two workspaces with persisted digests", false)
            return
        }

        let releaseHistory = DispatchSemaphore(value: 0)
        await withCheckedContinuation { entered in
            controller.history.queue.async {
                entered.resume()
                releaseHistory.wait()
            }
        }
        defer { releaseHistory.signal() }
        report.check("Workspace switch and background Ask start with cold digests",
                     controller.warmWorkspaceDigest(for: cwd.path) == nil && controller.warmWorkspaceDigest(for: askCwd.path) == nil)
        controller.select(inspectorWorkspace)
        let spec: [String: Any] = ["title": "Review progress", "intro": "Review the workspace changes.",
                                  "questions": [["id": "q", "question": "Continue?", "allowFreeText": true]]]
        let response = controller.handleAskCreate(["token": token, "spec": spec])
        let ask = (response["sessionId"] as? String).flatMap { controller.askStore.session(id: $0) }
        _ = await waitFor(2) {
            controller.model.workspaceDigest?.overview == inspectorOverview && ask?.context?.workspaceOverview == askOverview
        }
        report.check("A workspace switch reads its persisted overview and chunk while History is busy",
                     controller.model.workspaceDigest?.overview == inspectorOverview
                        && controller.model.workspaceDigest?.chunks.map(\.summary) == [inspectorSummary])
        report.check("Background Ask reads its persisted overview and chunk while History is busy",
                     ask?.context?.workspaceOverview == askOverview
                        && ask?.context?.recentDigestChunks.map(\.summary) == [askSummary], "Ask creation: \(response)")
    } onError: {
        report.check("Busy History digest fixture completes", false, String(describing: $0))
    }
}

@MainActor
private func runDigestSelectionSymlinkCheck(_ report: Report, runtime: GhosttyRuntime) async {
    await withDigestReadFixture(runtime: runtime) { controller, digestRuntime, cwd, project in
        let summary = try seedDigestReadFixture(history: controller.history, cwd: cwd, project: project)
        let alias = cwd.deletingLastPathComponent().appendingPathComponent("alias")
        let selectedKey = canonicalDigestCwd(alias.path)
        digestRuntime.start(cwd: nil)
        let load = digestRuntime.setSelection(alias.path)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: cwd)
        await load?.value
        let originalLoaded = await waitFor(2) {
            controller.model.workspaceDigest?.cwd == selectedKey
        }
        report.check("an asynchronous digest load uses the workspace key captured at selection",
                     originalLoaded && controller.model.workspaceDigest?.chunks.isEmpty == true,
                     "captured=\(selectedKey) loaded=\(controller.model.workspaceDigest?.cwd ?? "none")")

        await digestRuntime.setSelection(alias.path)?.value
        report.check("a new selection resolves the symlink and loads the target workspace digest",
                     controller.model.workspaceDigest?.cwd == canonicalDigestCwd(cwd.path)
                        && controller.model.workspaceDigest?.chunks.first?.summary == summary)
    } onError: {
        report.check("digest selection symlink fixture completes", false, String(describing: $0))
    }
}

@MainActor
private func withDigestReadFixture(runtime: GhosttyRuntime, digestModel: any LocalDigestModel = UnavailableDigestModel(),
                                   body: (LmuxController, WorkspaceDigestRuntime, URL, URL) async throws -> Void,
                                   onError: (Error) -> Void) async {
    let fm = FileManager.default
    var isolated = paths
    isolated.stateDir = fm.temporaryDirectory.appendingPathComponent("digest-read-" + UUID().uuidString.prefix(8))
    let cwd = isolated.stateDir.appendingPathComponent("workspace")
    let project = isolated.claudeProjects.appendingPathComponent(SessionIndex.projectDirectoryName(forCwd: cwd.path))
    let controller = LmuxController(runtime: runtime, paths: isolated, headless: true, digestModel: digestModel)
    controller.history.helper = nil
    defer {
        controller.shutdown()
        try? fm.removeItem(at: project)
        try? fm.removeItem(at: isolated.stateDir)
    }
    guard let digestRuntime = controller.workspaceDigestRuntime else {
        onError(CocoaError(.featureUnsupported))
        return
    }
    do {
        try fm.createDirectory(at: cwd, withIntermediateDirectories: true)
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try await body(controller, digestRuntime, cwd, project)
    } catch {
        onError(error)
    }
    await controller.waitForWorkspaceDigestShutdown()
    await controller.history.drain()
}

@MainActor
private func seedDigestReadFixture(history: HistoryModel, cwd: URL, project: URL, overview: String? = nil,
                                   sessionID: String = UUID().uuidString.lowercased(),
                                   summary: String = "The workspace digest was read from SQLite.") throws -> String {
    let now = Date()
    let turns = (1...4).map { FixtureTurn(prompt: "Read fixture prompt \($0)", reply: "Read fixture reply \($0)") }
    try fixtureJSONL(session: sessionID, cwd: cwd.path, turns: turns, start: now.addingTimeInterval(-120))
        .write(to: project.appendingPathComponent(sessionID + ".jsonl"), atomically: true, encoding: .utf8)
    let index = try SessionIndex(databaseURL: history.databaseURL, projectsRoot: history.projectsRoot, archiveDirectory: nil)
    try index.refresh()
    let batches = try index.pendingDigestBatches(limit: 100, now: now)
    guard let batch = batches.first(where: { $0.sessionID == sessionID }),
          try index.saveDigestChunk(batch: batch, summary: summary, now: now) else {
        throw CocoaError(.fileWriteUnknown)
    }
    if let overview {
        let snapshot = try index.recentWorkspaceDigest(cwd: cwd.path, now: now)
        guard let earliest = snapshot.chunks.first?.endTimestamp, let latest = snapshot.latestChunkTimestamp,
              try index.saveWorkspaceOverview(cwd: snapshot.cwd, overview: overview, sourceRevision: snapshot.sourceRevision,
                                              earliestInputEnd: earliest, latestInputEnd: latest, now: now) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
    return summary
}

private final class DelayedAvailabilityModel: LocalDigestModel, @unchecked Sendable {
    private let lock = NSLock()
    private var ready = false

    var availability: LocalDigestAvailability { lock.withLock { ready ? .available : .modelNotReady } }
    func makeAvailable() { lock.withLock { ready = true } }
    func summarizeChunk(turns: [DigestTurnInput]) async throws -> String { "整理了工作區進度。" }
    func summarizeOverview(chunks: [WorkspaceDigestChunk]) async throws -> String { "已完成工作區摘要。" }
}

@MainActor
private func runColdDigestStartupCheck(_ report: Report) async {
    guard let runtime = GhosttyRuntime() else {
        report.check("cold digest fixture initializes runtime", false)
        return
    }
    let fm = FileManager.default
    var isolated = paths
    isolated.stateDir = fm.temporaryDirectory.appendingPathComponent("cold-" + String(UUID().uuidString.prefix(8)))
    let cwd = isolated.stateDir.appendingPathComponent("project")
    let project = isolated.claudeProjects.appendingPathComponent(SessionIndex.projectDirectoryName(forCwd: cwd.path))
    let model = DelayedAvailabilityModel()
    let controller = LmuxController(runtime: runtime, paths: isolated, headless: true, digestModel: model)
    defer {
        controller.shutdown()
        try? fm.removeItem(at: project)
        try? fm.removeItem(at: isolated.stateDir)
    }
    do {
        try fm.createDirectory(at: cwd, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        let turns = (1...4).map { FixtureTurn(prompt: "Cold prompt \($0)", reply: "Cold reply \($0)") }
        try fixtureJSONL(session: id, cwd: cwd.path, turns: turns)
            .write(to: project.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
        controller.assumeAppActive = true
        controller.start(openingDirectories: [cwd.path])
        _ = await waitFor(3) { controller.history.available }
        report.check("unavailable model with no database keeps History unindexed",
                     controller.history.available && !controller.history.started
                         && !fm.fileExists(atPath: controller.history.databaseURL.path))
        model.makeAvailable()
        controller.workspaceDigestRuntime?.refreshAvailability()
        let generated = await waitFor(6) {
            controller.model.workspaceDigest?.overview == "已完成工作區摘要。"
        }
        report.check("newly available model indexes and publishes a digest without opening History",
                     generated && controller.history.started)
        if let pane = controller.model.selected?.focusedPane {
            let old = controller.model.workspaceDigest
            controller.paneDidChangeDirectory(pane, isolated.stateDir.path)
            report.check("cd clears the previous directory's visible digest immediately",
                         old != nil && controller.model.workspaceDigest?.cwd != old?.cwd)
            controller.paneDidChangeDirectory(pane, cwd.path)
            let restored = await waitFor(3) { controller.model.workspaceDigest?.overview == "已完成工作區摘要。" }
            report.check("returning to the source directory restores its own cached digest", restored)
        } else {
            report.check("cold digest fixture has a focused pane for cwd switches", false)
        }
    } catch {
        report.check("cold digest fixture completes", false, String(describing: error))
    }
    await controller.waitForWorkspaceDigestShutdown()
    await controller.history.drain()
}

@MainActor
private func runPublishedDigestExpiryCheck(_ report: Report, runtime: GhosttyRuntime) async {
    let fm = FileManager.default
    var isolated = paths
    isolated.stateDir = fm.temporaryDirectory.appendingPathComponent("digest-expiry-" + UUID().uuidString.prefix(8))
    let cwd = isolated.stateDir.appendingPathComponent("project")
    let project = isolated.claudeProjects.appendingPathComponent(SessionIndex.projectDirectoryName(forCwd: cwd.path))
    let controller = LmuxController(runtime: runtime, paths: isolated, headless: true, digestModel: UnavailableDigestModel())
    defer {
        controller.shutdown()
        try? fm.removeItem(at: project)
        try? fm.removeItem(at: isolated.stateDir)
    }
    do {
        try fm.createDirectory(at: cwd, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        let replacementID = UUID().uuidString.lowercased()
        let now = Date()
        let turns = (1...4).map { FixtureTurn(prompt: "Expiry prompt \($0)", reply: "Expiry reply \($0)") }
        let transcript = fixtureJSONL(session: id, cwd: cwd.path, turns: turns,
                                      start: now.addingTimeInterval(-10_800 - 30 + 4))
        try transcript.write(to: project.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
        try fixtureJSONL(session: replacementID, cwd: cwd.path, turns: turns, start: now.addingTimeInterval(-60))
            .write(to: project.appendingPathComponent(replacementID + ".jsonl"), atomically: true, encoding: .utf8)
        let index = try SessionIndex(databaseURL: controller.history.databaseURL, projectsRoot: isolated.claudeProjects)
        try index.refresh()
        let seedTime = now.addingTimeInterval(-120)
        let summary = "The published workspace digest is about to expire."
        let replacementSummary = "The replacement digest remains current."
        let batches = try index.pendingDigestBatches(limit: 100, now: seedTime)
        guard let batch = batches.first(where: { $0.sessionID == id }),
              let replacement = batches.first(where: { $0.sessionID == replacementID }),
              try index.saveDigestChunk(batch: batch, summary: summary, now: seedTime),
              let digestRuntime = controller.workspaceDigestRuntime else {
            report.check("Inspector expiry fixture persists a soon-expiring chunk", false)
            return
        }

        controller.start(openingDirectories: [cwd.path])
        let published = await waitFor(2) { controller.model.workspaceDigest?.chunks.first?.summary == summary }
        if published, let expiry = controller.model.workspaceDigest?.nextExpiry,
           try index.saveDigestChunk(batch: replacement, summary: replacementSummary, now: now) {
            controller.history.digestReadQueue.suspend()
            digestRuntime.digestDidChange(canonicalDigestCwd(cwd.path))
            digestRuntime.pruneSnapshots()
            let stillVisible = controller.model.workspaceDigest?.chunks.first?.summary == summary
            let cacheEvicted = controller.warmWorkspaceDigest(for: cwd.path) == nil
            let cleared = await waitFor(max(expiry.timeIntervalSinceNow, 0) + 1) {
                Date() >= expiry && controller.model.workspaceDigest == nil
            }
            controller.history.digestReadQueue.resume()
            report.check("Inspector clears the published digest at expiry while its replacement read is blocked",
                         stillVisible && cacheEvicted && cleared,
                         "publishedBeforeExpiry=\(stillVisible) cacheEvicted=\(cacheEvicted) clearedAtExpiry=\(cleared)")
            let recovered = await waitFor(2) {
                controller.model.workspaceDigest?.chunks.map(\.summary) == [replacementSummary]
            }
            report.check("Inspector publishes only the remaining current digest after the digest read resumes", recovered)
        } else {
            report.check("Inspector expiry fixture publishes the soon-expiring chunk", false)
        }
    } catch {
        report.check("Inspector expiry fixture completes", false, String(describing: error))
    }
    await controller.waitForWorkspaceDigestShutdown()
    await controller.history.drain()
}

private actor SuspendedWorkspaceDigestModel: LocalDigestModel {
    nonisolated let availability: LocalDigestAvailability = .available
    private(set) var chunkCalls = 0
    private var continuation: CheckedContinuation<String, Never>?

    func summarizeChunk(turns: [DigestTurnInput]) async throws -> String {
        chunkCalls += 1
        return await withCheckedContinuation { continuation = $0 }
    }

    func summarizeOverview(chunks: [WorkspaceDigestChunk]) async throws -> String { "A generated overview." }

    func release() {
        continuation?.resume(returning: "The background pass completed.")
        continuation = nil
    }
}

// @feature: ask-context-ai-digest.feature
// @scenario: 開啟待確認面板時零延遲顯示工作區脈絡總結與可展開時間軸
@MainActor
func runWorkspaceDigestCLIChecks(_ report: Report) async {
    await runWorkspaceDigestCLICheck(report, fixture: .fullCache)
    await runWorkspaceDigestCLICheck(report, fixture: .chunksOnly)
    await runWorkspaceDigestCLICheck(report, fixture: .unavailable)
}

private enum DigestCLIFixture: String {
    case fullCache = "a cached overview"
    case chunksOnly = "chunks without an overview"
    case unavailable = "an unavailable model"
}

@MainActor
private func runWorkspaceDigestCLICheck(_ report: Report, fixture: DigestCLIFixture) async {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("ad-" + String(UUID().uuidString.prefix(8)))
    var isolatedPaths = paths
    isolatedPaths.stateDir = root
    let cwd = root.appendingPathComponent("workspace")
    let project = isolatedPaths.claudeProjects.appendingPathComponent(SessionIndex.projectDirectoryName(forCwd: cwd.path))
    let seedIDs = [UUID().uuidString.lowercased(), UUID().uuidString.lowercased()]
    let pendingID = UUID().uuidString.lowercased()
    let now = Date()
    let model = SuspendedWorkspaceDigestModel()
    let digestModel: any LocalDigestModel = fixture == .unavailable ? UnavailableDigestModel() : model
    let cachedOverview = "Workspace integration is ready for review."
    let cachedChunks = ["Prepared the workspace integration.", "Verified the release fixture."]
    let legacyTitle = "Review the fixture changes"
    guard let runtime = GhosttyRuntime(), let cli = isolatedPaths.binDir?.appendingPathComponent("lmux").path else {
        report.check("digest CLI fixture has runtime and bundled CLI", false)
        return
    }
    let controller = LmuxController(runtime: runtime, paths: isolatedPaths, headless: true, digestModel: digestModel)
    defer {
        controller.shutdown()
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: project)
    }
    do {
        try fm.createDirectory(at: cwd, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let turns = (1...4).map { FixtureTurn(prompt: "Fixture prompt \($0)", reply: "Fixture reply \($0)") }
        for (offset, id) in (seedIDs + [pendingID]).enumerated() {
            let transcript = fixtureJSONL(session: id, cwd: cwd.path, turns: turns,
                                          start: now.addingTimeInterval(-240 + TimeInterval(offset * 60)),
                                          aiTitle: legacyTitle)
            try transcript.write(to: project.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
        }
        let index = try SessionIndex(databaseURL: controller.history.databaseURL, projectsRoot: isolatedPaths.claudeProjects)
        try index.refresh()
        let batches = try index.pendingDigestBatches(limit: 100, now: now)
        for (id, summary) in zip(seedIDs, cachedChunks) {
            guard let batch = batches.first(where: { $0.sessionID == id }),
                  try index.saveDigestChunk(batch: batch, summary: summary, now: now) else {
                report.check("digest CLI fixture persists its initial chunks", false, fixture.rawValue)
                return
            }
        }
        if fixture != .chunksOnly {
            let snapshot = try index.recentWorkspaceDigest(cwd: cwd.path, now: now)
            guard let earliest = snapshot.chunks.first?.endTimestamp, let latest = snapshot.latestChunkTimestamp,
                  try index.saveWorkspaceOverview(cwd: snapshot.cwd, overview: cachedOverview,
                                                   sourceRevision: snapshot.sourceRevision,
                                                   earliestInputEnd: earliest, latestInputEnd: latest, now: now) else {
                report.check("digest CLI fixture persists its initial overview", false, fixture.rawValue)
                return
            }
        }
        controller.assumeAppActive = true
        controller.start(openingDirectories: [cwd.path])
        guard let pane = controller.model.selected?.focusedPane, let nonce = controller.token(for: pane),
              let window = controller.window else {
            report.check("digest CLI fixture opens a source pane and Inspector window", false, fixture.rawValue)
            return
        }
        window.setContentSize(NSSize(width: 1180, height: 800))
        controller.model.inspectorWidth = 500
        pane.claudeSessionID = seedIDs[0]
        pane.transcriptPath = project.appendingPathComponent(seedIDs[0] + ".jsonl").path
        let warm = await waitFor(5) {
            controller.model.workspaceDigest?.chunks.map(\.summary) == cachedChunks
                && controller.model.workspaceDigest?.overview == (fixture == .chunksOnly ? nil : cachedOverview)
        }
        if fixture != .unavailable {
            for _ in 0..<120 {
                if await model.chunkCalls > 0 { break }
                await sleepMs(25)
            }
        }
        let callsBeforeOpening = await model.chunkCalls
        let specFile = root.appendingPathComponent("digest-ask.json")
        let spec: [String: Any] = ["title": "摘要驗收", "intro": "檢查工作區摘要。", "questions": [
            ["id": "confirm", "question": "繼續嗎？", "options": ["繼續", "取消"]]
        ]]
        try JSONSerialization.data(withJSONObject: spec).write(to: specFile)
        let cliTask = Task {
            await runProcess(cli, ["ask", "--lenient", "--spec", specFile.path, "--timeout", "12"],
                             env: ["LMUX_CONTROL_SOCKET": isolatedPaths.controlSocket, "LMUX_STATE_DIR": root.path,
                                   "LMUX_PANE_NONCE": nonce])
        }
        let host = controller.root.rightInspectorHost
        var labels: [String] = []
        let timelineLabel = "最近 3 小時時間軸（\(cachedChunks.count)）"
        func askIsVisible() -> Bool {
            controller.model.inspectorTab == .ask && controller.model.inspectorVisible && !host.isHidden
        }
        if fixture == .fullCache {
            let mounted = await waitFor(4) {
                labels = traceTexts(in: host)
                return askIsVisible() && labels.contains(cachedOverview) && labels.contains(timelineLabel)
            }
            let collapsed = labels.contains("已收合") && cachedChunks.allSatisfy { !labels.contains($0) }
            let callsAfterOpening = await model.chunkCalls
            report.check("terminal CLI mounts the warm overview and collapsed timeline while inference is suspended",
                         warm && mounted && collapsed && callsBeforeOpening == 1 && callsAfterOpening == 1,
                         "warm=\(warm) calls=\(callsBeforeOpening)/\(callsAfterOpening) labels=\(labels)")

            let toggle = findAccessibilityElement(in: host) {
                $0.accessibilityRole?() == .button && traceNodeTexts($0).contains(timelineLabel)
            }
            let clicked = if let toggle { await clickAccessibilityElement(toggle, in: host) } else { false }
            let expanded = await waitFor(2) {
                labels = traceTexts(in: host)
                return labels.contains("已展開") && cachedChunks.allSatisfy(labels.contains)
            }
            report.check("clicking the mounted CLI Ask timeline reveals both persisted summaries",
                         clicked && expanded, "clicked=\(clicked) labels=\(labels)")
        } else {
            let legacyMounted = await waitFor(4) {
                labels = traceTexts(in: host)
                return askIsVisible() && labels.contains("任務：\(legacyTitle)") && labels.contains("目標：Fixture prompt 1")
            }
            let context = controller.askStore.activeSession(for: pane.id)?.context
            let hasNoDigest = context?.workspaceOverview == nil && context?.recentDigestChunks.isEmpty == true
                && [cachedOverview, timelineLabel, "工作區脈絡總結"].allSatisfy { !labels.contains($0) }
                && !labels.contains { $0.localizedCaseInsensitiveContains("Apple Intelligence") }
            let availabilityMatches = fixture == .unavailable
                ? controller.digestAvailability == .unsupportedOS
                : controller.digestAvailability == .available && callsBeforeOpening == 1
            report.check("terminal CLI mounts silent legacy context with \(fixture.rawValue)",
                         warm && legacyMounted && hasNoDigest && availabilityMatches,
                         "warm=\(warm) availability=\(controller.digestAvailability) labels=\(labels)")
        }
        controller.askStore.markAllLost()
        let cliResult = await cliTask.value
        report.check("terminal CLI completes for \(fixture.rawValue)", cliResult.status == 0, cliResult.err)
    } catch {
        report.check("digest CLI fixture completes", false, String(describing: error))
    }
    await controller.waitForWorkspaceDigestShutdown()
    await model.release()
    await controller.history.drain()
}
