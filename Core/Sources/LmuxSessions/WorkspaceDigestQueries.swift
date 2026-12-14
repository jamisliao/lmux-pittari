import Foundation

extension SessionIndex {
    private static let insertDigestTurnProjection = """
        INSERT OR REPLACE INTO digest_turn_lookup(fts_rowid,session_id,turn,ts)
          SELECT t.rowid,t.session_id,CAST(t.turn AS INTEGER),(julianday(t.ts) - 2440587.5) * 86400
        """

    static func migrateDigestTurnLookup(_ db: SQLiteDB) throws {
        // The FTS5 content table stores session_id and turn in c2 and c3. SQLite
        // maintains this index for writes through the virtual table from all versions.
        func sourceIndexCoversTurn() throws -> Bool {
            try db.prepare("SELECT 1 FROM pragma_index_xinfo('digest_turn_source_session') WHERE cid=-2").step()
        }
        if try !sourceIndexCoversTurn() {
            try db.transaction {
                guard try !sourceIndexCoversTurn() else { return }
                try db.exec("""
                    DROP INDEX IF EXISTS digest_turn_source_session;
                    CREATE INDEX digest_turn_source_session ON turns_fts_content(c2, CAST(c3 AS INTEGER));
                    """)
            }
        }
        func schemaIsCurrent() throws -> Bool {
            let query = try db.prepare("""
                SELECT COUNT(*) FROM sqlite_master WHERE type='table'
                AND name IN ('digest_turn_lookup', 'digest_turn_repair')
                """)
            return try query.step() && query.int(0) == 2
        }
        guard try !schemaIsCurrent() else { return }
        try db.transaction {
            // Another app or indexing helper may have migrated between the read and write lock.
            guard try !schemaIsCurrent() else { return }
            try db.exec("""
                CREATE TABLE IF NOT EXISTS digest_turn_lookup(
                  fts_rowid INTEGER PRIMARY KEY,
                  session_id TEXT NOT NULL,
                  turn INTEGER NOT NULL,
                  ts REAL
                );
                CREATE INDEX IF NOT EXISTS digest_turn_lookup_recent ON digest_turn_lookup(ts);
                CREATE INDEX IF NOT EXISTS digest_turn_lookup_session ON digest_turn_lookup(session_id,turn);
                CREATE INDEX IF NOT EXISTS digest_turn_lookup_without_time ON digest_turn_lookup(session_id) WHERE ts IS NULL;
                CREATE TABLE IF NOT EXISTS digest_turn_repair(session_id TEXT PRIMARY KEY);
                CREATE TRIGGER IF NOT EXISTS digest_turn_repair_insert AFTER INSERT ON sessions BEGIN
                  INSERT INTO digest_turn_repair(session_id) VALUES(NEW.id) ON CONFLICT(session_id) DO NOTHING;
                END;
                CREATE TRIGGER IF NOT EXISTS digest_turn_repair_update AFTER UPDATE OF indexed_bytes,turn_count ON sessions
                WHEN NEW.file_size>=0 BEGIN
                  INSERT INTO digest_turn_repair(session_id) VALUES(NEW.id) ON CONFLICT(session_id) DO NOTHING;
                END;
                CREATE TRIGGER IF NOT EXISTS digest_turn_repair_purge AFTER UPDATE OF file_size ON sessions
                WHEN NEW.file_size<0 BEGIN
                  DELETE FROM digest_turn_lookup WHERE session_id=NEW.id;
                  DELETE FROM digest_turn_repair WHERE session_id=NEW.id;
                END;
                CREATE TRIGGER IF NOT EXISTS digest_turn_repair_delete AFTER DELETE ON sessions BEGIN
                  DELETE FROM digest_turn_lookup WHERE session_id=OLD.id;
                  DELETE FROM digest_turn_repair WHERE session_id=OLD.id;
                END;
                DELETE FROM digest_turn_lookup;
                \(insertDigestTurnProjection)
                  FROM turns_fts t WHERE t.session_id IS NOT NULL AND t.turn IS NOT NULL;
                DELETE FROM digest_turn_repair;
                """)
        }
    }

    func digestTurnProjectionNeedsRepair(for sessionID: String) throws -> Bool {
        let query = try db.prepare("SELECT 1 FROM digest_turn_repair WHERE session_id=?")
        try query.bind([sessionID])
        return try query.step()
    }

    func finishDigestTurnProjection(for sessionID: String) throws {
        try db.run("DELETE FROM digest_turn_repair WHERE session_id=?", [sessionID])
    }

    private func hasDigestTurnRepairs() throws -> Bool {
        try db.prepare("SELECT 1 FROM digest_turn_repair LIMIT 1").step()
    }

