import Foundation
import LmuxTranscript

extension SessionIndex {
    /// Called inside the same write transaction that mutates an indexed source.
    @discardableResult
    func invalidateDigest(forSessionID id: String, fromTurn: Int? = nil, path capturedPath: String? = nil,
                          kind: DigestInvalidation.Kind = .sourceChanged) throws -> Int64 {
        let source = try digestSource(id)
        let chunkCwds = try db.prepare("""
            SELECT DISTINCT cwd FROM session_digest_chunks WHERE session_id=? AND end_turn>=?
            """)
        let boundary = fromTurn ?? 1
        try chunkCwds.bind([id, boundary])
        var cwds = Set<String>()
        let sourceCwd = Self.indexedDigestCwd(raw: source?.cwd, stored: source?.digestCwd)
        if !sourceCwd.isEmpty { cwds.insert(sourceCwd) }
        while try chunkCwds.step() {
            // These keys were canonicalized when written. Preserve the original key
            // even if a symlink or directory has changed since the chunk was created.
            if let cwd = chunkCwds.string(0) { cwds.insert(cwd) }
        }
        try db.run("DELETE FROM session_digest_chunks WHERE session_id=? AND end_turn>=?", [id, boundary])
        for cwd in cwds.sorted() {
            try db.run("DELETE FROM workspace_digest_cache WHERE cwd=?", [cwd])
            try advanceDigestRevision(cwd)
        }
        try db.run("""
            INSERT INTO digest_session_generations(session_id,generation) VALUES(?,1)
            ON CONFLICT(session_id) DO UPDATE SET generation=generation+1
            """, [id])
        try publishDigestInvalidation(sessionID: id, path: capturedPath ?? source?.path, cwds: cwds, kind: kind)
        return try digestGeneration(id)
    }

    private func publishDigestInvalidation(sessionID: String, path: String?, cwds: Set<String>,
                                           kind: DigestInvalidation.Kind) throws {
        try db.run("INSERT INTO digest_invalidations(session_id,path,cwds,kind) VALUES(?,?,?,?)",
                   [sessionID, path, try JSONEncoder().encode(cwds.sorted()), kind.rawValue])
    }

    func digestGeneration(_ id: String) throws -> Int64 {
        let query = try db.prepare("SELECT generation FROM digest_session_generations WHERE session_id=?")
        try query.bind([id])
        return try query.step() ? Int64(query.int(0)) : 0
    }

    public func latestDigestInvalidationID() throws -> Int64 {
        let query = try db.prepare("SELECT COALESCE(MAX(id), 0) FROM digest_invalidations")
        return try query.step() ? Int64(query.int(0)) : 0
    }

    public func digestInvalidations(after cursor: Int64) throws -> [DigestInvalidation] {
        let query = try db.prepare("SELECT id, session_id, path, cwds, kind FROM digest_invalidations WHERE id>? ORDER BY id")
        try query.bind([cursor])
        var events: [DigestInvalidation] = []
        while try query.step() {
            let cwds = try JSONDecoder().decode([String].self, from: query.data(3) ?? Data())
            let kind = query.string(4).flatMap(DigestInvalidation.Kind.init(rawValue:)) ?? .sourceChanged
            events.append(DigestInvalidation(id: Int64(query.int(0)), sessionID: query.string(1) ?? "",
                                             path: query.string(2), cwds: Set(cwds), kind: kind))
        }
        return events
    }

    public func canReadAskTranscript(sessionID: String, path: String) throws -> Bool {
        try askTranscriptAccess(sessionID: sessionID, path: path) != .blocked
    }

