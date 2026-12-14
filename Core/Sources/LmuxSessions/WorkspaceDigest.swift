import Darwin
import Foundation

/// A stable digest key, empty for a missing or relative working directory.
public func canonicalDigestCwd(_ raw: String) -> String {
    guard raw.hasPrefix("/") else { return "" }
    let url = URL(fileURLWithPath: raw).standardizedFileURL
    // Resolve the existing prefix even when the leaf directory has since been deleted.
    var prefix = url
    var suffix: [String] = []
    while prefix.path != "/", !FileManager.default.fileExists(atPath: prefix.path) {
        suffix.append(prefix.lastPathComponent)
        prefix.deleteLastPathComponent()
    }
    return suffix.reversed().reduce(prefix.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }.path
}

public struct WorkspaceDigestChunk: Sendable, Equatable, Identifiable {
    public let id: Int64
    public let sessionID: String
    public let cwd: String
    public let startTurn: Int
    public let endTurn: Int
    public let startTimestamp: Date
    public let endTimestamp: Date
    public let summary: String
    public let createdAt: Date

    public init(id: Int64, sessionID: String, cwd: String, startTurn: Int, endTurn: Int,
                startTimestamp: Date, endTimestamp: Date, summary: String, createdAt: Date) {
        self.id = id
        self.sessionID = sessionID
        self.cwd = cwd
        self.startTurn = startTurn
        self.endTurn = endTurn
        self.startTimestamp = startTimestamp
        self.endTimestamp = endTimestamp
        self.summary = summary
        self.createdAt = createdAt
    }
}

public struct WorkspaceDigestSnapshot: Sendable, Equatable {
    public let cwd: String
    public let overview: String?
    public let latestChunkTimestamp: Date?
    public let updatedAt: Date?
    public let chunks: [WorkspaceDigestChunk]
    public let sourceRevision: Int64
    public let nextExpiry: Date?
    /// At least one indexed source could not be verified at read time.
    public let hasUnverifiedSources: Bool
    var sourceVersions: [DigestSourceVersion] = []

    public init(cwd: String, overview: String? = nil, latestChunkTimestamp: Date? = nil, updatedAt: Date? = nil,
                chunks: [WorkspaceDigestChunk] = [], sourceRevision: Int64 = 0, nextExpiry: Date? = nil,
                hasUnverifiedSources: Bool = false) {
        self.cwd = cwd
        self.overview = overview
        self.latestChunkTimestamp = latestChunkTimestamp
        self.updatedAt = updatedAt
        self.chunks = chunks
        self.sourceRevision = sourceRevision
        self.nextExpiry = nextExpiry
        self.hasUnverifiedSources = hasUnverifiedSources
    }

    /// Cached snapshots can be checked without waiting for History or opening SQLite.
    public var hasCurrentSources: Bool { sourceVersions.allSatisfy { $0.isCurrent } }

    public func isCurrent(at date: Date = Date()) -> Bool {
        (nextExpiry.map { $0 > date } ?? true) && hasCurrentSources
    }

    public var overviewWorkKey: DigestOverviewKey { DigestOverviewKey(cwd: cwd, sourceRevision: sourceRevision) }
}

struct DigestSourceVersion: Sendable, Equatable {
    let path: String
    let inode: Int
    let size: Int
    let changeTime: String

    var isCurrent: Bool {
        var source = stat()
        return lstat(path, &source) == 0 && source.st_mode & S_IFMT == S_IFREG
            && Int(source.st_ino) == inode && Int(source.st_size) == size
            && SessionIndex.FileInfo.changeTime(of: source) == changeTime
    }
}

public struct DigestTurnInput: Sendable, Equatable {
    public let turn: Int
    public let prompt: String
    public let reply: String
    public let timestamp: Date?

    public init(turn: Int, prompt: String, reply: String, timestamp: Date?) {
        self.turn = turn
        self.prompt = prompt
        self.reply = reply
        self.timestamp = timestamp
    }
}

public struct PendingDigestBatch: Sendable, Equatable {
    public let sessionID: String
    public let cwd: String
    public let startTurn: Int
    public let endTurn: Int
    public let startTimestamp: Date
    public let endTimestamp: Date
    public let turns: [DigestTurnInput]
    public let sourceGeneration: Int64

    public init(sessionID: String, cwd: String, startTurn: Int, endTurn: Int,
                startTimestamp: Date, endTimestamp: Date, turns: [DigestTurnInput], sourceGeneration: Int64 = 0) {
        self.sessionID = sessionID
        self.cwd = cwd
        self.startTurn = startTurn
        self.endTurn = endTurn
        self.startTimestamp = startTimestamp
        self.endTimestamp = endTimestamp
        self.turns = turns
        self.sourceGeneration = sourceGeneration
    }

    public var key: DigestBatchKey {
        DigestBatchKey(sessionID: sessionID, sourceGeneration: sourceGeneration, startTurn: startTurn, endTurn: endTurn)
    }
}

public struct DigestBatchKey: Sendable, Hashable {
    public let sessionID: String
    public let sourceGeneration: Int64
    public let startTurn: Int
    public let endTurn: Int

    public init(sessionID: String, sourceGeneration: Int64, startTurn: Int, endTurn: Int) {
        self.sessionID = sessionID
        self.sourceGeneration = sourceGeneration
        self.startTurn = startTurn
        self.endTurn = endTurn
    }
}

public struct DigestOverviewKey: Sendable, Hashable {
    public let cwd: String
    public let sourceRevision: Int64

    public init(cwd: String, sourceRevision: Int64) {
        self.cwd = cwd
        self.sourceRevision = sourceRevision
    }
}