    private func repairDigestTurnProjection() throws {
        guard try hasDigestTurnRepairs() else { return }
        // Seek rowids by dirty session before opening the virtual table for those rows.
        try db.exec("""
            DELETE FROM digest_turn_lookup WHERE session_id IN (SELECT session_id FROM digest_turn_repair);
            \(Self.insertDigestTurnProjection)
              FROM digest_turn_repair r
              CROSS JOIN turns_fts_content c INDEXED BY digest_turn_source_session
              CROSS JOIN turns_fts t
              WHERE c.c2=r.session_id AND t.rowid=c.id AND t.turn IS NOT NULL;
            DELETE FROM digest_turn_repair;
            """)
    }

    func deleteIndexedTurns(sessionID: String, fromTurn: Int? = nil) throws {
        // The FTS source remains authoritative for privacy cleanup.
        if let fromTurn {
            try db.run("""
                DELETE FROM turns_fts WHERE rowid IN (
                  SELECT id FROM turns_fts_content WHERE c2=? AND CAST(c3 AS INTEGER)>=?
                )
                """, [sessionID, fromTurn])
            try db.run("DELETE FROM digest_turn_lookup WHERE session_id=? AND turn>=?", [sessionID, fromTurn])
        } else {
            try db.run("""
                DELETE FROM turns_fts WHERE rowid IN (SELECT id FROM turns_fts_content WHERE c2=?)
                """, [sessionID])
            try db.run("DELETE FROM digest_turn_lookup WHERE session_id=?", [sessionID])
        }
    }

    public func pendingDigestBatches(limit: Int = 1, minBatchTurns: Int = 4, idleMinTurns: Int = 2,
                                     idleSeconds: TimeInterval = 60, excluding: Set<DigestBatchKey> = [],
                                     now: Date = Date()) throws -> [PendingDigestBatch] {
        guard limit > 0 else { return [] }
        func readBatches() throws -> [PendingDigestBatch] {
            try readPendingDigestBatches(limit: limit, minBatchTurns: minBatchTurns, idleMinTurns: idleMinTurns,
                                         idleSeconds: idleSeconds, excluding: excluding, now: now)
        }
        // An older writer updates the FTS table and marks its session in the same transaction.
        // Check for those repairs in the same snapshot as the normal indexed candidate read.
        if let batches = try db.readTransaction({ () throws -> [PendingDigestBatch]? in
            guard try !hasDigestTurnRepairs() else { return nil }
            return try readBatches()
        }) { return batches }
        return try db.transaction {
            try repairDigestTurnProjection()
            return try readBatches()
        }
    }