    public func askTranscriptAccess(sessionID: String, path: String) throws -> AskTranscriptAccess {
        let canonicalPath = canonicalDigestCwd(path)
        guard !canonicalPath.isEmpty else { return .blocked }
        return try db.readTransaction {
            if try hasDigestRewind(sessionID) { return .blocked }
            if let source = try digestSource(sessionID) {
                guard !source.hidden, !source.missing, source.size >= 0, canonicalDigestCwd(source.path) == canonicalPath else {
                    return .blocked
                }
                // Detect a replacement before the helper has published a new source identity.
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                      let inode = (attributes[.systemFileNumber] as? NSNumber)?.intValue,
                      source.inode == 0 || inode == source.inode else { return .blocked }
            } else {
                let removed = try db.prepare("SELECT path FROM digest_transcript_tombstones WHERE session_id=?")
                try removed.bind([sessionID])
                while try removed.step() {
                    // Older SQLite writers record the indexed path verbatim.
                    if let path = removed.string(0), path == canonicalPath || canonicalDigestCwd(path) == canonicalPath {
                        return .blocked
                    }
                }
            }
            // Keep the restriction across relocations. Titles and pane tools lack branch provenance.
            let restricted = try db.prepare("SELECT 1 FROM digest_ask_branch_restrictions WHERE session_id=? LIMIT 1")
            try restricted.bind([sessionID])
            return try restricted.step() ? .effectiveTurnsOnly : .unrestricted
        }
    }

    public func prepareDigestRewind(sessionID: String, fromTurnUUID: String,
                                    transcriptBaseline: DigestTranscriptBaseline? = nil) throws -> Int64 {
        try db.transaction {
            let source = try digestSource(sessionID)
            let path = transcriptBaseline?.path ?? source?.path
            let indexed = try indexedDigestTurnUUIDs(sessionID)
            let samePath = path.map(canonicalDigestCwd) == source.map { canonicalDigestCwd($0.path) }
            let indexedBoundary = samePath ? indexed.firstIndex(of: fromTurnUUID) : nil
            let capturedBoundary = transcriptBaseline?.turnUUIDs.firstIndex(of: fromTurnUUID)
            var forbidden = Set<String>()
            if let boundary = indexedBoundary { forbidden.formUnion(indexed[boundary...]) }
            if let baseline = transcriptBaseline, let boundary = capturedBoundary {
                forbidden.formUnion(baseline.turnUUIDs[boundary...])
            }
            let generation = try invalidateDigest(forSessionID: sessionID, fromTurn: indexedBoundary.map { $0 + 1 },
                                                  path: path, kind: .rewindPrepared)
            let oldSuffix = forbidden.isEmpty ? nil : try JSONEncoder().encode(forbidden.sorted())
            try db.run("""
                INSERT INTO digest_rewinds(session_id,generation,path,target_uuid,forbidden_turns) VALUES(?,?,?,?,?)
                """, [sessionID, generation, path.map(canonicalDigestCwd), fromTurnUUID, oldSuffix])
            return generation
        }
    }

    public func cancelDigestRewind(sessionID: String, generation: Int64) throws {
        try db.transaction {
            let query = try db.prepare("SELECT path FROM digest_rewinds WHERE session_id=? AND generation=?")
            try query.bind([sessionID, generation])
            guard try query.step() else { return }
            let path = query.string(0)
            try db.run("DELETE FROM digest_rewinds WHERE session_id=? AND generation=?", [sessionID, generation])
            guard try !hasDigestRewind(sessionID) else { return }
            try publishDigestInvalidation(sessionID: sessionID, path: path, cwds: [], kind: .rewindCanceled)
        }
    }

    func hasDigestRewind(_ id: String) throws -> Bool {
        let query = try db.prepare("SELECT 1 FROM digest_rewinds WHERE session_id=? LIMIT 1")
        try query.bind([id])
        return try query.step()
    }

