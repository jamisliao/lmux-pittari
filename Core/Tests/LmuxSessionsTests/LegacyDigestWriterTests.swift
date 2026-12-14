import Foundation
import Testing
@testable import LmuxSessions

extension WorkspaceDigestTests {
    @Test func coldDigestReadHidesContentWhenTrashMovedSourceBeforeCommit() throws {
        let env = try Env()
        let source = fixture()
        let index = try indexed(env, source, fixture(sid2))
        let batches = try index.pendingDigestBatches(limit: 2, now: now)
        try #require(batches.count == 2)
        for batch in batches {
            try #require(try index.saveDigestChunk(batch: batch, summary: batch.sessionID, now: now))
        }
        try #require(try saveOverview(index, for: index.recentWorkspaceDigest(cwd: cwd, now: now)))
        let warm = try index.recentWorkspaceDigest(cwd: cwd, now: now)
        #expect(warm.hasCurrentSources)

        // Simulate an interrupted Trash between moving the transcript and committing its deletion.
        try FileManager.default.moveItem(at: env.url(source), to: env.root.appendingPathComponent("moved-transcript"))
        let restarted = try env.index(archiving: false)
        let beforeRefresh = try restarted.recentWorkspaceDigest(cwd: cwd, now: now)
        #expect(try restarted.session(sid1)?.isMissing == false)
        #expect(!warm.hasCurrentSources)
        #expect(beforeRefresh.chunks.map(\.sessionID) == [sid2])
        #expect(beforeRefresh.overview == nil)
        #expect(beforeRefresh.hasUnverifiedSources)
    }

