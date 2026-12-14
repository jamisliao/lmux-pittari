import Foundation
import SQLite3
import Testing
@testable import LmuxSessions

@Suite struct WorkspaceDigestTests {
    let now = ISO8601DateFormatter().date(from: "2026-10-01T10:01:31Z")!
    let cwd = "/tmp/digest-project"

    func fixture(_ id: String = sid1, cwd: String? = nil, count: Int = 4, clock: Int = 0) -> Fixture {
        var f = Fixture(id, cwd: cwd ?? self.cwd)
        f.clock = clock
        for n in 1...count {
            f.prompt("Prompt \(n)")
            f.reply("Reply \(n)")
        }
        return f
    }

    func indexed(_ env: Env, _ fixtures: Fixture...) throws -> SessionIndex {
        for f in fixtures { try env.write(f) }
        let index = try env.index(archiving: false)
        try index.refresh()
        return index
    }

    func saveOverview(_ index: SessionIndex, for input: WorkspaceDigestSnapshot, now: Date? = nil) throws -> Bool {
        let earliest = try #require(input.chunks.first?.endTimestamp)
        let latest = try #require(input.chunks.last?.endTimestamp)
        return try index.saveWorkspaceOverview(cwd: input.cwd, overview: "Current project overview.",
                                               sourceRevision: input.sourceRevision, earliestInputEnd: earliest,
                                               latestInputEnd: latest, now: now ?? self.now)
    }

    @Test func canonicalizesSymlinksAndMigratesAnExistingIndex() throws {
        #expect(canonicalDigestCwd("/tmp/digest-project///") == canonicalDigestCwd("/private/tmp/digest-project"))
        #expect(canonicalDigestCwd("/") == "/")
        #expect(canonicalDigestCwd("relative/project").isEmpty)
        let env = try Env()
        let path = env.root.appendingPathComponent("sessions.db")
        let legacy = try SQLiteDB(path: path.path)
        try legacy.exec(SessionIndex.schema.components(separatedBy: "CREATE TABLE IF NOT EXISTS session_digest_chunks")[0])
        try legacy.run("INSERT INTO sessions(id, project_dir, path) VALUES(?,?,?)", [sid1, "legacy", "/tmp/legacy.jsonl"])
        let index = try SessionIndex(databaseURL: path, projectsRoot: env.projects, archiveDirectory: nil)
        #expect(try index.session(sid1)?.projectDirectory == "legacy")
        for table in ["session_digest_chunks", "workspace_digest_cache"] {
            let query = try legacy.prepare("SELECT name FROM sqlite_master WHERE type='table' AND name=?")
            try query.bind([table])
            #expect(try query.step())
        }
    }

    @Test(arguments: [false, true])
    func pendingBatchesKeepTheWorkspaceFromIndexingAcrossAReopen(rewrite: Bool) throws {
        let env = try Env()
        let workspace = env.root.appendingPathComponent("workspace")
        let other = env.root.appendingPathComponent("other")
        let alias = env.root.appendingPathComponent("alias")
        let fm = FileManager.default
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: workspace)
        var transcript = fixture(cwd: alias.path)
        let index = try indexed(env, transcript)
        let key = canonicalDigestCwd(workspace.path)
        #expect(try index.pendingDigestBatches(now: now).first?.cwd == key)

        try fm.removeItem(at: alias)
        try fm.createSymbolicLink(at: alias, withDestinationURL: other)
        let reopened = try env.index(archiving: false)
        #expect(try reopened.pendingDigestBatches(now: now).isEmpty)