    private func readPendingDigestBatches(limit: Int, minBatchTurns: Int, idleMinTurns: Int,
                                          idleSeconds: TimeInterval, excluding: Set<DigestBatchKey>,
                                          now: Date) throws -> [PendingDigestBatch] {
        let batchSize = min(max(minBatchTurns, 1), 4)
        let idleThreshold = min(max(idleMinTurns, 1), batchSize)
        let cutoff = now.addingTimeInterval(-Self.digestWindow)
        // Select candidates by timestamp before looking up FTS content by rowid.
        // Source text and generations still share one WAL snapshot.
        let query = try db.prepare("""
            WITH recent AS (
              SELECT fts_rowid,session_id,turn FROM digest_turn_lookup WHERE ts>=?1
              UNION ALL
              SELECT d.fts_rowid,d.session_id,d.turn
              FROM sessions AS source CROSS JOIN digest_turn_lookup AS d INDEXED BY digest_turn_lookup_without_time
              WHERE (source.updated>=?1 OR source.updated IS NULL) AND source.id=d.session_id AND d.ts IS NULL
            )
            SELECT s.id, s.cwd, s.updated, COALESCE(g.generation, 0),
                   d.turn, t.prompt, t.reply, t.ts, s.digest_cwd
            FROM recent d CROSS JOIN sessions s CROSS JOIN turns_fts t
            LEFT JOIN digest_session_generations g ON g.session_id=s.id
            WHERE s.id=d.session_id AND t.rowid=d.fts_rowid AND t.session_id=d.session_id AND t.turn=d.turn
              AND s.hidden=0 AND s.missing=0 AND s.file_size>=0 AND s.cwd LIKE '/%'
              AND NOT EXISTS(SELECT 1 FROM digest_rewinds r WHERE r.session_id=s.id)
              AND NOT EXISTS(
                SELECT 1 FROM session_digest_chunks c
                WHERE c.session_id=s.id AND d.turn BETWEEN c.start_turn AND c.end_turn
              )
            ORDER BY s.id, d.turn
            """)
        // SQLite's Julian day projection has millisecond precision. Use a slightly wider
        // prefilter and apply the exact boundary after parsing the original ISO timestamp.
        try query.bind([cutoff.timeIntervalSince1970 - 0.01])
        var results: [PendingDigestBatch] = []
        var turns: [DigestTurnInput] = []
        var sessionID = ""
        var cwd = ""
        var updated = now
        var generation: Int64 = 0

        func finishBatch() {
            defer { turns.removeAll(keepingCapacity: true) }
            let threshold = now.timeIntervalSince(updated) > idleSeconds ? idleThreshold : batchSize
            guard !cwd.isEmpty, turns.count >= threshold, let first = turns.first, let last = turns.last else { return }
            let start = first.timestamp ?? updated
            let end = turns.lazy.map { $0.timestamp ?? updated }.max() ?? start
            let batch = PendingDigestBatch(sessionID: sessionID, cwd: cwd, startTurn: first.turn, endTurn: last.turn,
                                           startTimestamp: start, endTimestamp: end, turns: turns,
                                           sourceGeneration: generation)
            guard !excluding.contains(batch.key) else { return }
            let order = (batch.startTimestamp, batch.sessionID, batch.startTurn)
            let insertion = results.firstIndex { order < ($0.startTimestamp, $0.sessionID, $0.startTurn) }
                ?? results.endIndex
            guard insertion < limit else { return }
            results.insert(batch, at: insertion)
            if results.count > limit { results.removeLast() }
        }

        while try query.step() {
            let id = query.string(0) ?? ""
            if id != sessionID {
                finishBatch()
                sessionID = id
                cwd = Self.currentDigestCwd(raw: query.string(1), stored: query.string(8))
                updated = query.optDouble(2).map(Date.init(timeIntervalSince1970:)) ?? now
                generation = Int64(query.int(3))
            }
            guard !cwd.isEmpty else { continue }
            let turn = query.int(4)
            let timestamp = Self.parseDate(query.string(7))
            guard (timestamp ?? updated) > cutoff else { continue }
            if let last = turns.last, last.turn + 1 != turn { finishBatch() }
            turns.append(DigestTurnInput(turn: turn, prompt: query.string(5) ?? "", reply: query.string(6) ?? "",
                                         timestamp: timestamp))
            if turns.count == batchSize { finishBatch() }
        }
        finishBatch()
        return results
    }

    @discardableResult
    public func saveDigestChunk(batch: PendingDigestBatch, summary: String, now: Date) throws -> Bool {
        guard !batch.cwd.isEmpty, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              batch.startTurn > 0, batch.startTurn <= batch.endTurn, batch.endTurn - batch.startTurn < 4,
              batch.endTimestamp > now.addingTimeInterval(-Self.digestWindow) else { return false }
        return try db.transaction {
            let source = try db.prepare("""
                SELECT s.cwd, COALESCE(g.generation, 0), s.digest_cwd
                FROM sessions s LEFT JOIN digest_session_generations g ON g.session_id=s.id
                WHERE s.id=? AND s.hidden=0 AND s.missing=0 AND s.file_size>=0 AND s.turn_count>=?
                  AND NOT EXISTS(SELECT 1 FROM digest_rewinds r WHERE r.session_id=s.id)
                """)
            try source.bind([batch.sessionID, batch.endTurn])
            guard try source.step(), Int64(source.int(1)) == batch.sourceGeneration else { return false }
            let cwd = Self.currentDigestCwd(raw: source.string(0), stored: source.string(2))
            guard cwd == batch.cwd else { return false }
            try db.run("""
                INSERT INTO session_digest_chunks(session_id,cwd,start_turn,end_turn,start_ts,end_ts,summary,created_at)
                SELECT ?,?,?,?,?,?,?,?
                WHERE NOT EXISTS(
                  SELECT 1 FROM session_digest_chunks WHERE session_id=? AND end_turn>=? AND start_turn<=?
                )
                """, [batch.sessionID, cwd, batch.startTurn, batch.endTurn, batch.startTimestamp.timeIntervalSince1970,
                      batch.endTimestamp.timeIntervalSince1970, summary, now.timeIntervalSince1970,
                      batch.sessionID, batch.startTurn, batch.endTurn])
            guard db.changes != 0 else { return false }
            try advanceDigestRevision(cwd)
            return true
        }
    }

