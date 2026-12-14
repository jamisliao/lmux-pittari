import Foundation
import SQLite3
import Testing
@testable import LmuxSessions

@Suite struct SessionSourceIntegrityTests {
    @Test(arguments: [false, true])
    func refreshDetectsAnEarlierRewriteWithAnUnchangedTail(append: Bool) throws {
        let env = try Env()
        let digest = WorkspaceDigestTests()
        var fixture = digest.fixture(count: 8)
        let path = try env.write(fixture)
        let originalMtime = Date(timeIntervalSince1970: 1_790_000_000)
        let fm = FileManager.default
        try fm.setAttributes([.modificationDate: originalMtime], ofItemAtPath: path.path)
        let originalAttributes = try fm.attributesOfItem(atPath: path.path)
        let index = try env.index(archiving: false)
        try index.refresh()
        let previousSource = try #require(index.scan().first)
        let first = try #require(index.pendingDigestBatches(now: digest.now).first)
        #expect(try index.saveDigestChunk(batch: first, summary: "Summary of the old prompt", now: digest.now))
        let pending = try #require(index.pendingDigestBatches(now: digest.now).first)
        let overview = try #require(index.pendingWorkspaceOverviews(now: digest.now).first)
        #expect(try digest.saveOverview(index, for: overview))
        let original = fixture.data
        #expect(original.count - fixture.lines[0].utf8.count > 4096)

        fixture.lines[0] = fixture.lines[0].replacingOccurrences(of: "Prompt 1", with: "Edited 1")
        if append {
            fixture.prompt("A new turn")
            fixture.reply("A new reply")
        }
        #expect(fixture.data.prefix(original.count).suffix(4096) == original.suffix(4096))
        let file = try FileHandle(forWritingTo: path)
        try file.write(contentsOf: fixture.data)
        try file.close()
        try fm.setAttributes([.modificationDate: originalMtime], ofItemAtPath: path.path)
        let updatedAttributes = try fm.attributesOfItem(atPath: path.path)
        #expect(originalAttributes[.systemFileNumber] as? NSNumber == updatedAttributes[.systemFileNumber] as? NSNumber)
        #expect(originalAttributes[.modificationDate] as? Date == updatedAttributes[.modificationDate] as? Date)
        if !append { #expect(originalAttributes[.size] as? NSNumber == updatedAttributes[.size] as? NSNumber) }
        #expect(!previousSource.stillMatchesSource())

        let helper = try env.index(archiving: false)
        #expect(try helper.refresh().reindexed == 1)
        #expect(try helper.refresh().unchanged == 1)
        #expect(try index.search("Prompt 1").isEmpty)
        #expect(try index.search("Edited 1").map(\.turnIndex) == [1])
        #expect(try index.session(sid1)?.turnCount == (append ? 9 : 8))
        #expect(!(try index.saveDigestChunk(batch: pending, summary: "Stale input", now: digest.now)))
        let current = try index.recentWorkspaceDigest(cwd: digest.cwd, now: digest.now)
        #expect(current.chunks.isEmpty)
        #expect(current.overview == nil)
    }

    @Test func legacyMetadataWriteRequiresAFullSourceVerification() throws {
        let env = try Env()
        _ = try env.write(WorkspaceDigestTests().fixture())
        let index = try env.index(archiving: false)
        #expect(try index.refresh().reindexed == 1)
        #expect(try index.refresh().unchanged == 1)

        let legacy = try SQLiteDB(path: index.databaseURL.path)
        // A legacy writer can update the indexing metadata without recording a source signature.
        try legacy.run("UPDATE sessions SET file_size=file_size, file_mtime=file_mtime WHERE id=?", [sid1])
        #expect(try index.refresh().reindexed == 1)
        #expect(try index.refresh().unchanged == 1)
    }

    @Test func comparingOneTurnDoesNotScanEarlierOrUnrelatedTurns() throws {
        let env = try Env()
        let legacy = try env.index(archiving: false)
        try legacy.db.exec("""
            DROP INDEX digest_turn_source_session;
            CREATE INDEX digest_turn_source_session ON turns_fts_content(c2);
            """)
        try legacy.db.transaction {
            for id in [sid1, sid2] {
                try legacy.db.run("""
                    WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<6000)
                    INSERT INTO turns_fts(prompt,session_id,turn,turn_uuid)
                    SELECT 'Earlier prompt',?,i,'previous' FROM n
                    """, [id])
            }
            try legacy.db.run("INSERT INTO turns_fts(prompt,session_id,turn,turn_uuid) VALUES(?,?,?,?)",
                              ["Removed prompt", sid2, 6001, "removed"])
        }
        let index = try env.index(archiving: false)
        let calls = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        calls.initialize(to: 0)
        sqlite3_progress_handler(index.db.handle, 100, { state in
            guard let state else { return 1 }
            let count = state.assumingMemoryBound(to: Int.self)
            count.pointee += 1
            return count.pointee > 20 ? 1 : 0
        }, calls)
        defer {
            sqlite3_progress_handler(index.db.handle, 0, nil, nil)
            calls.deinitialize(count: 1)
            calls.deallocate()
        }
        #expect(try index.firstChangedDigestTurn(sessionID: sid2, in: [], startingAt: 6001) == 6001)
        try index.deleteIndexedTurns(sessionID: sid2, fromTurn: 6001)
        #expect(try index.firstChangedDigestTurn(sessionID: sid2, in: [], startingAt: 6001) == nil)
    }
}