    /// A full parse can prove the effective branch excludes the removed suffix. Its raw bytes
    /// may still contain that suffix. If preparation caught an unknown target without a
    /// baseline, first observe that target on the effective branch before inferring progress.
    func reconcileDigestRewinds(_ file: FileInfo, parsed: Parsed) throws {
        let query = try db.prepare("""
            SELECT generation,path,target_uuid,forbidden_turns FROM digest_rewinds WHERE session_id=?
            """)
        try query.bind([file.id])
        guard try query.step() else { return }
        guard file.size == parsed.indexedBytes, file.stillMatchesSource() else { return }
        let turns = parsed.chunk.turns.map(\.uuid)
        let currentTurns = Set(turns)
        let currentPath = canonicalDigestCwd(file.url.path)
        var reconciled: [Int] = []
        var observedSuffixes: [(generation: Int, turns: [String])] = []
        repeat {
            if let storedPath = query.string(1), storedPath != currentPath { continue }
            let generation = query.int(0)
            if let data = query.data(3) {
                let oldSuffix = try JSONDecoder().decode([String].self, from: data)
                if currentTurns.isDisjoint(with: oldSuffix) { reconciled.append(generation) }
            } else if let uuid = query.string(2), let at = turns.firstIndex(of: uuid) {
                observedSuffixes.append((generation, Array(turns[at...])))
            }
        } while try query.step()
        for suffix in observedSuffixes {
            try db.run("""
                UPDATE digest_rewinds SET path=?, forbidden_turns=? WHERE session_id=? AND generation=?
                """, [currentPath, try JSONEncoder().encode(suffix.turns), file.id, suffix.generation])
        }
        guard !reconciled.isEmpty else { return }
        // Titles and pane tools can still describe a removed branch.
        try db.run("INSERT OR IGNORE INTO digest_ask_branch_restrictions(session_id,path) VALUES(?,?)",
                   [file.id, currentPath])
        for generation in reconciled {
            try db.run("DELETE FROM digest_rewinds WHERE session_id=? AND generation=?", [file.id, generation])
        }
        if try !hasDigestRewind(file.id) {
            try publishDigestInvalidation(sessionID: file.id, path: currentPath, cwds: [], kind: .rewindReconciled)
        }
    }

    func rememberRemovedDigestSource(_ id: String, path: String) throws {
        try db.run("INSERT OR IGNORE INTO digest_transcript_tombstones(session_id,path) VALUES(?,?)",
                   [id, canonicalDigestCwd(path)])
    }

    /// Detect changes to any input already offered to inference, including an unsaved tail.
    /// Full reindexing can preserve digest chunks that end before the first changed turn.
    func firstChangedDigestTurn(sessionID: String, in turns: [Transcript.Turn], startingAt start: Int = 1) throws -> Int? {
        let query = try db.prepare("""
            SELECT CAST(c.c3 AS INTEGER), t.turn_uuid, t.prompt, t.reply, t.ts
            FROM turns_fts_content c INDEXED BY digest_turn_source_session CROSS JOIN turns_fts t
            WHERE c.c2=? AND CAST(c.c3 AS INTEGER)>=? AND t.rowid=c.id
            ORDER BY CAST(c.c3 AS INTEGER)
            """)
        try query.bind([sessionID, start])
        while try query.step() {
            let indexedTurn = query.int(0)
            let offset = indexedTurn - start
            guard turns.indices.contains(offset) else { return indexedTurn }
            let turn = turns[offset]
            guard query.string(1) == turn.uuid, query.string(2) == Self.norm(turn.prompt),
                  query.string(3) == turn.assistantText.map(Self.norm), query.string(4) == turn.timestamp else {
                return indexedTurn
            }
        }
        return nil
    }

    private func indexedDigestTurnUUIDs(_ id: String) throws -> [String] {
        let query = try db.prepare("SELECT turn_uuid FROM turns_fts WHERE session_id=? ORDER BY CAST(turn AS INTEGER)")
        try query.bind([id])
        var turns: [String] = []
        while try query.step() { turns.append(query.string(0) ?? "") }
        return turns
    }

    struct DigestSource {
        let path: String
        let cwd: String?
        let digestCwd: String?
        let inode: Int
        let size: Int
        let indexedBytes: Int
        let fingerprint: Data?
        let hidden: Bool
        let missing: Bool
    }

    func digestSource(_ id: String) throws -> DigestSource? {
        let query = try db.prepare("""
            SELECT path,cwd,file_inode,file_size,indexed_bytes,tail_fp,hidden,missing,digest_cwd FROM sessions WHERE id=?
            """)
        try query.bind([id])
        guard try query.step(), let path = query.string(0) else { return nil }
        return DigestSource(path: path, cwd: query.string(1), digestCwd: query.string(8), inode: query.int(2), size: query.int(3),
                            indexedBytes: query.int(4), fingerprint: query.data(5), hidden: query.int(6) != 0,
                            missing: query.int(7) != 0)
    }
}