    public func pendingWorkspaceOverviews(limit: Int = 1, excluding: Set<DigestOverviewKey> = [],
                                          now: Date = Date()) throws -> [WorkspaceDigestSnapshot] {
        guard limit > 0 else { return [] }
        return try db.readTransaction {
            let cutoff = now.addingTimeInterval(-Self.digestWindow).timeIntervalSince1970
            let query = try db.prepare("""
                SELECT c.cwd, r.revision
                FROM session_digest_chunks c
                JOIN digest_workspace_revisions r ON r.cwd=c.cwd
                LEFT JOIN workspace_digest_cache w ON w.cwd=c.cwd
                WHERE c.end_ts>? AND (w.cwd IS NULL OR w.source_revision<>r.revision OR w.earliest_input_end<=?)
                GROUP BY c.cwd, r.revision
                ORDER BY MIN(c.end_ts), c.cwd
                """)
            try query.bind([cutoff, cutoff])
            var inputs: [WorkspaceDigestSnapshot] = []
            while inputs.count < limit, try query.step() {
                guard let cwd = query.string(0), canonicalDigestCwd(cwd) == cwd else { continue }
                let key = DigestOverviewKey(cwd: cwd, sourceRevision: Int64(query.int(1)))
                if !excluding.contains(key) {
                    let input = try Self.workspaceDigestSnapshot(db: db, cwd: cwd, windowSeconds: Self.digestWindow, now: now)
                    if !input.chunks.isEmpty, !input.hasUnverifiedSources { inputs.append(input) }
                }
            }
            return inputs
        }
    }

    /// Stores an overview for the workspace key returned by `pendingWorkspaceOverviews`.
    @discardableResult
    public func saveWorkspaceOverview(cwd: String, overview: String, sourceRevision: Int64, earliestInputEnd: Date,
                                      latestInputEnd: Date, now: Date) throws -> Bool {
        guard !cwd.isEmpty, canonicalDigestCwd(cwd) == cwd,
              !overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              earliestInputEnd <= latestInputEnd,
              earliestInputEnd > now.addingTimeInterval(-Self.digestWindow) else { return false }
        return try db.transaction {
            let earliest = earliestInputEnd.timeIntervalSince1970
            let latest = latestInputEnd.timeIntervalSince1970
            try db.run("""
                INSERT INTO workspace_digest_cache(cwd,overview,source_revision,earliest_input_end,latest_chunk_ts,updated_at)
                SELECT ?,?,?,?,?,?
                WHERE EXISTS(SELECT 1 FROM digest_workspace_revisions WHERE cwd=? AND revision=?)
                  AND EXISTS(SELECT 1 FROM session_digest_chunks WHERE cwd=? AND end_ts=?)
                  AND EXISTS(SELECT 1 FROM session_digest_chunks WHERE cwd=? AND end_ts=?)
                ON CONFLICT(cwd) DO UPDATE SET overview=excluded.overview, source_revision=excluded.source_revision,
                  earliest_input_end=excluded.earliest_input_end, latest_chunk_ts=excluded.latest_chunk_ts,
                  updated_at=excluded.updated_at
                """, [cwd, overview, sourceRevision, earliest, latest, now.timeIntervalSince1970,
                      cwd, sourceRevision, cwd, earliest, cwd, latest])
            return db.changes != 0
        }
    }

    public func recentWorkspaceDigest(cwd raw: String, windowSeconds: TimeInterval = 10_800,
                                      now: Date = Date()) throws -> WorkspaceDigestSnapshot {
        try recentWorkspaceDigest(canonicalCwd: canonicalDigestCwd(raw), windowSeconds: windowSeconds, now: now)
    }

    /// Reads the digest using a previously resolved workspace key.
    public func recentWorkspaceDigest(canonicalCwd cwd: String, windowSeconds: TimeInterval = 10_800,
                                      now: Date = Date()) throws -> WorkspaceDigestSnapshot {
        guard !cwd.isEmpty, windowSeconds > 0 else { return WorkspaceDigestSnapshot(cwd: cwd) }
        return try db.readTransaction {
            try Self.workspaceDigestSnapshot(db: db, cwd: cwd, windowSeconds: windowSeconds, now: now)
        }
    }

    /// Reads an already initialized index using its WAL, independently of the writer connection.
    public static func recentWorkspaceDigest(databaseURL: URL, canonicalCwd cwd: String, windowSeconds: TimeInterval = 10_800,
                                             now: Date = Date()) throws -> WorkspaceDigestSnapshot? {
        guard !cwd.isEmpty, windowSeconds > 0 else { return WorkspaceDigestSnapshot(cwd: cwd) }
        let db = try SQLiteDB(path: databaseURL.path, readOnly: true)
        let snapshot = try db.readTransaction {
            try workspaceDigestSnapshot(db: db, cwd: cwd, windowSeconds: windowSeconds, now: now)
        }
        // Read outside the pinned WAL snapshot so a committed source invalidation
        // that arrived during the read can prevent an obsolete publication.
        let current = try db.prepare("SELECT revision FROM digest_workspace_revisions WHERE cwd=?")
        try current.bind([cwd])
        let revision = try current.step() ? Int64(current.int(0)) : 0
        return snapshot.sourceRevision == revision ? snapshot : nil
    }

