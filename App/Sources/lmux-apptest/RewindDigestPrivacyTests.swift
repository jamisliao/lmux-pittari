import Foundation
import LmuxHooks
import LmuxSessions
import LmuxTerminal
import LmuxTranscript
@testable import LmuxUI

@MainActor
func rewindDigestPrivacyChecks(
    _ r: Report, fixtureDirectory: URL,
    launch: @MainActor (LmuxController, String, URL, URL, [String], Bool, [String: Any]) async -> (pane: Pane, log: String, path: String)
) async {
    func logLines(_ path: String) -> [String] {
        ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
    func keys(_ path: String) -> [String] {
        logLines(path).filter { $0.hasPrefix("key ") }.map { String($0.dropFirst(4)) }
    }
    func acts(_ path: String) -> [String] {
        logLines(path).filter { !$0.hasPrefix("key ") }
    }
    // Keep seeded History and its startup callback separate from the shared laziness checks.
    r.section = "rewind digest privacy"
    if let runtime = GhosttyRuntime(fontProfile: .korean) {
        let state = fixtureDirectory.appendingPathComponent("rewind-digest-\(UUID().uuidString.prefix(8))", isDirectory: true)
        var isolatedPaths = paths
        isolatedPaths.stateDir = state
        let isolated = LmuxController(runtime: runtime, paths: isolatedPaths, headless: true,
                                     digestModel: UnavailableDigestModel())
        isolated.history.helper = nil
        isolated.start(windowFrame: CGRect(x: 0, y: 0, width: 1280, height: 1_150))
        let fallback = isolated.model.selected

        func checkDigestRewind(_ name: String, spec: [String: Any], interrupt: Bool = false,
                               noSend: Bool = false, restoreCode: Bool = false, ambiguous: Bool = false) async {
            let backsOutWithoutCheckpoint = restoreCode && spec["direct"] as? Bool != true
            let firstMutationKey = spec["working"] != nil ? "esc" : "enter"
            let cwd = state.appendingPathComponent(name, isDirectory: true)
            let project = isolated.history.projectsRoot.appendingPathComponent(SessionIndex.projectDirectoryName(forCwd: cwd.path))
            let fm = FileManager.default
            defer { try? fm.removeItem(at: project) }
            let prompts = ["digest setup", "digest working detail", "digest source context", "private completed detail", "private final turn"]
            let id = "rw-\(name)"
            do {
                try fm.createDirectory(at: cwd, withIntermediateDirectories: true)
                try fm.createDirectory(at: project, withIntermediateDirectories: true)
                let fixture = await launch(isolated, name, cwd, project, prompts, interrupt, spec)
                let history = isolated.history!
                let now = Date()
                await history.refresh()
                guard let batch = await history.pendingDigestBatches(limit: 1_000, now: now).first(where: { $0.sessionID == id }),
                      await history.saveDigestChunk(batch: batch, summary: "Private cached detail", now: now) else {
                    r.check("\(name): seeds a real digest chunk", false)
                    return
                }
                guard let chunks = await history.recentWorkspaceDigest(cwd: cwd.path) else {
                    r.check("\(name): reads the seeded digest chunk", false)
                    return
                }
                let savedOverview = await history.saveWorkspaceOverview(cwd: chunks.cwd, overview: "Private cached overview",
                    sourceRevision: chunks.sourceRevision, earliestInputEnd: batch.endTimestamp,
                    latestInputEnd: batch.endTimestamp, now: now)
                r.check("\(name): seeds a real workspace overview", savedOverview)
                if let fallback, let selected = fixture.pane.workspace {
                    isolated.select(fallback)
                    isolated.select(selected)
                }
                r.check("\(name): Inspector holds the seeded digest",
                        await waitFor(4) { isolated.model.workspaceDigest?.overview == "Private cached overview" })

                let askJSON: [String: Any] = [
                    "title": "Privacy check", "intro": "Check the current workspace before continuing.",
                    "questions": [["id": "q", "question": "Continue?", "allowFreeText": true]],
                ]
                let askSpec = try AskSpec.parse(jsonObject: askJSON, lenient: true)
                let source = AskContextSource(paneID: fixture.pane.id, sessionID: id, transcriptPath: fixture.path, cwd: cwd.path)
                let open = try isolated.askStore.create(spec: askSpec, paneID: fixture.pane.id, createdInsidePane: true, source: source)
                let queued = try isolated.askStore.create(spec: askSpec, paneID: fixture.pane.id, createdInsidePane: true, source: source)
                let toolEntry = ToolCallEntry(id: "fixture-tool", name: "Read", category: .read,
                                              argument: "private.swift", status: .succeeded, startedAtNanos: 0)
                open.capturedToolEntries = [toolEntry]
                queued.capturedToolEntries = [toolEntry]
                // Give the fake's terminal room to render its full menu while the asks remain pending.
                if isolated.model.inspectorVisible { isolated.toggleInspector() }
                let original = AskSessionContext(sessionTitle: "Private raw title", initialGoal: "Private prompt",
                                                 recentTurns: [TranscriptTurnDigest(index: 4, promptSummary: "Private detail", replySummary: "Private reply")],
                                                 touchedFiles: ["private.swift"], recentTools: ["Private tool"],
                                                 workspaceOverview: "Private cached overview", recentDigestChunks: chunks.chunks)
                open.context = original
                queued.context = original
                let late = open.legacyContextGeneration
                func contextWasCleared(_ session: AskSession) -> Bool {
                    guard let context = session.context else { return true }
                    return context.sessionTitle == nil && context.initialGoal == nil && context.recentTurns.isEmpty
                        && context.touchedFiles.isEmpty && context.recentTools.isEmpty
                        && context.workspaceOverview == nil && context.recentDigestChunks.isEmpty
                }

                let deliver = history.onDidInvalidateDigest
                defer { history.onDidInvalidateDigest = deliver }
                var checkedFirstMutation = false
                history.onDidInvalidateDigest = { events in
                    deliver?(events)
                    guard !checkedFirstMutation, events.contains(where: { $0.sessionID == id }) else { return }
                    checkedFirstMutation = true
                    r.check("\(name): clears Inspector and both Asks before the first mutation-capable key",
                            isolated.model.workspaceDigest == nil && contextWasCleared(open) && contextWasCleared(queued)
                                && !keys(fixture.log).contains(firstMutationKey))
                    if noSend, let fallback { isolated.select(fallback) }
                }
                let target = interrupt || backsOutWithoutCheckpoint ? 2 : ambiguous ? 4 : 3
                let outcome = await isolated.rewind(fixture.pane, turnUuid: "\(id)-u\(target)", mode: .remove,
                                                    restoreCode: restoreCode)
                let allowed = await history.canReadAskTranscript(sessionID: id, path: fixture.path)
                let activity = acts(fixture.log)
                r.check("\(name): committed invalidation was observed", checkedFirstMutation)
                if noSend {
                    r.check("focus loss after prepare sends no Return and cancels that attempt",
                            outcome != .done && !keys(fixture.log).contains("enter") && allowed, "\(outcome) \(activity)")
                } else if backsOutWithoutCheckpoint {
                    r.check("an interrupt of a replied turn remains readable after the checkpoint menu backs out",
                            outcome == .failed("no code checkpoint") && activity == ["interrupt", "open", "pick 2", "close"]
                                && allowed, "\(outcome) \(activity)")
                } else {
                    let restoreOutcome: RewindOutcome = restoreCode ? .failed("no code checkpoint") : .done
                    let expected = ambiguous ? outcome != .done && keys(fixture.log).contains("enter")
                        : outcome == restoreOutcome && activity.contains("restore conversation \(target)")
                    r.check("\(name): old transcript stays suppressed after the fake processes the key",
                            expected && !allowed && fm.fileExists(atPath: fixture.path)
                                && (!interrupt || activity.contains("take back 5")), "\(outcome) \(activity)")
                    isolated.askStore.publishLegacyContext(original, for: open, generation: late)
                    let response = isolated.handleAskCreate(["token": isolated.token(for: fixture.pane) ?? "", "spec": askJSON, "lenient": true])
                    if let freshID = response["sessionId"] as? String, let fresh = isolated.askStore.session(id: freshID) {
                        _ = await waitFor(4) { !fresh.isLoadingContext }
                        r.check("\(name): a fresh Ask and an old completion cannot restore private context",
                                !fresh.isLoadingContext && contextWasCleared(fresh) && contextWasCleared(open) && contextWasCleared(queued))
                    } else {
                        r.check("\(name): opens a fresh Ask after rewind", false, "\(response)")
                    }
                }
                if noSend || backsOutWithoutCheckpoint {
                    func contextReloaded(_ ask: AskSession) -> Bool {
                        !ask.isLoadingContext && ask.context?.initialGoal == prompts.first
                            && ask.context?.recentTools == ["Read: private.swift"]
                    }
                    r.check("\(name): pending Asks reload their transcript and captured tools",
                            await waitFor(4) { contextReloaded(open) && contextReloaded(queued) })
                }
            } catch {
                r.check("\(name): prepares the isolated rewind fixture", false, "\(error)")
            }
        }

        await checkDigestRewind("digest-checkpoint", spec: ["files": true])
        await checkDigestRewind("digest-direct", spec: ["direct": true], restoreCode: true)
        await checkDigestRewind("digest-interrupt", spec: ["working": "footer", "takeback": true], interrupt: true)
        await checkDigestRewind("digest-interrupt-no-code", spec: ["working": "spinner"], restoreCode: true)
        await checkDigestRewind("digest-no-send", spec: ["files": true], noSend: true)
        await checkDigestRewind("digest-ambiguous", spec: ["working": "spinner", "close_on_pick": true], ambiguous: true)
        isolated.shutdown()
        await isolated.waitForWorkspaceDigestShutdown()
        await isolated.history.drain()
        try? FileManager.default.removeItem(at: state)
    } else {
        r.check("initializes the isolated rewind digest controller", false)
    }
}
