// @feature: ask-context-ai-digest.feature

import AppKit
import Foundation
import LmuxHooks
import LmuxSessions
import LmuxTerminal
import SwiftUI
import Vision
@testable import LmuxUI

private func askDigestFixture(_ cwd: String, now: Date) -> WorkspaceDigestChunk {
    WorkspaceDigestChunk(
        id: 1, sessionID: "source", cwd: cwd, startTurn: 1, endTurn: 2,
        startTimestamp: now.addingTimeInterval(-60), endTimestamp: now,
        summary: "Completed the cache integration.", createdAt: now
    )
}

@MainActor
func runAskRewindMetadataChecks(_ report: Report) async {
    guard let runtime = GhosttyRuntime() else {
        report.check("Rewind metadata fixture initializes the terminal runtime", false)
        return
    }
    let id = UUID().uuidString.lowercased()
    var isolated = paths
    isolated.stateDir = FileManager.default.temporaryDirectory.appendingPathComponent("ask-\(id.prefix(8))")
    let cwd = isolated.stateDir.appendingPathComponent("workspace", isDirectory: true)
    let project = isolated.claudeProjects.appendingPathComponent(SessionIndex.projectDirectoryName(forCwd: cwd.path))
    let controller = LmuxController(runtime: runtime, paths: isolated, headless: true, digestModel: UnavailableDigestModel())
    defer {
        controller.shutdown()
        try? FileManager.default.removeItem(at: project)
        try? FileManager.default.removeItem(at: isolated.stateDir)
    }
    let history = controller.history!
    history.helper = nil
    controller.start()
    guard let pane = controller.model.selected?.focusedPane, let token = controller.token(for: pane) else {
        report.check("Rewind metadata fixture has a focused pane with an Ask token", false)
        return
    }

    let transcript = project.appendingPathComponent(id + ".jsonl")
    let oldTitle = "Private title generated for the abandoned branch"
    let oldArgument = "private-tool-argument"
    let survivingPrompt = "Surviving setup"
    let activePrompt = "Current branch prompt"
    let discardedPrompt = "Private abandoned prompt"
    let spec: [String: Any] = [
        "title": "Rewind metadata", "intro": "Review the available context.",
        "questions": [["id": "q", "question": "Continue?", "allowFreeText": true]],
    ]
    func ask() async -> AskSessionContext? {
        let response = controller.handleAskCreate(["token": token, "spec": spec])
        guard let askID = response["sessionId"] as? String, let fresh = controller.askStore.session(id: askID) else { return nil }
        defer { controller.askStore.cancel(sessionID: askID) }
        guard await waitFor(3, { !fresh.isLoadingContext }) else { return nil }
        return fresh.context
    }

    do {
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let start = Date().addingTimeInterval(-3600)
        let survivingTurn = FixtureTurn(prompt: survivingPrompt, reply: "Surviving reply")
        let indexedPrefix = fixtureJSONL(session: id, cwd: cwd.path, turns: [survivingTurn], start: start, aiTitle: oldTitle)
        let original = fixtureJSONL(session: id, cwd: cwd.path, turns: [
            survivingTurn, FixtureTurn(prompt: discardedPrompt, reply: "Private abandoned reply"),
        ], start: start, aiTitle: oldTitle)
        try indexedPrefix.write(to: transcript, atomically: true, encoding: .utf8)
        pane.cwd = cwd.path
        pane.claudeSessionID = id
        pane.transcriptPath = transcript.path
        controller.handleHook(try HookEvent(paneID: pane.id, payload: [
            "hook_event_name": "PreToolUse", "session_id": id, "tool_name": "Bash",
            "tool_use_id": "abandoned-tool", "tool_input": ["command": oldArgument],
        ]))
        await history.refresh()
        let response = controller.handleAskCreate(["token": token, "spec": spec])
        guard let askID = response["sessionId"] as? String, let existing = controller.askStore.session(id: askID) else {
            throw CocoaError(.featureUnsupported)
        }
        defer { controller.askStore.cancel(sessionID: askID) }
        let loaded = await waitFor(3) { !existing.isLoadingContext }
        let before = existing.context
        report.check("Ask displays the stored title and pane tool argument before rewind",
                     loaded && before?.sessionTitle == oldTitle && before?.recentTools == ["Bash: \(oldArgument)"])

        try original.write(to: transcript, atomically: false, encoding: .utf8)
        let baseline = DigestTranscriptBaseline(path: transcript.path, turnUUIDs: ["\(id)-u1", "\(id)-u2"])
        _ = try await history.prepareDigestRewind(sessionID: id, fromTurnUUID: "\(id)-u2", transcriptBaseline: baseline)
        let blocked = await history.canReadAskTranscript(sessionID: id, path: transcript.path)
        let cleared = await waitFor(3) { existing.context?.initialGoal == nil && !existing.isLoadingContext }
        let activeBranch: [[String: Any]] = [
            ["type": "user", "uuid": "branch-user", "parentUuid": "\(id)-a1", "turnOrigin": "human",
             "message": ["role": "user", "content": activePrompt]],
            ["type": "assistant", "uuid": "branch-reply", "parentUuid": "branch-user",
             "message": ["id": "branch-message", "role": "assistant", "content": [["type": "text", "text": "Current branch reply"]]]],
            ["type": "last-prompt", "leafUuid": "branch-reply", "explicit": true],
        ]
        let writer = try FileHandle(forWritingTo: transcript)
        _ = try writer.seekToEnd()
        for line in activeBranch {
            try writer.write(contentsOf: JSONSerialization.data(withJSONObject: line) + Data([0x0A]))
        }
        try writer.close()
        await history.refresh()
        let restored = await waitFor(3) {
            existing.context?.initialGoal == survivingPrompt && existing.context?.recentTurns.map(\.promptSummary) == [activePrompt]
        }
        report.check("An active Ask restores effective turns when rewind removes an unindexed suffix",
                     cleared && restored && controller.askStore.activeSession(for: pane.id) === existing
                        && existing.context?.sessionTitle == nil && existing.context?.recentTools.isEmpty == true)
        _ = await history.indexCodexHome(drop: true)
        let released = await history.canReadAskTranscript(sessionID: id, path: transcript.path)
        let after = await ask()
        let file = try String(contentsOf: transcript, encoding: .utf8)
        report.check("A fresh Ask resumes effective branch turns after an append-only rewind",
                     !blocked && released && file.hasPrefix(original) && after?.initialGoal == survivingPrompt
                        && after?.recentTurns.map(\.promptSummary) == [activePrompt],
                     "Published context: \(String(describing: after))")
        report.check("A fresh Ask omits abandoned metadata after rewind reconciliation and index reopen",
                     after != nil && after?.sessionTitle == nil && after?.recentTools.isEmpty == true,
                     "Published context: \(String(describing: after))")
    } catch {
        report.check("Sets up the append-only Ask rewind fixture", false, "\(error)")
    }
    await controller.waitForWorkspaceDigestShutdown()
    await history.drain()
}

