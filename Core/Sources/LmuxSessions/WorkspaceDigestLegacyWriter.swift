import Foundation

extension SessionIndex {
    static func migrateLegacyDigestInvalidation(_ db: SQLiteDB) throws {
        // A current writer sets this marker for its transaction. SQLite serializes writers,
        // so an older connection never observes the marker when it can modify a session.
        let installed = try db.prepare("""
            SELECT COUNT(*) FROM sqlite_master
            WHERE name IN ('digest_legacy_source_delete', 'digest_legacy_source_cwd')
            """)
        if try installed.step(), installed.int(0) == 2 { return }
        try db.transaction {
            try db.exec("""
                CREATE TABLE IF NOT EXISTS digest_source_write_guard(id INTEGER PRIMARY KEY CHECK(id=1));
                CREATE TRIGGER IF NOT EXISTS digest_legacy_source_update
                AFTER UPDATE OF hidden,missing,file_size,file_mtime,file_inode,indexed_bytes,turn_count,path,cwd ON sessions
                WHEN NOT EXISTS(SELECT 1 FROM digest_source_write_guard) BEGIN
                    \(legacyDigestInvalidation)
                END;
                CREATE TRIGGER IF NOT EXISTS digest_legacy_source_delete AFTER DELETE ON sessions
                WHEN NOT EXISTS(SELECT 1 FROM digest_source_write_guard) BEGIN
                    \(legacyDigestInvalidation)
                    INSERT OR IGNORE INTO digest_transcript_tombstones(session_id,path) VALUES(OLD.id,OLD.path);
                END;
                CREATE TRIGGER IF NOT EXISTS digest_legacy_source_cwd AFTER UPDATE OF cwd ON sessions
                WHEN NEW.cwd IS NOT OLD.cwd AND NOT EXISTS(SELECT 1 FROM digest_source_write_guard) BEGIN
                    UPDATE sessions SET digest_cwd=NULL WHERE id=NEW.id;
                END;
                """)
        }
    }

    private static let legacyDigestInvalidation = """
        INSERT INTO digest_invalidations(session_id,path,cwds)
        SELECT OLD.id,OLD.path,CAST(json_group_array(cwd) AS BLOB)
        FROM (SELECT DISTINCT cwd FROM session_digest_chunks WHERE session_id=OLD.id);
        INSERT INTO digest_workspace_revisions(cwd,revision)
        SELECT DISTINCT cwd,1 FROM session_digest_chunks WHERE session_id=OLD.id
        ON CONFLICT(cwd) DO UPDATE SET revision=revision+1;
        DELETE FROM workspace_digest_cache WHERE cwd IN
          (SELECT cwd FROM session_digest_chunks WHERE session_id=OLD.id);
        DELETE FROM session_digest_chunks WHERE session_id=OLD.id;
        INSERT INTO digest_session_generations(session_id,generation) VALUES(OLD.id,1)
        ON CONFLICT(session_id) DO UPDATE SET generation=generation+1;
        """

    func withDigestSourceWrite<T>(_ body: () throws -> T) throws -> T {
        try db.transaction {
            try db.run("INSERT INTO digest_source_write_guard(id) VALUES(1)")
            let result = try body()
            try db.run("DELETE FROM digest_source_write_guard WHERE id=1")
            return result
        }
    }
}
