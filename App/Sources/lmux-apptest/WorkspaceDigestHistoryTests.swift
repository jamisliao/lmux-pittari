// @feature: ask-context-ai-digest.feature

import AppKit
import SwiftUI
@testable import LmuxSessions
@testable import LmuxUI

// @scenario: 隱藏、遺忘或刪除對話紀錄時同步清除對應的脈絡小塊與快取
@MainActor
func runDigestHistoryChecks(_ report: Report) async {
    let savedSection = report.section
    report.section = "workspace-digest history"
    defer { report.section = savedSection }
    let controller = makeController()
    defer { controller.shutdown() }
    await checkDigestHistoryInvalidations(report, controller: controller)
    await checkPendingHistoryTrash(report, controller: controller)
}

@MainActor
private func checkDigestHistoryInvalidations(_ report: Report, controller: LmuxController) async {
    let state = FileManager.default.temporaryDirectory
        .appendingPathComponent("digest-history-\(UUID().uuidString)", isDirectory: true)
    let history = HistoryModel(paths: LmuxPaths(environment: ["LMUX_STATE_DIR": state.path]), controller: controller)
    let cwd = state.appendingPathComponent("workspace", isDirectory: true)
    let project = history.projectsRoot.appendingPathComponent(SessionIndex.projectDirectoryName(forCwd: cwd.path))
    let fm = FileManager.default
    defer {
        try? fm.removeItem(at: project)
        try? fm.removeItem(at: state)
    }
    let now = Date()
    let ids = (0..<7).map { _ in UUID().uuidString.lowercased() }
    func write(_ id: String, message: String = "Original reply", replacing: Bool = true) throws -> URL {
        let file = project.appendingPathComponent(id + ".jsonl")
        let turns = (1...4).map { FixtureTurn(prompt: "Digest prompt \($0)", reply: "\(message) \($0)") }
        try fixtureJSONL(session: id, cwd: cwd.path, turns: turns, start: now.addingTimeInterval(-180))
            .write(to: file, atomically: replacing, encoding: .utf8)
        return file
    }
    do {
        try fm.createDirectory(at: cwd, withIntermediateDirectories: true)
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let files = try ids.dropLast().map { try write($0) }
        let lazyAllowed = await history.canReadAskTranscript(sessionID: ids[0], path: files[0].path)
        report.check("reading an ordinary unindexed Ask transcript preserves lazy History",
                     lazyAllowed && !fm.fileExists(atPath: history.databaseURL.path))
        let index = try SessionIndex(databaseURL: history.databaseURL, projectsRoot: history.projectsRoot,
                                     archiveDirectory: history.archiveDirectory, codexHome: history.codexHome)
        try index.refresh()
        try index.setHidden(ids[0])
        try index.setHidden(ids[0], false)
        let batches = try index.pendingDigestBatches(limit: 1_000, now: now).filter { ids.contains($0.sessionID) }
        guard batches.count == files.count, let first = batches.first else {
            report.check("test workspace has all completed source batches", false)
            return
        }
        try index.saveDigestChunk(batch: first, summary: "Persisted fixture digest", now: now)
        let initial = await history.recentWorkspaceDigest(cwd: cwd.path + "/", now: now)
        report.check("a digest read opens a fresh History connection and returns the persisted chunk",
                     initial?.chunks.map(\.summary) == ["Persisted fixture digest"] && !history.started)
        for batch in batches.dropFirst() {
            let saved = await history.saveDigestChunk(batch: batch, summary: batch.sessionID, now: now)
            report.check("a fresh History saves a source batch before its first refresh", saved)
        }
        let initialIDs = await history.recentWorkspaceDigest(cwd: cwd.path, now: now)?.chunks.map(\.sessionID) ?? []
        report.check("saved chunks are readable through History", Set(initialIDs) == Set(ids.dropLast()))

        var events: [DigestInvalidation] = []
        var unreadableChunkIDs = Set<String>()
        var refreshEventCounts: [Int] = []
        history.onDidInvalidateDigest = { delivered in
            events += delivered
            if let freshIndex = try? SessionIndex(databaseURL: history.databaseURL, projectsRoot: history.projectsRoot),
               let snapshot = try? freshIndex.recentWorkspaceDigest(cwd: cwd.path, now: now) {
                unreadableChunkIDs.formUnion(Set(delivered.map(\.sessionID)).subtracting(snapshot.chunks.map(\.sessionID)))
            }
        }
        history.onDidRefresh = { refreshEventCounts.append(events.count) }
        defer {
            history.onDidInvalidateDigest = nil
            history.onDidRefresh = nil
        }
        await history.refresh()
        report.check("refresh completion follows the refresh callback without replaying old digest invalidations",
                     refreshEventCounts == [0])

        func delivered(_ id: String, path: URL) -> Bool {
            events.contains { $0.sessionID == id && $0.path.map(canonicalDigestCwd) == canonicalDigestCwd(path.path)
                && $0.cwds.contains(canonicalDigestCwd(cwd.path)) }
                && unreadableChunkIDs.contains(id)
        }
        history.hide(ids[0])
        _ = await waitFor(3) { delivered(ids[0], path: files[0]) }
        report.check("Hide publishes the committed digest removal", delivered(ids[0], path: files[0]))
        let trash = await withCheckedContinuation { continuation in
            history.moveToTrash(ids[1]) { continuation.resume(returning: $0) }
        }
        defer { for url in trash { try? fm.removeItem(at: url) } }
        report.check("Move to Trash publishes the committed removal before completion",
                     !trash.isEmpty && delivered(ids[1], path: files[1]))
        let baseline = DigestTranscriptBaseline(path: files[2].path, turnUUIDs: (1...4).map { "\(ids[2])-u\($0)" })
        let generation = try await history.prepareDigestRewind(sessionID: ids[2], fromTurnUUID: baseline.turnUUIDs[0],
                                                               transcriptBaseline: baseline)
        let allowedDuringRewind = await history.canReadAskTranscript(sessionID: ids[2], path: files[2].path)
        report.check("rewind preparation invalidates the cached source before returning and blocks raw Ask reads",
                     delivered(ids[2], path: files[2]) && !allowedDuringRewind)
        try await history.cancelDigestRewind(sessionID: ids[2], generation: generation)
        let allowedAfterCancellation = await history.canReadAskTranscript(sessionID: ids[2], path: files[2].path)
        report.check("matching rewind cancellation makes the source readable again", allowedAfterCancellation)

        history.helper = Bundle.main.executableURL
        _ = try write(ids[3], message: "Helper replacement with a later source generation")
        let refreshBeforeHelper = refreshEventCounts.count
        await history.refresh()
        report.check("helper reindex publishes the committed rewrite before the refresh callback",
                     delivered(ids[3], path: files[3]) && refreshEventCounts.count == refreshBeforeHelper + 1
                         && refreshEventCounts.last == events.count)
        history.helper = nil

        try index.archive(ids[4])
        try fm.removeItem(at: files[4])
        await history.refresh()
        _ = try write(ids[5], message: "Archive restore indexes this changed reply")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            history.resume(ids[4]) { _ in continuation.resume() }
        }
        report.check("archive resume publishes a different transcript's committed rewrite",
                     fm.fileExists(atPath: files[4].path) && delivered(ids[5], path: files[5]))

        try await checkPartialDigestRefresh(report, history: history, file: files[3], changedID: ids[3],
                                            rejectedID: ids[6], events: { events }, write: write)
    } catch {
        report.check("test workspace operations complete", false, String(describing: error))
    }
    await history.drain()
}