@MainActor
func runWorkspaceDigestAskCardChecks(_ report: Report) async {
    let now = Date(timeIntervalSince1970: 10_000)
    let chunk = askDigestFixture("/ask-card", now: now)
    let overview = "Reviewed the workspace digest."
    let toggleLabel = "最近 3 小時時間軸（1）"
    let context = AskSessionContext(workspaceOverview: overview, recentDigestChunks: [chunk])
    let legacy = AskSessionContext(sessionTitle: "Legacy task")
    report.check("Ask card accepts overview-only or timeline-only content",
                 AskContextCardView.hasVisibleContent(AskSessionContext(workspaceOverview: overview))
                    && AskContextCardView.hasVisibleContent(AskSessionContext(recentDigestChunks: [chunk]))
                    && !AskContextCardView.hasVisibleContent(AskSessionContext()))

    let bounds = NSRect(x: 0, y: 0, width: 420, height: 360)
    let offscreen = NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: bounds.size)
    let window = NSWindow(contentRect: offscreen, styleMask: [.borderless], backing: .buffered, defer: false)
    window.collectionBehavior = [.transient, .ignoresCycle]
    window.isReleasedWhenClosed = false
    window.setFrameOrigin(offscreen.origin)
    let intro = String(repeating: "Review the relevant changes before answering. ", count: 3)
    let host = NSHostingView(rootView: AskContextCardView(context: context, isLoading: false, lenient: false, intro: intro))
    let container = NSView(frame: bounds)
    window.contentView = container
    host.sizingOptions = []
    host.frame = bounds
    container.addSubview(host)
    guard NSScreen.screens.allSatisfy({ !$0.frame.intersects(window.frame) }) else {
        report.check("Ask card fixture stays off the display", false)
        return
    }
    window.orderFrontRegardless()
    defer { window.close() }
    func layout() {
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
    }
    let loaded = await waitFor(2) {
        layout()
        return askDigestHasText(overview, in: host)
    }
    let toggle = askDigestNodes(in: host).first {
        $0.accessibilityRole?() == .button && traceNodeTexts($0).contains(toggleLabel)
    }
    func renderedToggleBox() -> CGRect? {
        askDigestRenderedText(in: host).first {
            askDigestTextMatches($0.text, toggleLabel)
        }?.box
    }
    let mountedToggle = toggle != nil || renderedToggleBox() != nil
    report.check("Mounted Ask card displays the overview and a collapsed timeline button",
                 loaded && mountedToggle && !askDigestHasText(chunk.summary, in: host),
                 "AX: \(askDigestNodes(in: host).flatMap(traceNodeTexts)); rendered: \(askDigestRenderedText(in: host).map(\.text))")
    func hasExpandedTimeline() -> Bool {
        layout()
        return askDigestHasText(chunk.summary, in: host)
    }
    var opened = false
    if let toggle {
        if let frame = (toggle as? NSAccessibilityElementProtocol)?.accessibilityFrame(), !frame.isEmpty {
            let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
            await click(host, at: host.convert(point, from: nil))
        } else if let button = toggle as? NSAccessibilityButton {
            _ = button.accessibilityPerformPress()
        }
        opened = await waitFor(1, hasExpandedTimeline)
    }
    if !opened, let box = renderedToggleBox() {
        let y = host.isFlipped ? 1 - box.midY : box.midY
        await click(host, at: NSPoint(x: box.midX * host.bounds.width, y: y * host.bounds.height))
        opened = await waitFor(2, hasExpandedTimeline)
    }
    report.check("The mounted Ask timeline button reveals the chunk summary", opened,
                 "AX: \(askDigestNodes(in: host).flatMap(traceNodeTexts)); rendered: \(askDigestRenderedText(in: host).map(\.text))")

    host.rootView = AskContextCardView(context: legacy, isLoading: false, lenient: true, intro: "")
    let showedLegacy = await waitFor(2) {
        layout()
        return askDigestHasText("Legacy task", in: host)
    }
    report.check("The mounted legacy card has no digest section",
                 showedLegacy && !askDigestHasText(toggleLabel, in: host) && !askDigestHasText(overview, in: host),
                 "AX: \(askDigestNodes(in: host).flatMap(traceNodeTexts)); rendered: \(askDigestRenderedText(in: host).map(\.text))")
}