    private static func workspaceDigestSnapshot(db: SQLiteDB, cwd: String, windowSeconds: TimeInterval,
                                                now: Date) throws -> WorkspaceDigestSnapshot {
        let cutoff = now.addingTimeInterval(-windowSeconds).timeIntervalSince1970
        let query = try db.prepare("""
            SELECT c.id, c.session_id, c.start_turn, c.end_turn, c.start_ts, c.end_ts, c.summary, c.created_at,
                   s.path, s.file_inode, s.missing, s.hidden, s.file_size, sig.change_time
            FROM session_digest_chunks c LEFT JOIN sessions s ON s.id=c.session_id
            LEFT JOIN session_source_signatures sig ON sig.session_id=s.id
            WHERE c.cwd=? AND c.end_ts>?
            ORDER BY c.end_ts, c.start_ts, c.session_id, c.start_turn
            """)
        try query.bind([cwd, cutoff])
        var chunks: [WorkspaceDigestChunk] = []
        var sourceVersions: [String: DigestSourceVersion] = [:]
        var unverifiedSources = Set<String>()
        while try query.step() {
            guard let sessionID = query.string(1) else { continue }
            if sourceVersions[sessionID] == nil && !unverifiedSources.contains(sessionID) {
                // History can still be reindexing a moved or rewritten transcript.
                // Validate the indexed file version before publishing already-persisted text.
                if let path = query.string(8), let changeTime = query.string(13),
                   query.int(10) == 0, query.int(11) == 0, query.int(12) >= 0 {
                    let version = DigestSourceVersion(path: path, inode: query.int(9), size: query.int(12), changeTime: changeTime)
                    if version.isCurrent { sourceVersions[sessionID] = version }
                }
                if sourceVersions[sessionID] == nil { unverifiedSources.insert(sessionID) }
            }
            guard sourceVersions[sessionID] != nil else { continue }
            chunks.append(WorkspaceDigestChunk(id: Int64(query.int(0)), sessionID: sessionID, cwd: cwd,
                                               startTurn: query.int(2), endTurn: query.int(3),
                                               startTimestamp: Date(timeIntervalSince1970: query.double(4)),
                                               endTimestamp: Date(timeIntervalSince1970: query.double(5)),
                                               summary: query.string(6) ?? "", createdAt: Date(timeIntervalSince1970: query.double(7))))
        }
        let meta = try db.prepare("""
            SELECT r.revision, w.overview, w.updated_at, w.earliest_input_end
            FROM digest_workspace_revisions r
            LEFT JOIN workspace_digest_cache w ON w.cwd=r.cwd AND w.earliest_input_end>?
            WHERE r.cwd=?
            """)
        let overviewWindow = min(Self.digestWindow, windowSeconds)
        try meta.bind([now.addingTimeInterval(-overviewWindow).timeIntervalSince1970, cwd])
        let hasMeta = try meta.step()
        let suppressedSource = !unverifiedSources.isEmpty
        let overviewExpiry = suppressedSource ? nil : meta.optDouble(3).map { Date(timeIntervalSince1970: $0 + overviewWindow) }
        let chunkExpiry = chunks.first?.endTimestamp.addingTimeInterval(windowSeconds)
        let nextExpiry = [overviewExpiry, chunkExpiry].compactMap { $0 }.min()
        var snapshot = WorkspaceDigestSnapshot(
            cwd: cwd, overview: suppressedSource ? nil : meta.string(1), latestChunkTimestamp: chunks.last?.endTimestamp,
            updatedAt: suppressedSource ? nil : meta.optDouble(2).map(Date.init(timeIntervalSince1970:)),
            chunks: chunks, sourceRevision: hasMeta ? Int64(meta.int(0)) : 0, nextExpiry: nextExpiry,
            hasUnverifiedSources: suppressedSource
        )
        snapshot.sourceVersions = sourceVersions.sorted { $0.key < $1.key }.map(\.value)
        return snapshot
    }

    func advanceDigestRevision(_ cwd: String) throws {
        try db.run("""
            INSERT INTO digest_workspace_revisions(cwd,revision) VALUES(?,1)
            ON CONFLICT(cwd) DO UPDATE SET revision=revision+1
            """, [cwd])
    }
}