    @Test func independentDigestReadRejectsRewrittenSourceBeforeHistoryReindexesIt() throws {
        let env = try Env()
        let source = fixture()
        let sourceURL = try env.write(source)
        let stamp = timespec(tv_sec: 1_700_000_000, tv_nsec: 123_456_789)
        try #require(utimensat(AT_FDCWD, sourceURL.path, [stamp, stamp], 0) == 0)
        let index = try indexed(env, fixture(sid2))
        let batches = try index.pendingDigestBatches(limit: 2, now: now)
        try #require(batches.count == 2)
        for batch in batches {
            try #require(try index.saveDigestChunk(batch: batch, summary: batch.sessionID, now: now))
        }
        try #require(try saveOverview(index, for: index.recentWorkspaceDigest(cwd: cwd, now: now)))
        let fm = FileManager.default
        let before = try fm.attributesOfItem(atPath: sourceURL.path)
        let originalMtime = try #require(before[.modificationDate] as? Date)
        let replacement = Data(String(decoding: source.data, as: UTF8.self)
            .replacingOccurrences(of: "Prompt 1", with: "Edited 1").utf8)
        try #require(replacement.count == source.data.count)
        let file = try FileHandle(forWritingTo: sourceURL)
        try file.write(contentsOf: replacement)
        try file.close()
        try #require(utimensat(AT_FDCWD, sourceURL.path, [stamp, stamp], 0) == 0)
        let after = try fm.attributesOfItem(atPath: sourceURL.path)
        try #require(after[.systemFileNumber] as? NSNumber == before[.systemFileNumber] as? NSNumber)
        try #require(after[.modificationDate] as? Date == originalMtime)

        let beforeRefresh = try #require(try SessionIndex.recentWorkspaceDigest(databaseURL: index.databaseURL,
            canonicalCwd: canonicalDigestCwd(cwd), now: now))
        #expect(beforeRefresh.chunks.map(\.sessionID) == [sid2])
        #expect(beforeRefresh.overview == nil)
    }

    @Test func legacyWorkspaceChangeDoesNotKeepAnUnrelatedPinnedKey() throws {
        let env = try Env()
        let firstCwd = env.root.appendingPathComponent("first-workspace")
        let currentCwd = env.root.appendingPathComponent("current-workspace")
        let fm = FileManager.default
        try fm.createDirectory(at: firstCwd, withIntermediateDirectories: true)
        try fm.createDirectory(at: currentCwd, withIntermediateDirectories: true)
        let original = fixture(cwd: firstCwd.path)
        let index = try indexed(env, original)
        let originalBatch = try #require(try index.pendingDigestBatches(now: now).first)
        try #require(try index.saveDigestChunk(batch: originalBatch, summary: "Old workspace", now: now))

        let replacement = fixture(cwd: currentCwd.path)
        try replacement.data.write(to: env.url(original), options: .atomic)
        let legacy = try SQLiteDB(path: index.databaseURL.path)
        try legacy.run("UPDATE sessions SET cwd=? WHERE id=?", [currentCwd.path, sid1])
        try index.refresh()

        let current = try #require(try index.pendingDigestBatches(now: now).first)
        #expect(current.cwd == canonicalDigestCwd(currentCwd.path))
        #expect(try index.recentWorkspaceDigest(cwd: firstCwd.path, now: now).chunks.isEmpty)
        #expect(try !index.saveDigestChunk(batch: originalBatch, summary: "Stale workspace", now: now))
    }

    @Test(arguments: ["hide", "purge", "delete", "missing", "rewrite"])
    func legacyWriterInvalidatesStoredAndInFlightDigests(_ mutation: String) throws {
        let env = try Env()
        let source = fixture(count: 8)
        let index = try indexed(env, source, fixture(sid2, cwd: "/tmp/other-digest-project"))
        let batches = try index.pendingDigestBatches(limit: 10, now: now)
        let first = try #require(batches.first { $0.sessionID == sid1 })
        let other = try #require(batches.first { $0.sessionID == sid2 })
        try #require(try index.saveDigestChunk(batch: first, summary: "Old summary", now: now))
        try #require(try index.saveDigestChunk(batch: other, summary: "Unrelated summary", now: now))
        let pending = try index.pendingDigestBatches(limit: 10, now: now)
        let outstanding = try #require(pending.first { $0.sessionID == sid1 })
        let overview = try index.recentWorkspaceDigest(cwd: cwd, now: now)
        try #require(try saveOverview(index, for: overview))
        let cursor = try index.latestDigestInvalidationID()
        let legacy = try SQLiteDB(path: index.databaseURL.path)
        try legacy.transaction {
            switch mutation {
            case "hide":
                try legacy.run("UPDATE sessions SET hidden=1 WHERE id=?", [sid1])
            case "purge":
                try legacy.run("DELETE FROM turns_fts WHERE session_id=?", [sid1])
                try legacy.run("UPDATE sessions SET file_size=-1,indexed_bytes=0 WHERE id=?", [sid1])
            case "delete":
                try legacy.run("DELETE FROM turns_fts WHERE session_id=?", [sid1])
                try legacy.run("DELETE FROM sessions WHERE id=?", [sid1])
            case "missing":
                try legacy.run("UPDATE sessions SET missing=1 WHERE id=?", [sid1])
            default:
                try legacy.run("UPDATE turns_fts SET prompt=? WHERE session_id=? AND turn=1", ["New prompt", sid1])
                try legacy.run("UPDATE sessions SET indexed_bytes=indexed_bytes,turn_count=turn_count WHERE id=?", [sid1])
            }
        }

        let current = try index.recentWorkspaceDigest(cwd: cwd, now: now)
        #expect(current.chunks.isEmpty)
        #expect(current.overview == nil)
        #expect(try !index.saveDigestChunk(batch: outstanding, summary: "Stale inference", now: now))
        #expect(try !saveOverview(index, for: overview))
        #expect(try index.recentWorkspaceDigest(cwd: other.cwd, now: now).chunks.map(\.summary) == ["Unrelated summary"])
        let event = try #require(index.digestInvalidations(after: cursor).last)
        #expect(event.sessionID == sid1)
        #expect(event.cwds == [canonicalDigestCwd(cwd)])
        if mutation == "delete" {
            #expect(try !index.canReadAskTranscript(sessionID: sid1, path: env.url(source).path))
        }
    }
}