@MainActor
private func checkPendingHistoryTrash(_ report: Report, controller: LmuxController) async {
    let fm = FileManager.default
    let state = fm.temporaryDirectory.appendingPathComponent("digest-history-trash-\(UUID().uuidString)", isDirectory: true)
    let paths = LmuxPaths(environment: ["LMUX_STATE_DIR": state.path])
    let history = HistoryModel(paths: paths, controller: controller)
    let cwd = state.appendingPathComponent("workspace", isDirectory: true)
    let project = history.projectsRoot.appendingPathComponent(SessionIndex.projectDirectoryName(forCwd: cwd.path))
    let ids = (0..<3).map { _ in UUID().uuidString.lowercased() }
    let privatePrompt = "Private prompt from the trashed transcript"
    defer {
        try? fm.removeItem(at: project)
        try? fm.removeItem(at: state)
    }
    do {
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try fm.createDirectory(at: cwd, withIntermediateDirectories: true)
        let files = try ids.map { id in
            let file = project.appendingPathComponent(id + ".jsonl")
            let turns = [FixtureTurn(prompt: privatePrompt, reply: "Private reply")]
            try fixtureJSONL(session: id, cwd: cwd.path, turns: turns, start: Date())
                .write(to: file, atomically: true, encoding: .utf8)
            try fm.createDirectory(at: file.deletingPathExtension(), withIntermediateDirectories: true)
            return file
        }
        let index = try SessionIndex(databaseURL: history.databaseURL, projectsRoot: history.projectsRoot,
                                     archiveDirectory: nil, codexHome: history.codexHome)
        try index.refresh()
        for (id, file) in zip(ids, files) {
            do {
                _ = try index.moveToTrash(id) { item in
                    guard item.pathExtension == "jsonl" else { throw CocoaError(.fileWriteNoPermission) }
                    try fm.moveItem(at: item, to: state.appendingPathComponent(item.lastPathComponent))
                    return nil
                }
                report.check("fixture fails after moving the main transcript", false)
            } catch let error as CocoaError where error.code == .fileWriteNoPermission {
                report.check("fixture commits index removal before sidecar failure",
                             try index.session(id) == nil && !fm.fileExists(atPath: file.path))
            }
        }

        let bounds = NSRect(x: 0, y: 0, width: 220, height: 160)
        let offscreen = NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: bounds.size)
        let window = NSWindow(contentRect: offscreen, styleMask: [.borderless], backing: .buffered, defer: false)
        window.collectionBehavior = [.transient, .ignoresCycle]
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(offscreen.origin)
        let host = SidebarHostingView(rootView: HistorySection(history: history, reduceMotion: true))
        host.sizingOptions = []
        host.frame = bounds
        window.contentView = NSView(frame: bounds)
        window.contentView?.addSubview(host)
        guard NSScreen.screens.allSatisfy({ !$0.frame.intersects(window.frame) }) else {
            report.check("History fixture stays off the display", false)
            return
        }
        window.orderFrontRegardless()
        defer { window.close() }

        func retryButton() -> AnyObject? {
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            return findAccessibilityElement(in: host) {
                $0.accessibilityRole?() == .button && $0.accessibilityIdentifier?() == "history-retry-trash"
            }
        }
        await history.refresh()
        let visibleAfterRefresh = await waitFor(2) { retryButton() != nil }
        report.check("History shows pending Trash with zero remaining sessions and no open prompt",
                     history.totalCount == 0 && visibleAfterRefresh)

        let relaunched = HistoryModel(paths: paths, controller: controller)
        host.rootView = HistorySection(history: relaunched, reduceMotion: true)
        relaunched.launch()
        let visibleAfterLaunch = await waitFor(2) { relaunched.refreshCount > 0 && retryButton() != nil }
        let visibleTexts = traceTexts(in: host)
        report.check("Relaunched History exposes the retry without any old prompt or full session ID",
                     relaunched.totalCount == 0 && visibleAfterLaunch
                         && !visibleTexts.contains { text in text.contains(privatePrompt) || ids.contains(where: text.contains) })
        report.check("Relaunched History loads all three pending requests",
                     Set(relaunched.pendingTrashSessionIDs) == Set(ids))

        // Change two of the pending requests while the control is already mounted.
        try fm.moveItem(at: state.appendingPathComponent(files[0].lastPathComponent), to: files[0])
        report.check("Finder-style Put Back has yet to reindex the restored session", try index.session(ids[0]) == nil)
        let reusedSidecar = files[1].deletingPathExtension()
        try fm.moveItem(at: reusedSidecar, to: state.appendingPathComponent("original-sidecar"))
        try fm.createDirectory(at: reusedSidecar, withIntermediateDirectories: false)
        let replacement = reusedSidecar.appendingPathComponent("replacement-fixture.txt")
        let replacementText = "Replacement sidecar fixture"
        try replacementText.write(to: replacement, atomically: true, encoding: .utf8)

        let matchingSidecar = files[2].deletingPathExtension()
        let marker = "pending-trash-fixture.txt"
        let markerText = "Pending sidecar fixture \(ids[2])"
        try markerText.write(to: matchingSidecar.appendingPathComponent(marker), atomically: true, encoding: .utf8)
        let trash = try fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: matchingSidecar, create: true)
        let trashedSidecar = trash.appendingPathComponent(matchingSidecar.lastPathComponent, isDirectory: true)
        let trashedMarker = trashedSidecar.appendingPathComponent(marker)
        defer {
            if (try? String(contentsOf: trashedMarker, encoding: .utf8)) == markerText {
                do {
                    try fm.removeItem(at: trashedSidecar)
                    report.check("the retry fixture leaves no sidecar in the Trash", !fm.fileExists(atPath: trashedSidecar.path))
                } catch {
                    report.check("the retry fixture leaves no sidecar in the Trash", false, String(describing: error))
                }
            }
        }

        guard let button = retryButton(), button.accessibilityPerformPress?() == true else {
            report.check("activate the mounted History Retry Trash button through accessibility", false)
            return
        }
        let cleared = await waitFor(2) { retryButton() == nil }
        await history.drain()
        await relaunched.drain()
        let pendingCount = try index.pendingTrashSessionIDs().count
        let moved = !fm.fileExists(atPath: matchingSidecar.path)
            && (try? String(contentsOf: trashedMarker, encoding: .utf8)) == markerText
        report.check("Activating History Retry Trash moves the matching sidecar to the Trash", moved)
        report.check("Activating History Retry Trash clears the queue and removes the button",
                     cleared && pendingCount == 0, "cleared=\(cleared) pending=\(pendingCount)")
        let restored = fm.fileExists(atPath: files[0].path)
            && fm.fileExists(atPath: files[0].deletingPathExtension().path)
        let keptReplacement = (try? String(contentsOf: replacement, encoding: .utf8)) == replacementText
        report.check("Activating History Retry Trash preserves restored and replacement files",
                     restored && keptReplacement, "restored=\(restored) keptReplacement=\(keptReplacement)")
    } catch {
        report.check("pending Trash test fixture completes", false, String(describing: error))
    }
}