        let count = transcript.lines.count
        transcript.prompt("Later prompt")
        transcript.reply("Later reply")
        if rewrite {
            transcript.lines[0] = transcript.lines[0].replacingOccurrences(of: "Prompt 1", with: "Revised turn")
            try env.write(transcript)
        } else {
            try env.append(transcript.lines.dropFirst(count).joined(separator: "\n") + "\n", to: transcript)
        }
        let refresh = try reopened.refresh()
        #expect(rewrite ? refresh.reindexed == 1 : refresh.appended == 1)
        #expect(try reopened.pendingDigestBatches(now: now).isEmpty)
    }

    @Test func migrationRetainsWorkspaceKeysRecordedByLegacyChunks() throws {
        let env = try Env()
        let workspace = env.root.appendingPathComponent("workspace")
        let alias = env.root.appendingPathComponent("alias")
        let fm = FileManager.default
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: workspace)
        let key = canonicalDigestCwd(workspace.path)
        let db = try SQLiteDB(path: env.root.appendingPathComponent("legacy.db").path)
        try db.exec(SessionIndex.schema.replacingOccurrences(of: "  digest_cwd TEXT,\n", with: ""))
        for id in [sid1, sid2] {
            try db.run("""
                INSERT INTO sessions(id,project_dir,path,cwd,turn_count,updated) VALUES(?,?,?,?,?,?)
                """, [id, "legacy", "/tmp/\(id).jsonl", alias.path, 5, now.timeIntervalSince1970])
            for turn in 1...5 {
                try db.run("""
                    INSERT INTO turns_fts(prompt,reply,session_id,turn,ts) VALUES(?,?,?,?,?)
                    """, ["Earlier prompt", "Earlier reply", id, turn, "2026-10-01T10:00:10Z"])
            }
        }
        try db.run("""
            INSERT INTO session_digest_chunks(session_id,cwd,start_turn,end_turn,start_ts,end_ts,summary,created_at)
            VALUES(?,?,1,1,?,?,?,?)
            """, [sid1, key, now.timeIntervalSince1970 - 90, now.timeIntervalSince1970 - 90, "Earlier chunk",
                   now.timeIntervalSince1970 - 80])

        let index = try SessionIndex(databaseURL: env.root.appendingPathComponent("legacy.db"),
                                     projectsRoot: env.projects, archiveDirectory: nil)
        let batches = try index.pendingDigestBatches(limit: 10, now: now)
        #expect(batches.map(\.sessionID) == [sid1])
        #expect(batches.first?.cwd == key)
        #expect(try index.session(sid2)?.cwd == alias.path)
    }

    @Test func chunkSaveRejectsAWorkspaceChangedDuringInference() throws {
        let env = try Env()
        let workspace = env.root.appendingPathComponent("workspace")
        let other = env.root.appendingPathComponent("other")
        let fm = FileManager.default
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        let index = try indexed(env, fixture(cwd: workspace.path))
        let batch = try #require(index.pendingDigestBatches(now: now).first)

        try fm.moveItem(at: workspace, to: env.root.appendingPathComponent("previous"))
        try fm.createSymbolicLink(at: workspace, withDestinationURL: other)
        #expect(!(try index.saveDigestChunk(batch: batch, summary: "Original workspace", now: now)))
        #expect(try index.recentWorkspaceDigest(cwd: other.path, now: now).chunks.isEmpty)
    }

    @Test func overviewSaveKeepsRevisionsScopedToTheCapturedKey() throws {
        let env = try Env()
        let workspace = env.root.appendingPathComponent("workspace")
        let other = env.root.appendingPathComponent("other")
        let fm = FileManager.default
        try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        let index = try indexed(env, fixture(cwd: workspace.path), fixture(sid2, cwd: other.path))
        for batch in try index.pendingDigestBatches(limit: 2, now: now) {
            #expect(try index.saveDigestChunk(batch: batch, summary: batch.sessionID, now: now))
        }
        let key = canonicalDigestCwd(workspace.path)
        let input = try #require(index.pendingWorkspaceOverviews(limit: 2, now: now).first { $0.cwd == key })
        let originalWorkKey = input.overviewWorkKey

        try fm.moveItem(at: workspace, to: env.root.appendingPathComponent("previous"))
        try fm.createSymbolicLink(at: workspace, withDestinationURL: other)
        #expect(input.overviewWorkKey == originalWorkKey)
        #expect(!(try saveOverview(index, for: input)))
        #expect(try index.recentWorkspaceDigest(cwd: other.path, now: now).overview == nil)
        #expect(try index.pendingWorkspaceOverviews(now: now).first?.cwd == canonicalDigestCwd(other.path))
    }

    // @feature: ask-context-ai-digest.feature
    // @scenario: 背景增量整理新對話回合並更新工作區脈絡總結
    @Test func offersFullAndIdleBatchesBeforeLimitingAndSkipsStoredRanges() throws {
        let env = try Env()
        let full = fixture(count: 6)
        let idle = fixture(sid2, count: 2)
        let hidden = fixture(UUID().uuidString.lowercased())
        let index = try indexed(env, full, idle, hidden)
        try index.setHidden(hidden.sessionId)
        try index.db.run("UPDATE turns_fts SET ts=NULL WHERE session_id=? AND turn=1", [idle.sessionId])
        let activeTime = now.addingTimeInterval(-60)
        let active = try #require(index.pendingDigestBatches(now: activeTime).first)
        #expect(active.sessionID == full.sessionId)
        #expect(active.turns.map(\.turn) == [1, 2, 3, 4])
        #expect(active.turns.first?.prompt == "Prompt 1")
        #expect(active.turns.first?.reply == "Reply 1")
        #expect(active.startTimestamp == active.turns.first?.timestamp)
        let next = try #require(index.pendingDigestBatches(excluding: [active.key], now: now).first)
        #expect(next.sessionID == idle.sessionId)
        #expect(next.turns.count == 2)
        #expect(next.startTimestamp == (try index.session(idle.sessionId)?.updatedAt))
        #expect(try index.saveDigestChunk(batch: active, summary: "Full chunk", now: now))
        #expect(try index.saveDigestChunk(batch: next, summary: "Idle chunk", now: now))
        #expect(!(try index.saveDigestChunk(batch: active, summary: "Duplicate chunk", now: now)))
        let tail = try #require(index.pendingDigestBatches(now: now).first)
        #expect(tail.turns.map(\.turn) == [5, 6])
    }

    @Test func skipsInvalidWorkspacesAndExpiredTurnsBeforeLimiting() throws {
        let env = try Env()
        let old = fixture()
        let valid = fixture(sid2, clock: 30)
        let invalid = fixture(UUID().uuidString.lowercased(), cwd: "relative/workspace")
        let index = try indexed(env, old, valid, invalid)
        let late = now.addingTimeInterval(10_730)
        let batch = try #require(index.pendingDigestBatches(now: late).first)
        #expect(batch.sessionID == valid.sessionId)
        #expect(batch.cwd == canonicalDigestCwd(cwd))
        #expect(try index.pendingDigestBatches(excluding: [batch.key], now: late).isEmpty)
        #expect(!(try index.saveDigestChunk(batch: batch, summary: "Expired chunk", now: late.addingTimeInterval(120))))
    }

    @Test func pendingDigestScansRecentTurnsWithoutReadingTheHistoricalCorpus() throws {
        let env = try Env()
        do {
            let legacy = try indexed(env, fixture(sid2))
            try legacy.db.exec("DROP TABLE IF EXISTS digest_turn_lookup")
            try legacy.db.run("INSERT INTO sessions(id,project_dir,path,cwd,updated) VALUES(?,?,?,?,?)",
                              [sid1, "old", "/tmp/old.jsonl", cwd, 946684800.0])
            try legacy.db.run("""
                WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<6000)
                INSERT INTO turns_fts(prompt,reply,session_id,turn,ts)
                SELECT 'Older prompt','Older reply',?,i,CASE WHEN i%2=0 THEN '2000-01-01T00:00:00Z' END FROM n
                """, [sid1])
        }
        let index = try env.index(archiving: false)
        // Ignore migration work and bound the cost of a single normal scheduling pass.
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
        let batches = try index.pendingDigestBatches(now: now)
        #expect(batches.map(\.sessionID) == [sid2])
        #expect(batches.first?.turns.map(\.prompt) == ["Prompt 1", "Prompt 2", "Prompt 3", "Prompt 4"])
    }

    @Test func digestProjectionPicksUpTurnsFromALegacyConnection() throws {
        let env = try Env()
        let index = try indexed(env, fixture())
        let legacy = try SQLiteDB(path: index.databaseURL.path)
        try legacy.transaction {
            // A pre-projection writer can purge a transcript and reuse its FTS row IDs.
            try legacy.run("DELETE FROM turns_fts WHERE session_id=?", [sid1])
            try legacy.run("UPDATE sessions SET file_size=-1,indexed_bytes=0 WHERE id=?", [sid1])
            try legacy.run("INSERT INTO sessions(id,project_dir,path,cwd,turn_count,updated) VALUES(?,?,?,?,?,?)",
                           [sid2, "legacy", "/tmp/legacy.jsonl", cwd, 4, now.timeIntervalSince1970])
            for turn in 1...4 {
                try legacy.run("INSERT INTO turns_fts(prompt,reply,session_id,turn,ts) VALUES(?,?,?,?,?)",
                               ["Legacy prompt \(turn)", "Reply", sid2, turn, "2026-10-01T10:00:10Z"])
            }
        }
        let batches = try index.pendingDigestBatches(now: now)
        #expect(batches.map(\.sessionID) == [sid2])
        #expect(batches.first?.turns.map(\.prompt) == (1...4).map { "Legacy prompt \($0)" })

        try legacy.transaction {
            for turn in 5...8 {
                try legacy.run("INSERT INTO turns_fts(prompt,reply,session_id,turn,ts) VALUES(?,?,?,?,?)",
                               ["Appended prompt \(turn)", "Reply", sid2, turn, "2026-10-01T10:01:00Z"])
            }
            try legacy.run("UPDATE sessions SET indexed_bytes=128,turn_count=8 WHERE id=?", [sid2])
        }
        // A pre-signature writer cannot prove it only appended. Re-offer the
        // existing turns at a new generation, alongside the newly indexed tail.
        let appended = try index.pendingDigestBatches(limit: 2, excluding: Set(batches.map(\.key)), now: now)
        #expect(appended.count == 2)
        #expect(appended.first?.key != batches.first?.key)
        #expect(appended.last?.turns.map(\.prompt) == (5...8).map { "Appended prompt \($0)" })
    }

    @Test func pendingDigestRepairsOnlyTheSourcesChangedByALegacyWriter() throws {
        let env = try Env()
        let original = try indexed(env, fixture(sid2))
        let legacy = try SQLiteDB(path: original.databaseURL.path)
        try legacy.transaction {
            try legacy.run("INSERT INTO sessions(id,project_dir,path,cwd,updated) VALUES(?,?,?,?,?)",
                           [sid1, "old", "/tmp/old.jsonl", cwd, 946684800.0])
            try legacy.run("""
                WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<6000)
                INSERT INTO turns_fts(prompt,reply,session_id,turn,ts)
                SELECT 'Older prompt','Older reply',?,i,CASE WHEN i%2=0 THEN '2000-01-01T00:00:00Z' END FROM n
                """, [sid1])
        }
        let covered = try #require(original.pendingDigestBatches(now: now).first)
        #expect(covered.sessionID == sid2)
        #expect(!(try original.digestTurnProjectionNeedsRepair(for: sid1)))

        // Recreate the prior schema, with an existing projection and one pending source repair.
        try legacy.exec("DROP INDEX IF EXISTS digest_turn_source_session")
        try legacy.transaction {
            for turn in 5...8 {
                try legacy.run("INSERT INTO turns_fts(prompt,reply,session_id,turn,ts) VALUES(?,?,?,?,?)",
                               ["Appended prompt \(turn)", "Reply", sid2, turn,
                                turn == 5 ? nil : "2026-10-01T10:01:00Z"])
            }
            try legacy.run("UPDATE sessions SET indexed_bytes=128,turn_count=8,updated=? WHERE id=?",
                           [now.timeIntervalSince1970, sid2])
        }
        let index = try env.index(archiving: false)
        #expect(try index.digestTurnProjectionNeedsRepair(for: sid2))
        do {
            let historical = try index.db.prepare("SELECT COUNT(*) FROM digest_turn_lookup WHERE session_id=?")
            try historical.bind([sid1])
            let foundHistorical = try historical.step()
            try #require(foundHistorical)
            #expect(historical.int(0) == 6_000)
        }

        // Count in blocks of 100 SQLite VM instructions, including the repair and candidate read.
        var calls = 0
        let batches = try withUnsafeMutablePointer(to: &calls) { counter in
            sqlite3_progress_handler(index.db.handle, 100, { state in
                state?.assumingMemoryBound(to: Int.self).pointee += 1
                return 0
            }, counter)
            defer { sqlite3_progress_handler(index.db.handle, 0, nil, nil) }
            return try index.pendingDigestBatches(limit: 2, excluding: [covered.key], now: now)
        }
        #expect(calls <= 20)
        #expect(batches.map(\.sessionID) == [sid2, sid2])
        #expect(batches.last?.turns.map(\.prompt) == (5...8).map { "Appended prompt \($0)" })
        #expect(batches.last?.turns.first?.timestamp == nil)
        #expect(batches.last?.startTimestamp == now)
        #expect(!(try index.digestTurnProjectionNeedsRepair(for: sid2)))
    }

    @Test(arguments: [true, false])
    func refreshCanReuseFTSRowIDsAfterALegacyWriterRemovesTurns(purged: Bool) throws {
        let env = try Env()
        let removed = fixture()
        let index = try indexed(env, removed)
        let legacy = try SQLiteDB(path: index.databaseURL.path)
        try legacy.transaction {
            try legacy.run("DELETE FROM turns_fts WHERE session_id=?", [sid1])
            if purged {
                try legacy.run("UPDATE sessions SET file_size=-1,indexed_bytes=0 WHERE id=?", [sid1])
            } else {
                try legacy.run("UPDATE sessions SET turn_count=0 WHERE id=?", [sid1])
            }
        }
        try FileManager.default.removeItem(at: env.url(removed))
        try env.write(fixture(sid2))
        try index.refresh()
        let batches = try index.pendingDigestBatches(now: now)
        #expect(batches.map(\.sessionID) == [sid2])
    }

    // @feature: ask-context-ai-digest.feature
    // @scenario: 同一 workspace 執行清除重開新對話後仍保留近期脈絡時間軸
    @Test func combinesAcrossSessionsAndExpiresTheOverviewWithItsOldestInput() throws {
        let env = try Env()
        let old = fixture()
        let new = fixture(sid2, cwd: "/private/tmp/digest-project/", clock: 30)
        let other = fixture(UUID().uuidString.lowercased(), cwd: "/tmp/digest-other")
        let index = try indexed(env, old, new, other)
        for batch in try index.pendingDigestBatches(limit: 8, now: now) {
            #expect(try index.saveDigestChunk(batch: batch, summary: "For \(batch.sessionID)", now: now))
        }
        let input = try #require(index.pendingWorkspaceOverviews(limit: 8, now: now).first { $0.cwd == canonicalDigestCwd(cwd) })
        #expect(input.chunks.map(\.sessionID) == [old.sessionId, new.sessionId])
        #expect(try saveOverview(index, for: input))
        let expiry = try #require(input.chunks.first?.endTimestamp).addingTimeInterval(10_800)
        let fresh = try index.recentWorkspaceDigest(cwd: cwd, now: expiry.addingTimeInterval(-0.1))
        #expect(fresh.overview == "Current project overview.")
        #expect(fresh.nextExpiry == expiry)
        let expired = try index.recentWorkspaceDigest(cwd: cwd, now: expiry)
        #expect(expired.overview == nil)
        #expect(expired.chunks.map(\.sessionID) == [new.sessionId])
        #expect(!(try saveOverview(index, for: input, now: expiry)))
    }

    // @feature: ask-context-ai-digest.feature
    // @scenario: 隱藏、遺忘或刪除對話紀錄時同步清除對應的脈絡小塊與快取
    @Test(arguments: ["purge", "hide", "trash", "rewrite"])
    func rejectsCapturedWorkAcrossConnectionsAfterSourceMutation(_ mutation: String) throws {
        let env = try Env()
        var f = fixture(count: 8)
        let index = try indexed(env, f)
        let first = try #require(index.pendingDigestBatches(now: now).first)
        #expect(try index.saveDigestChunk(batch: first, summary: "Old branch chunk", now: now))
        let outstanding = try #require(index.pendingDigestBatches(now: now).first)
        let overview = try #require(index.pendingWorkspaceOverviews(now: now).first)
        #expect(try saveOverview(index, for: overview))
        let worker = try env.index(archiving: false)
        switch mutation {
        case "purge":
            try worker.purgeCopies(f.sessionId)
            #expect(try worker.session(f.sessionId) != nil)
            #expect(!(try worker.canReadAskTranscript(sessionID: f.sessionId, path: env.url(f).path)))
        case "hide":
            try worker.setHidden(f.sessionId)
            #expect(!(try worker.canReadAskTranscript(sessionID: f.sessionId, path: env.url(f).path)))
            try worker.setHidden(f.sessionId, false)
        case "trash":
            // Missing files are also valid Trash inputs, with a stale transcript identity.
            try FileManager.default.removeItem(at: env.url(f))
            try worker.moveToTrash(f.sessionId)
            #expect(!(try worker.canReadAskTranscript(sessionID: f.sessionId, path: env.url(f).path)))
            #expect(try worker.canReadAskTranscript(sessionID: f.sessionId, path: "/tmp/unindexed.jsonl"))
        default:
            f.lines[0] = f.lines[0].replacingOccurrences(of: "Prompt 1", with: "Rewritten")
            let path = try env.write(f)
            try bumpMtime(path)
            try worker.refresh()
        }
        let reopened = try env.index(archiving: false)
        #expect(!(try reopened.saveDigestChunk(batch: outstanding, summary: "Stale finished chunk", now: now)))
        #expect(!(try index.saveDigestChunk(batch: first, summary: "Stale first chunk", now: now)))
        #expect(!(try reopened.saveOverviewForTest(overview, now: now)))
        let snapshot = try index.recentWorkspaceDigest(cwd: cwd, now: now)
        #expect(snapshot.chunks.isEmpty && snapshot.overview == nil)
        let events = try reopened.digestInvalidations(after: 0)
        let event = try #require(events.last)
        #expect(event.sessionID == f.sessionId)
        #expect(event.path.map(canonicalDigestCwd) == canonicalDigestCwd(env.url(f).path))
        #expect(event.cwds.contains(canonicalDigestCwd(cwd)))
        #expect(try reopened.digestInvalidations(after: event.id).isEmpty)
    }

    @Test func appendThatRewritesTheIndexedTailInvalidatesSavedAndPendingText() throws {
        for persistOverlap in [false, true] {
            let env = try Env()
            var f = fixture()
            let index = try indexed(env, f)
            let old = try #require(index.pendingDigestBatches(now: now).first)
            if persistOverlap {
                #expect(try index.saveDigestChunk(batch: old, summary: "Old reply is present", now: now))
                let overview = try #require(index.pendingWorkspaceOverviews(now: now).first)
                #expect(try saveOverview(index, for: overview))
            }
            let previousCount = f.lines.count
            f.reply("Additional final reply changes the latest turn.")
            f.prompt("Another prompt")
            f.reply("Another response")
            try env.append(f.lines.dropFirst(previousCount).joined(separator: "\n") + "\n", to: f)
            #expect(try index.refresh().appended == 1)
            #expect(!(try index.saveDigestChunk(batch: old, summary: "Result from old tail", now: now)))
            let result = try index.recentWorkspaceDigest(cwd: cwd, now: now)
            #expect(result.chunks.isEmpty && result.overview == nil)
            let pending = try #require(index.pendingDigestBatches(now: now).first)
            #expect(pending.turns.last?.reply == "Additional final reply changes the latest turn.")
        }
    }

    @Test func lastRewindCancellationPublishesDurableTranscriptEligibility() throws {
        let env = try Env()
        let transcript = fixture()
        let path = env.url(transcript).path
        try FileManager.default.createDirectory(at: env.dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacy = try SQLiteDB(path: env.dbURL.path)
        try legacy.exec("""
            CREATE TABLE digest_invalidations(id INTEGER PRIMARY KEY AUTOINCREMENT,session_id TEXT NOT NULL,path TEXT,cwds BLOB NOT NULL)
            """)
        try legacy.run("INSERT INTO digest_invalidations(session_id,path,cwds) VALUES(?,?,?)", [sid1, path, Data("[]".utf8)])
        let index = try indexed(env, transcript)
        #expect(try index.digestInvalidations(after: 0).first?.kind == .sourceChanged)
        let first = try index.prepareDigestRewind(sessionID: sid1, fromTurnUUID: "first")
        let last = try index.prepareDigestRewind(sessionID: sid1, fromTurnUUID: "last")
        let cursor = try index.latestDigestInvalidationID()
        #expect(try index.digestInvalidations(after: cursor - 1).first?.kind == .rewindPrepared)
        let writer = try env.index(archiving: false)

        try writer.cancelDigestRewind(sessionID: sid1, generation: first)
        #expect(try index.askTranscriptAccess(sessionID: sid1, path: path) == .blocked)
        #expect(try index.digestInvalidations(after: cursor).isEmpty)

        try writer.cancelDigestRewind(sessionID: sid1, generation: last)
        try writer.cancelDigestRewind(sessionID: sid1, generation: last)
        #expect(try index.askTranscriptAccess(sessionID: sid1, path: path) == .unrestricted)
        let events = try index.digestInvalidations(after: cursor)
        #expect(events.count == 1)
        #expect(events.first?.sessionID == sid1)
        #expect(events.first?.path == canonicalDigestCwd(path))
        #expect(events.first?.cwds == [])
        #expect(events.first?.kind == .rewindCanceled)
    }

    @Test func unknownRewindTargetStaysSuppressedUntilCurrentBranchExcludesIt() throws {
        let env = try Env()
        var f = fixture()
        let index = try indexed(env, f)
        let first = try #require(index.pendingDigestBatches(now: now).first)
        #expect(try index.saveDigestChunk(batch: first, summary: "Before rewind", now: now))
        let beforeTarget = f
        let target = f.prompt("Remove this unindexed prompt.")
        f.reply("Old branch answer.")
        let path = try env.write(f)
        let prefix = try index.db.prepare("SELECT turn_uuid FROM turns_fts WHERE session_id=? ORDER BY CAST(turn AS INT)")
        try prefix.bind([sid1])
        var turns: [String] = []
        while try prefix.step() { turns.append(try #require(prefix.string(0))) }
        let baseline = DigestTranscriptBaseline(path: path.path, turnUUIDs: turns + [target])
        let rewind = try index.prepareDigestRewind(sessionID: sid1, fromTurnUUID: target, transcriptBaseline: baseline)
        let reopened = try env.index(archiving: false)
        try reopened.cancelDigestRewind(sessionID: sid1, generation: rewind - 1)
        try reopened.refresh()
        #expect(!(try reopened.canReadAskTranscript(sessionID: sid1, path: path.path)))
        #expect(try reopened.pendingDigestBatches(now: now).isEmpty)
        var newBranch = beforeTarget
        newBranch.prompt("New branch prompt.")
        newBranch.reply("New branch answer.")
        try env.write(newBranch)
        try bumpMtime(path)
        try reopened.refresh()
        #expect(try reopened.askTranscriptAccess(sessionID: sid1, path: path.path) == .effectiveTurnsOnly)
        #expect(!(try reopened.saveDigestChunk(batch: first, summary: "Stale rewind result", now: now)))

        let unrelated = fixture(sid2, cwd: "/tmp/relocated-project")
        let unrelatedPath = try env.write(unrelated)
        let moved = unrelatedPath.deletingLastPathComponent().appendingPathComponent(path.lastPathComponent)
        try FileManager.default.moveItem(at: path, to: moved)
        #expect(try reopened.refresh().reindexed == 2)

        let afterMove = try env.index(archiving: false)
        #expect(try afterMove.askTranscriptAccess(sessionID: sid1, path: moved.path) == .effectiveTurnsOnly)
        #expect(try afterMove.askTranscriptAccess(sessionID: sid1, path: path.path) == .blocked)
        #expect(try afterMove.askTranscriptAccess(sessionID: sid2, path: unrelatedPath.path) == .unrestricted)
    }

    @Test func reconcilingUnindexedRewindTailPublishesTranscriptEligibilityOnce() throws {
        let env = try Env()
        let original = fixture()
        let index = try indexed(env, original)
        let path = env.url(original)
        var withTail = original
        let target = withTail.prompt("Remove this unindexed prompt")
        withTail.reply("Unindexed reply")
        try env.append(withTail.lines.dropFirst(original.lines.count).joined(separator: "\n") + "\n", to: original)
        let baseline = DigestTranscriptBaseline(path: path.path, turnUUIDs: [target])
        for _ in 0..<2 {
            _ = try index.prepareDigestRewind(sessionID: sid1, fromTurnUUID: target, transcriptBaseline: baseline)
        }
        let cursor = try index.latestDigestInvalidationID()
        #expect(try index.askTranscriptAccess(sessionID: sid1, path: path.path) == .blocked)

        let writer = try env.index(archiving: false)
        var replacement = original
        replacement.prompt("Replacement prompt")
        replacement.reply("Replacement branch reply")
        try env.write(replacement)
        try bumpMtime(path)
        #expect(try writer.refresh().reindexed == 1)
        #expect(try index.askTranscriptAccess(sessionID: sid1, path: path.path) == .effectiveTurnsOnly)
        let events = try index.digestInvalidations(after: cursor)
        #expect(events.count == 1)
        #expect(events.first?.kind == .rewindReconciled)
        #expect(events.first?.sessionID == sid1)
        #expect(events.first?.path == canonicalDigestCwd(path.path))
        #expect(events.first?.cwds == [])
        try writer.refresh()
        #expect(try index.digestInvalidations(after: cursor) == events)
    }

    @Test func emptyTurnQueueStillFindsMissingExpiredAndLaggingOverviews() throws {
        let env = try Env()
        let missing = fixture(UUID().uuidString.lowercased(), cwd: "/tmp/digest-missing", clock: 40)
        let expires = fixture(UUID().uuidString.lowercased(), cwd: "/tmp/digest-expires")
        let expiresNew = fixture(UUID().uuidString.lowercased(), cwd: expires.cwd, clock: 35)
        let lagging = fixture(UUID().uuidString.lowercased(), cwd: "/tmp/digest-lagging", clock: 25)
        let laggingNew = fixture(UUID().uuidString.lowercased(), cwd: lagging.cwd, clock: 45)
        let old = fixture(UUID().uuidString.lowercased(), cwd: "/tmp/digest-old")
        let index = try indexed(env, missing, expires, lagging, old)
        for batch in try index.pendingDigestBatches(limit: 8, now: now) {
            #expect(try index.saveDigestChunk(batch: batch, summary: "First chunk", now: now))
        }
        for input in try index.pendingWorkspaceOverviews(limit: 8, now: now) where input.cwd != canonicalDigestCwd(missing.cwd) {
            #expect(try saveOverview(index, for: input))
        }
        try env.write(expiresNew)
        try env.write(laggingNew)
        try index.refresh()
        for batch in try index.pendingDigestBatches(limit: 8, now: now) {
            #expect(try index.saveDigestChunk(batch: batch, summary: "Second chunk", now: now))
        }
        let reopened = try env.index(archiving: false)
        let late = now.addingTimeInterval(10_730)
        #expect(try reopened.pendingDigestBatches(now: late).isEmpty)
        let inputs = try reopened.pendingWorkspaceOverviews(limit: 8, now: late)
        #expect(Set(inputs.map(\.cwd)) == Set([missing.cwd, expires.cwd, lagging.cwd].map(canonicalDigestCwd)))
        let lagged = try #require(inputs.first { $0.cwd == canonicalDigestCwd(lagging.cwd) })
        #expect(lagged.overview == "Current project overview.")
        let next = try reopened.pendingWorkspaceOverviews(excluding: [try #require(inputs.first).overviewWorkKey], now: late)
        #expect(next.first?.cwd == inputs.dropFirst().first?.cwd)
    }

    @Test func independentWriterCannotTearPendingBatchOrWorkspaceSnapshot() throws {
        let env = try Env()
        let index = try indexed(env, fixture())
        let worker = try env.index(archiving: false)
        let batchRead = try DigestReadInterleaving(reader: index, matching: "turns_fts") {
            try worker.purgeCopies(sid1)
        }
        let original = try #require(index.pendingDigestBatches(now: now).first)
        try batchRead.finish()
        #expect(original.turns.first?.prompt == "Prompt 1")
        #expect(!(try index.saveDigestChunk(batch: original, summary: "Pre-purge inference", now: now)))

        try worker.refresh()
        let current = try #require(index.pendingDigestBatches(now: now).first)
        #expect(current.sourceGeneration > original.sourceGeneration)
        #expect(try index.saveDigestChunk(batch: current, summary: "Current chunk", now: now))
        let inputRead = try DigestReadInterleaving(reader: index, matching: "FROM session_digest_chunks") {
            try worker.setHidden(sid1)
        }
        let oldInput = try #require(index.pendingWorkspaceOverviews(now: now).first)
        try inputRead.finish()
        #expect(oldInput.chunks.first?.summary == "Current chunk")
        #expect(!(try saveOverview(index, for: oldInput)))
        let currentSnapshot = try index.recentWorkspaceDigest(cwd: cwd, now: now)
        #expect(currentSnapshot.chunks.isEmpty)
        #expect(currentSnapshot.sourceRevision > oldInput.sourceRevision)
    }

    @Test func reindexingWithADifferentCwdClearsTheStoredWorkspace() throws {
        let env = try Env()
        let f = fixture()
        let index = try indexed(env, f)
        let first = try #require(index.pendingDigestBatches(now: now).first)
        #expect(try index.saveDigestChunk(batch: first, summary: "Original workspace chunk", now: now))
        let input = try #require(index.pendingWorkspaceOverviews(now: now).first)
        #expect(try saveOverview(index, for: input))
        let oldURL = env.url(f)
        let newCwd = "/tmp/other-project"
        let changed = fixture(cwd: newCwd)
        try FileManager.default.removeItem(at: oldURL)
        let newURL = try env.write(changed)
        try index.refresh()
        let old = try index.recentWorkspaceDigest(cwd: cwd, now: now)
        #expect(old.chunks.isEmpty && old.overview == nil)
        #expect(!(try index.canReadAskTranscript(sessionID: sid1, path: oldURL.path)))
        #expect(try index.canReadAskTranscript(sessionID: sid1, path: newURL.path))
        #expect(try index.pendingDigestBatches(now: now).first?.cwd == canonicalDigestCwd(newCwd))
    }

    @Test(arguments: [false, true])
    func delayedFullRefreshCannotPublishTurnsAfterPurgeOrTrash(trash: Bool) throws {
        let env = try Env()
        let fixture = fixture()
        let index = try indexed(env, fixture)
        let file = try #require(index.scan().first)
        let generation = try index.digestGeneration(file.id)
        let parsed = try SessionIndex.parseFile(file.url)
        let worker = try env.index(archiving: false)
        if trash {
            try FileManager.default.removeItem(at: file.url)
            try worker.moveToTrash(file.id)
        } else {
            try worker.purgeCopies(file.id)
        }
        let published = try index.db.transaction {
            try index.fullIndex(file, parsed: parsed, expectedGeneration: generation)
        }
        #expect(!published)
        #expect(try index.pendingDigestBatches(now: now).isEmpty)
        #expect((try index.session(file.id) == nil) == trash)
    }

    @Test func sameSizeAndMtimeReplacementInvalidatesOldDigest() throws {
        let env = try Env()
        let fixture = fixture()
        let index = try indexed(env, fixture)
        let batch = try #require(index.pendingDigestBatches(now: now).first)
        #expect(try index.saveDigestChunk(batch: batch, summary: "Original digest", now: now))
        let path = env.url(fixture)
        let mtime = try FileManager.default.attributesOfItem(atPath: path.path)[.modificationDate]
        let oldText = try String(contentsOf: path, encoding: .utf8)
        try oldText.replacingOccurrences(of: "Prompt 1", with: "Changed!").write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: try #require(mtime)], ofItemAtPath: path.path)
        #expect(try index.refresh().reindexed == 1)
        #expect(try index.recentWorkspaceDigest(cwd: cwd, now: now).chunks.isEmpty)
    }

    @Test func missingIndexedTranscriptCannotPublishCapturedAskText() throws {
        let env = try Env()
        let fixture = fixture()
        let index = try indexed(env, fixture)
        let path = env.url(fixture)
        #expect(try index.canReadAskTranscript(sessionID: fixture.sessionId, path: path.path))
        try FileManager.default.removeItem(at: path)
        #expect(!(try index.canReadAskTranscript(sessionID: fixture.sessionId, path: path.path)))
    }

    @Test func failedSidecarTrashStillInvalidatesARemovedTranscript() throws {
        let env = try Env()
        let fixture = fixture()
        try env.write(fixture)
        let index = try env.index()
        try index.refresh()
        let source = env.url(fixture)
        let sidecar = source.deletingPathExtension()
        try FileManager.default.createDirectory(at: sidecar, withIntermediateDirectories: true)
        let archive = try index.archive(fixture.sessionId)
        let batch = try #require(index.pendingDigestBatches(now: now).first)
        #expect(try index.saveDigestChunk(batch: batch, summary: "The removed transcript", now: now))
        do {
            _ = try index.moveToTrash(fixture.sessionId) { item in
                guard canonicalDigestCwd(item.path) == canonicalDigestCwd(source.path) else {
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.removeItem(at: item)
                return nil
            }
            Issue.record("Expected the sidecar move to fail")
        } catch let error as CocoaError {
            #expect(error.code == .fileWriteNoPermission)
        }
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(try index.recentWorkspaceDigest(cwd: cwd, now: now).chunks.isEmpty)
        #expect(try index.digestInvalidations(after: 0).last?.sessionID == fixture.sessionId)
        #expect(!(try index.canReadAskTranscript(sessionID: fixture.sessionId, path: source.path)))
        let reopened = try env.index()
        let sidecarPath = canonicalDigestCwd(sidecar.path)
        let archivePath = canonicalDigestCwd(archive.path)
        #expect(throws: CocoaError(.fileWriteNoPermission)) {
            try reopened.moveToTrash(fixture.sessionId) { item in
                guard canonicalDigestCwd(item.path) == sidecarPath else { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(at: item)
                return nil
            }
        }
        #expect(!FileManager.default.fileExists(atPath: sidecar.path))
        #expect(FileManager.default.fileExists(atPath: archive.path))
        let concurrentIndexer = try env.index()
        sqlite3_busy_timeout(concurrentIndexer.db.handle, 0)
        _ = try reopened.moveToTrash(fixture.sessionId) { item in
            #expect(canonicalDigestCwd(item.path) == archivePath)
            try concurrentIndexer.db.run("UPDATE sessions SET hidden=hidden WHERE id=?", ["other-source"])
            try FileManager.default.removeItem(at: item)
            return nil
        }
        #expect(!FileManager.default.fileExists(atPath: archive.path))
        #expect(try reopened.session(fixture.sessionId) == nil)
        #expect(try reopened.digestInvalidations(after: 0).count == 1)
        #expect(throws: SessionIndexError.notFound(fixture.sessionId)) { try reopened.moveToTrash(fixture.sessionId) }
    }
}

private extension SessionIndex {
    func saveOverviewForTest(_ input: WorkspaceDigestSnapshot, now: Date) throws -> Bool {
        let first = try #require(input.chunks.first)
        let last = try #require(input.chunks.last)
        return try saveWorkspaceOverview(cwd: input.cwd, overview: "Stale pending overview",
                                         sourceRevision: input.sourceRevision, earliestInputEnd: first.endTimestamp,
                                         latestInputEnd: last.endTimestamp, now: now)
    }
}

// The callback runs after SQLite produces its first row, while its cursor holds a WAL snapshot.
// The second connection commits synchronously here, with no timing or scheduling assumptions.
private final class DigestReadInterleaving {
    let reader: SessionIndex
    let fragment: String
    let write: () throws -> Void
    var result: Result<Void, Error>?

    init(reader: SessionIndex, matching fragment: String, write: @escaping () throws -> Void) throws {
        self.reader = reader
        self.fragment = fragment
        self.write = write
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = sqlite3_trace_v2(reader.db.handle, UInt32(SQLITE_TRACE_ROW), { _, context, statement, _ in
            guard let context, let statement, let sql = sqlite3_sql(OpaquePointer(statement)) else { return 0 }
            let hook = Unmanaged<DigestReadInterleaving>.fromOpaque(context).takeUnretainedValue()
            if hook.result == nil, String(cString: sql).contains(hook.fragment) {
                hook.result = Result { try hook.write() }
            }
            return 0
        }, context)
        #expect(status == SQLITE_OK)
    }

    deinit { sqlite3_trace_v2(reader.db.handle, 0, nil, nil) }

    func finish() throws {
        sqlite3_trace_v2(reader.db.handle, 0, nil, nil)
        try #require(result, "the independent writer committed while the reader had an active snapshot").get()
    }
}
