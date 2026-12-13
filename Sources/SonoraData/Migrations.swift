import Foundation
import SQLite3

public enum SQLiteError: LocalizedError, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case execFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "无法打开数据库: \(msg)"
        case .prepareFailed(let msg): return "SQL 预处理失败: \(msg)"
        case .stepFailed(let msg): return "SQL 执行失败: \(msg)"
        case .execFailed(let msg): return "SQL 语句错误: \(msg)"
        }
    }
}

enum Migrations {
    static let currentVersion = 2

    static func runIfNeeded(db: OpaquePointer) throws {
        try execute(db: db, sql: "PRAGMA journal_mode = WAL;")
        try execute(db: db, sql: "PRAGMA foreign_keys = ON;")
        try execute(db: db, sql: "PRAGMA synchronous = NORMAL;")

        try execute(
            db: db,
            sql: """
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version INTEGER PRIMARY KEY
            );
            """
        )

        let existingVersion = try queryVersion(db: db)
        if existingVersion < 1 {
            try migrateV1(db: db)
            try execute(db: db, sql: "INSERT OR REPLACE INTO schema_migrations (version) VALUES (1);")
        }
        if existingVersion < 2 {
            try migrateV2(db: db)
            try execute(db: db, sql: "INSERT OR REPLACE INTO schema_migrations (version) VALUES (2);")
        }
    }

    private static func queryVersion(db: OpaquePointer) throws -> Int {
        var stmt: OpaquePointer?
        let sql = "SELECT COALESCE(MAX(version), 0) FROM schema_migrations;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int(stmt, 0))
        }
        return 0
    }

    /// All DDL statements below use `IF NOT EXISTS` so partial execution on a mid-migration crash
    /// remains safely idempotent when re-run on next launch (schema_migrations version is recorded last).
    private static func migrateV1(db: OpaquePointer) throws {
        let statements = [
            """
            CREATE TABLE IF NOT EXISTS tracks (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                album TEXT NOT NULL,
                album_artist TEXT NOT NULL,
                genre TEXT NOT NULL,
                year INTEGER,
                track_number INTEGER,
                disc_number INTEGER,
                duration REAL NOT NULL DEFAULT 0,
                source_kind TEXT NOT NULL,
                source_key TEXT NOT NULL,
                remote_id TEXT,
                file_path TEXT,
                cue_file_path TEXT,
                cue_start_time REAL,
                cue_end_time REAL,
                file_modified_at REAL,
                file_size INTEGER,
                artwork_path TEXT,
                artwork_url TEXT,
                embedded_lyrics TEXT,
                codec TEXT,
                sample_rate INTEGER,
                bit_depth INTEGER,
                bitrate_kbps INTEGER,
                available_qualities TEXT NOT NULL DEFAULT '[]',
                date_added REAL NOT NULL,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                extra_metadata TEXT NOT NULL DEFAULT '{}'
            );
            """,
            "CREATE INDEX IF NOT EXISTS idx_tracks_file_path ON tracks(file_path);",
            "CREATE INDEX IF NOT EXISTS idx_tracks_cue_file_path ON tracks(cue_file_path);",
            "CREATE INDEX IF NOT EXISTS idx_tracks_album ON tracks(album, album_artist);",
            "CREATE INDEX IF NOT EXISTS idx_tracks_artist ON tracks(artist);",
            "CREATE INDEX IF NOT EXISTS idx_tracks_date_added ON tracks(date_added DESC);",
            "CREATE INDEX IF NOT EXISTS idx_tracks_favorite ON tracks(is_favorite);",
            """
            CREATE VIRTUAL TABLE IF NOT EXISTS tracks_fts USING fts5(
                track_id UNINDEXED,
                title,
                artist,
                album,
                genre,
                tokenize='unicode61'
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS playlists (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description_text TEXT NOT NULL DEFAULT '',
                artwork_path TEXT,
                is_system INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS playlist_items (
                playlist_id TEXT NOT NULL,
                track_id TEXT NOT NULL,
                sort_order INTEGER NOT NULL,
                added_at REAL NOT NULL,
                PRIMARY KEY (playlist_id, track_id),
                FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE,
                FOREIGN KEY (track_id) REFERENCES tracks(id) ON DELETE CASCADE
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS watched_folders (
                id TEXT PRIMARY KEY,
                path TEXT NOT NULL UNIQUE,
                bookmark_data BLOB,
                last_scanned_at REAL,
                track_count INTEGER NOT NULL DEFAULT 0
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS installed_plugins (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                metadata_json TEXT NOT NULL,
                file_path TEXT NOT NULL,
                is_enabled INTEGER NOT NULL DEFAULT 1,
                is_primary_stream_source INTEGER NOT NULL DEFAULT 0,
                capabilities_json TEXT NOT NULL DEFAULT '[]',
                installed_at REAL NOT NULL,
                last_error TEXT
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS play_history (
                id TEXT PRIMARY KEY,
                track_id TEXT NOT NULL,
                played_at REAL NOT NULL,
                FOREIGN KEY (track_id) REFERENCES tracks(id) ON DELETE CASCADE
            );
            """,
            "CREATE INDEX IF NOT EXISTS idx_play_history_played_at ON play_history(played_at DESC);",
            """
            CREATE TABLE IF NOT EXISTS app_settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            """
        ]

        for sql in statements {
            try execute(db: db, sql: sql)
        }
    }

    private static func migrateV2(db: OpaquePointer) throws {
        let existingColumns = queryTableColumns(db: db, table: "playlists")
        let additions: [(String, String)] = [
            ("artwork_url", "ALTER TABLE playlists ADD COLUMN artwork_url TEXT;"),
            ("remote_source_key", "ALTER TABLE playlists ADD COLUMN remote_source_key TEXT;"),
            ("remote_playlist_id", "ALTER TABLE playlists ADD COLUMN remote_playlist_id TEXT;"),
            ("remote_share_url", "ALTER TABLE playlists ADD COLUMN remote_share_url TEXT;"),
            ("auto_sync", "ALTER TABLE playlists ADD COLUMN auto_sync INTEGER NOT NULL DEFAULT 0;"),
            ("last_synced_at", "ALTER TABLE playlists ADD COLUMN last_synced_at REAL;")
        ]
        for (column, sql) in additions where !existingColumns.contains(column) {
            try execute(db: db, sql: sql)
        }
        try execute(
            db: db,
            sql: "CREATE INDEX IF NOT EXISTS idx_playlists_remote ON playlists(remote_source_key, remote_playlist_id);"
        )
    }

    private static func queryTableColumns(db: OpaquePointer, table: String) -> Set<String> {
        var result = Set<String>()
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 1) {
                    result.insert(String(cString: cStr))
                }
            }
        }
        sqlite3_finalize(stmt)
        return result
    }

    static func execute(db: OpaquePointer, sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? errorMessage(db: db)
            sqlite3_free(errMsg)
            throw SQLiteError.execFailed(message)
        }
    }

    static func errorMessage(db: OpaquePointer) -> String {
        if let cStr = sqlite3_errmsg(db) {
            return String(cString: cStr)
        }
        return "Unknown SQLite error"
    }
}