@MainActor
private func checkPartialDigestRefresh(
    _ report: Report, history: HistoryModel, file: URL, changedID: String, rejectedID: String,
    events: () -> [DigestInvalidation], write: (String, String, Bool) throws -> URL
) async throws {
    func sql(_ statement: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [history.databaseURL.path, statement]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
    await history.drain()
    try sql("""
        CREATE TRIGGER digest_fixture_reject BEFORE INSERT ON sessions
        WHEN NEW.id = '\(rejectedID)' BEGIN SELECT RAISE(ABORT, 'fixture rejects later refresh batch'); END;
        """)
    defer { try? sql("DROP TRIGGER digest_fixture_reject") }
    let prior = events().filter { $0.sessionID == changedID }.count
    _ = try write(changedID, "Changed reply in the same file with sufficient bytes for the append candidate", false)
    _ = try write(rejectedID, "New transcript belongs to the later rejected batch", true)
    await history.refresh()
    let committed = events().filter { $0.sessionID == changedID }
    let matchesFile = committed.last?.path.map(canonicalDigestCwd) == canonicalDigestCwd(file.path)
    report.check("refresh reports the later transaction failure and delivers the earlier committed invalidation",
                 history.lastError?.contains("fixture rejects later refresh batch") == true
                     && committed.count == prior + 1 && matchesFile,
                 "error=\(history.lastError ?? "nil") count=\(committed.count) prior=\(prior) path=\(committed.last?.path ?? "nil") expected=\(file.path)")
    await history.refresh()
    report.check("a committed invalidation is delivered exactly once across refresh retries",
                 events().filter { $0.sessionID == changedID }.count == prior + 1)
}