@MainActor
private func askDigestNodes(in node: AnyObject, depth: Int = 0) -> [AnyObject] {
    guard depth < 16 else { return [] }
    return [node] + (node.accessibilityChildren?() ?? []).flatMap {
        askDigestNodes(in: $0 as AnyObject, depth: depth + 1)
    }
}

@MainActor
private func askDigestHasText(_ text: String, in host: NSView) -> Bool {
    let labels = askDigestNodes(in: host).flatMap(traceNodeTexts)
    return labels.contains { askDigestTextMatches($0, text) }
        || askDigestRenderedText(in: host).contains { askDigestTextMatches($0.text, text) }
}

private func askDigestTextMatches(_ actual: String, _ expected: String) -> Bool {
    let allowed = CharacterSet.alphanumerics
    let actual = String(String.UnicodeScalarView(actual.unicodeScalars.filter(allowed.contains)))
    let expected = String(String.UnicodeScalarView(expected.unicodeScalars.filter(allowed.contains)))
    return actual.localizedCaseInsensitiveContains(expected)
}

@MainActor
private func askDigestRenderedText(in host: NSView) -> [(text: String, box: CGRect)] {
    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return [] }
    host.cacheDisplay(in: host.bounds, to: bitmap)
    guard let image = bitmap.cgImage else { return [] }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hant", "en-US"]
    request.usesLanguageCorrection = false
    guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return [] }
    return (request.results ?? []).compactMap { observation in
        observation.topCandidates(1).first.map { ($0.string, observation.boundingBox) }
    }
}