public struct DigestInvalidation: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case sourceChanged
        case rewindPrepared
        case rewindCanceled
        case rewindReconciled
    }

    public let id: Int64
    public let sessionID: String
    public let path: String?
    public let cwds: Set<String>
    public let kind: Kind

    public init(id: Int64, sessionID: String, path: String?, cwds: Set<String>, kind: Kind = .sourceChanged) {
        self.id = id
        self.sessionID = sessionID
        self.path = path
        self.cwds = cwds
        self.kind = kind
    }
}

/// The transcript identity and effective turn order captured before sending a rewind key.
public struct DigestTranscriptBaseline: Sendable, Equatable {
    public let path: String
    public let turnUUIDs: [String]

    public init(path: String, turnUUIDs: [String]) {
        self.path = path
        self.turnUUIDs = turnUUIDs
    }
}

public enum AskTranscriptAccess: Sendable, Equatable {
    case blocked
    /// Effective turns are safe to read. Whole-file titles and pane tool arguments lack branch provenance.
    case effectiveTurnsOnly
    case unrestricted
}

extension SessionIndex {
    static let digestWindow: TimeInterval = 3 * 60 * 60

    /// Older rows without a captured key can use their literal path. Resolving an
    /// arbitrary alias here could attach previously indexed turns to a new target.
    static func indexedDigestCwd(raw: String?, stored: String?) -> String {
        if let stored { return stored }
        guard let raw, raw.hasPrefix("/") else { return "" }
        return URL(fileURLWithPath: raw).standardizedFileURL.path
    }

    static func currentDigestCwd(raw: String?, stored: String?) -> String {
        let indexed = indexedDigestCwd(raw: raw, stored: stored)
        guard !indexed.isEmpty, let raw, canonicalDigestCwd(raw) == indexed else { return "" }
        return indexed
    }

    static func migrateDigestWorkspaceKeys(_ db: SQLiteDB) throws {
        func hasKeyColumn() throws -> Bool {
            let query = try db.prepare("SELECT 1 FROM pragma_table_info('sessions') WHERE name='digest_cwd'")
            return try query.step()
        }
        guard try !hasKeyColumn() else { return }
        try db.transaction {
            guard try !hasKeyColumn() else { return }
            try db.exec("""
                ALTER TABLE sessions ADD COLUMN digest_cwd TEXT;
                UPDATE sessions SET digest_cwd=(
                  SELECT CASE WHEN MIN(cwd)=MAX(cwd) THEN MIN(cwd) ELSE '' END
                  FROM session_digest_chunks WHERE session_id=sessions.id
                ) WHERE id IN (SELECT session_id FROM session_digest_chunks);
                """)
        }
    }

    static func migrateDigestInvalidationKind(_ db: SQLiteDB) throws {
        func hasKindColumn() throws -> Bool {
            try db.prepare("SELECT 1 FROM pragma_table_info('digest_invalidations') WHERE name='kind'").step()
        }
        guard try !hasKindColumn() else { return }
        try db.transaction {
            guard try !hasKindColumn() else { return }
            try db.exec("ALTER TABLE digest_invalidations ADD COLUMN kind TEXT NOT NULL DEFAULT 'sourceChanged'")
        }
    }

    static let digestSchema = """
    CREATE TABLE IF NOT EXISTS session_digest_chunks(
      id INTEGER PRIMARY KEY,
      session_id TEXT NOT NULL,
      cwd TEXT NOT NULL,
      start_turn INTEGER NOT NULL,
      end_turn INTEGER NOT NULL,
      start_ts REAL NOT NULL,
      end_ts REAL NOT NULL,
      summary TEXT NOT NULL,
      created_at REAL NOT NULL,
      UNIQUE(session_id, start_turn, end_turn)
    );
    CREATE INDEX IF NOT EXISTS idx_digest_chunks_cwd_time ON session_digest_chunks(cwd, end_ts DESC);
    CREATE INDEX IF NOT EXISTS idx_digest_chunks_session ON session_digest_chunks(session_id, end_turn);
    CREATE TABLE IF NOT EXISTS workspace_digest_cache(
      cwd TEXT PRIMARY KEY,
      overview TEXT NOT NULL,
      source_revision INTEGER NOT NULL,
      earliest_input_end REAL NOT NULL,
      latest_chunk_ts REAL NOT NULL,
      updated_at REAL NOT NULL
    );
    CREATE TABLE IF NOT EXISTS digest_session_generations(
      session_id TEXT PRIMARY KEY,
      generation INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS digest_workspace_revisions(
      cwd TEXT PRIMARY KEY,
      revision INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS digest_invalidations(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      session_id TEXT NOT NULL,
      path TEXT,
      cwds BLOB NOT NULL,
      kind TEXT NOT NULL DEFAULT 'sourceChanged'
    );
    CREATE TABLE IF NOT EXISTS digest_transcript_tombstones(
      session_id TEXT NOT NULL,
      path TEXT NOT NULL,
      PRIMARY KEY(session_id, path)
    );
    CREATE TABLE IF NOT EXISTS digest_rewinds(
      session_id TEXT NOT NULL,
      generation INTEGER NOT NULL,
      path TEXT,
      target_uuid TEXT NOT NULL,
      forbidden_turns BLOB,
      PRIMARY KEY(session_id, generation)
    );
    CREATE TABLE IF NOT EXISTS digest_ask_branch_restrictions(
      session_id TEXT NOT NULL,
      path TEXT NOT NULL,
      PRIMARY KEY(session_id, path)
    );
    """
}