// @scenario: 本機模型不可用或尚無快取時待確認面板靜默降級回現有上下文補充
@MainActor
func runWorkspaceDigestAskChecks(_ report: Report) async {
    let now = Date(timeIntervalSince1970: 10_000)
    let source = AskContextSource(paneID: "pane-b", sessionID: "source", transcriptPath: "/tmp/source.jsonl", cwd: "/tmp/b")
    let cwd = source.cwd!
    let chunk = askDigestFixture(cwd, now: now)
    let legacy = AskSessionContext(sessionTitle: "Original task", gitBranch: "main")
    let snapshot = WorkspaceDigestSnapshot(
        cwd: cwd, overview: " Working in workspace B.  ", chunks: [chunk], nextExpiry: now.addingTimeInterval(60)
    )
    let context = AskContextBuilder.applyingWorkspaceDigest(snapshot, availability: .available, to: legacy, now: now)
    report.check("Ask projects trimmed cached overview independently of legacy context",
                 context.workspaceOverview == "Working in workspace B." && context.recentDigestChunks == [chunk]
                    && context.sessionTitle == legacy.sessionTitle)
    let chunksOnly = WorkspaceDigestSnapshot(cwd: cwd, chunks: [chunk])
    report.check("Ask falls back silently for unavailable models and incomplete cache",
                 AskContextBuilder.applyingWorkspaceDigest(snapshot, availability: .modelNotReady, to: legacy, now: now) == legacy
                    && AskContextBuilder.applyingWorkspaceDigest(chunksOnly, availability: .available, to: legacy, now: now) == legacy)
    report.check("Ask context counts overview-only and chunks-only content",
                 !AskSessionContext(workspaceOverview: "Overview").isEmpty
                    && !AskSessionContext(recentDigestChunks: [chunk]).isEmpty
                    && AskSessionContext(workspaceOverview: " \n ").isEmpty)

    let spec = AskSpec(intro: "Digest test", questions: [AskQuestion(id: "q", question: "Continue?", allowFreeText: true)])
    let store = AskSessionStore(now: { now })
    let open = try! store.create(spec: spec, paneID: source.paneID, createdInsidePane: true, source: source)
    let queued = try! store.create(spec: spec, paneID: source.paneID, createdInsidePane: true, source: source)
    var requestedCwds: [String] = []
    let loader = AskSessionContextLoader(
        warmSnapshot: { key in requestedCwds.append(key); return key == cwd ? snapshot : nil },
        loadSnapshot: { _ in nil }, availability: { .available }, transcriptAccess: { _ in .blocked }
    )
    let reads = [open, queued].map { session in
        let legacyGeneration = session.legacyContextGeneration
        loader.publishWarmDigest(for: session, in: store)
        return (session, legacyGeneration, session.digestContextGeneration)
    }
    report.check("Warm Ask uses the captured source pane cwd before legacy enrichment completes",
                 requestedCwds == [cwd, cwd] && reads.allSatisfy { $0.0.context?.workspaceOverview == "Working in workspace B." })

    for (session, legacyGeneration, _) in reads {
        store.publishLegacyContext(legacy, for: session, generation: legacyGeneration)
    }
    _ = store.invalidateContexts([DigestInvalidation(id: 1, sessionID: "source", path: source.transcriptPath, cwds: [cwd])])
    for (session, legacyGeneration, digestGeneration) in reads {
        store.publishLegacyContext(legacy, for: session, generation: legacyGeneration)
        store.publishWorkspaceDigest(snapshot, availability: .available, for: session, generation: digestGeneration)
    }
    report.check("Invalidation clears open and queued Ask content and rejects old read completions",
                 reads.allSatisfy { session, _, _ in
                     session.context?.workspaceOverview == nil && session.context?.sessionTitle == nil
                         && session.context?.gitBranch == "main" && session.context?.recentDigestChunks.isEmpty == true
                 })

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let transcript = directory.appendingPathComponent("old-session.jsonl")
    try! [
        #"{"type":"custom-title","customTitle":"Old transcript title"}"#,
        #"{"type":"user","uuid":"u1","parentUuid":null,"turnOrigin":"human","message":{"role":"user","content":"Old transcript prompt"}}"#,
        #"{"type":"assistant","uuid":"a1","parentUuid":"u1","message":{"id":"m1","role":"assistant","content":[{"type":"text","text":"Old transcript reply"}]}}"#,
    ].joined(separator: "\n").appending("\n").write(to: transcript, atomically: true, encoding: .utf8)
    let oldSource = AskContextSource(paneID: "pane-b", sessionID: "old-session", transcriptPath: transcript.path, cwd: directory.path)
    let cache = TranscriptCache()
    let visible = await AskContextBuilder.prepare(
        for: oldSource, toolEntries: [], transcripts: cache, activeGitSnapshot: nil, transcriptAccess: { _ in .unrestricted }
    ).validatedContext()
    let hidden = await AskContextBuilder.prepare(
        for: oldSource, toolEntries: [], transcripts: cache, activeGitSnapshot: nil, transcriptAccess: { _ in .blocked }
    ).validatedContext()
    var eligibilityChecks = 0
    let hiddenDuringRead = await AskContextBuilder.prepare(
        for: oldSource, toolEntries: [], transcripts: cache, activeGitSnapshot: nil,
        transcriptAccess: { _ in eligibilityChecks += 1; return eligibilityChecks == 1 ? .unrestricted : .blocked }
    ).validatedContext()
    report.check("Fresh and in-flight Ask reads suppress hidden transcript bytes even when still on disk",
                 visible.sessionTitle == "Old transcript title" && visible.initialGoal == "Old transcript prompt"
                    && hidden.isEmpty && hiddenDuringRead.isEmpty)

    let controller = makeController()
    defer { controller.shutdown() }
    let ask = try! controller.askStore.create(
        spec: spec, paneID: oldSource.paneID, createdInsidePane: true, source: oldSource
    )
    let original = try! String(contentsOf: transcript, encoding: .utf8)
    let replacement = Data(original.replacingOccurrences(of: "Old transcript", with: "New transcript").utf8)
    let originalMtime = Date(timeIntervalSince1970: 10_000)
    try! FileManager.default.setAttributes([.modificationDate: originalMtime], ofItemAtPath: transcript.path)
    let originalInode = try! FileManager.default.attributesOfItem(atPath: transcript.path)[.systemFileNumber] as! NSNumber
    var checksBeforePublish = 0
    controller.askContextLoader.transcriptAccess = { _ in
        checksBeforePublish += 1
        if checksBeforePublish == 2 {
            let writer = try! FileHandle(forWritingTo: transcript)
            try! writer.write(contentsOf: replacement)
            try! writer.close()
            try! FileManager.default.setAttributes([.modificationDate: originalMtime], ofItemAtPath: transcript.path)
        }
        return .unrestricted
    }
    controller.populateLegacyAskContext(ask)
    let complete = await waitFor(3) { !ask.isLoadingContext }
    let attributes = try! FileManager.default.attributesOfItem(atPath: transcript.path)
    report.check("Ask preserves the pane path, inode, size and mtime in the in-place rewrite fixture",
                 checksBeforePublish == 2 && attributes[.systemFileNumber] as? NSNumber == originalInode
                     && attributes[.size] as? Int == original.utf8.count
                     && attributes[.modificationDate] as? Date == originalMtime)
    report.check("Ask publishes no captured transcript text after a same-inode rewrite",
                 complete && ask.context != nil && ask.context?.isEmpty == true,
                 "Published context: \(String(describing: ask.context))")

    controller.askContextLoader = .legacy
    let warmTranscript = directory.appendingPathComponent("warm-session.jsonl")
    let warmSource = AskContextSource(paneID: oldSource.paneID, sessionID: "warm-session",
                                     transcriptPath: warmTranscript.path, cwd: directory.path)
    let padding = String(repeating: "x", count: 8_192)
    let warmText = original + "{\"type\":\"file-history-snapshot\",\"padding\":\"\(padding)\"}\n"
    try! warmText.write(to: warmTranscript, atomically: true, encoding: .utf8)
    try! FileManager.default.setAttributes([.modificationDate: originalMtime], ofItemAtPath: warmTranscript.path)

    func loadWarmAsk() async -> AskSessionContext? {
        let session = try! controller.askStore.create(spec: spec, paneID: warmSource.paneID,
                                                       createdInsidePane: true, source: warmSource)
        defer { controller.askStore.cancel(sessionID: session.id) }
        controller.populateLegacyAskContext(session)
        guard await waitFor(3, { !session.isLoadingContext }) else { return nil }
        return session.context
    }
    let firstWarmRead = await loadWarmAsk()
    let writer = try! FileHandle(forWritingTo: warmTranscript)
    try! writer.write(contentsOf: replacement)
    try! writer.close()
    try! FileManager.default.setAttributes([.modificationDate: originalMtime], ofItemAtPath: warmTranscript.path)
    let secondWarmRead = await loadWarmAsk()
    report.check("A fresh Ask reloads an early transcript rewrite behind an unchanged tail",
                 firstWarmRead?.initialGoal == "Old transcript prompt" && secondWarmRead?.initialGoal == "New transcript prompt"
                     && secondWarmRead?.sessionTitle == "New transcript title",
                 "Published context: \(String(describing: secondWarmRead))")
}
