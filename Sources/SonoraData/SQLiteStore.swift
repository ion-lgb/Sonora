import Foundation
import SQLite3
import SonoraCore

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private final class SQLiteHandleBox: @unchecked Sendable {
    var handle: OpaquePointer?

    init(_ handle: OpaquePointer?) {
        self.handle = handle
    }

    deinit {
        if let handle {
            sqlite3_close_v2(handle)
        }
    }
}

public actor SQLiteStore {
    private let handleBox: SQLiteHandleBox
    public let databaseURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public static func defaultDatabaseURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = appSupport.appendingPathComponent("Sonora", isDirectory: true)
        return dir.appendingPathComponent("sonora.sqlite")
    }

    public init(databaseURL: URL? = nil) throws {
        if let databaseURL {
            self.databaseURL = databaseURL
        } else {
            let url = Self.defaultDatabaseURL()
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            self.databaseURL = url
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(self.databaseURL.path, &handle, flags, nil) != SQLITE_OK {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
            if let handle { sqlite3_close_v2(handle) }
            throw SQLiteError.openFailed(msg)
        }
        guard let opened = handle else {
            throw SQLiteError.openFailed("Database handle is nil")
        }
        self.handleBox = SQLiteHandleBox(opened)
        try Migrations.runIfNeeded(db: opened)
    }

    private func requireDB() throws -> OpaquePointer {
        guard let db = handleBox.handle else {
            throw SQLiteError.openFailed("Database closed")
        }
        return db
    }

    // MARK: - Tracks

    public func upsertTracks(_ tracks: [Track]) throws {
        guard !tracks.isEmpty else { return }
        let db = try requireDB()
        try Migrations.execute(db: db, sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            try upsertTracksInTransaction(tracks, db: db)
            try Migrations.execute(db: db, sql: "COMMIT;")
        } catch {
            try? Migrations.execute(db: db, sql: "ROLLBACK;")
            throw error
        }
    }

    private func upsertTracksInTransaction(_ tracks: [Track], db: OpaquePointer) throws {
        guard !tracks.isEmpty else { return }
        let trackSQL = """
        INSERT INTO tracks (
            id, title, artist, album, album_artist, genre, year, track_number, disc_number,
            duration, source_kind, source_key, remote_id, file_path, cue_file_path,
            cue_start_time, cue_end_time, file_modified_at, file_size, artwork_path, artwork_url,
            embedded_lyrics, codec, sample_rate, bit_depth, bitrate_kbps,
            available_qualities, date_added, is_favorite, extra_metadata
        ) VALUES (
            ?, ?, ?, ?, ?, ?, ?, ?, ?,
            ?, ?, ?, ?, ?, ?,
            ?, ?, ?, ?, ?, ?,
            ?, ?, ?, ?, ?,
            ?, ?, ?, ?
        )
        ON CONFLICT(id) DO UPDATE SET
            title = excluded.title,
            artist = excluded.artist,
            album = excluded.album,
            album_artist = excluded.album_artist,
            genre = excluded.genre,
            year = excluded.year,
            track_number = excluded.track_number,
            disc_number = excluded.disc_number,
            duration = excluded.duration,
            source_kind = excluded.source_kind,
            source_key = excluded.source_key,
            remote_id = excluded.remote_id,
            file_path = excluded.file_path,
            cue_file_path = excluded.cue_file_path,
            cue_start_time = excluded.cue_start_time,
            cue_end_time = excluded.cue_end_time,
            file_modified_at = excluded.file_modified_at,
            file_size = excluded.file_size,
            artwork_path = COALESCE(excluded.artwork_path, tracks.artwork_path),
            artwork_url = COALESCE(excluded.artwork_url, tracks.artwork_url),
            embedded_lyrics = COALESCE(excluded.embedded_lyrics, tracks.embedded_lyrics),
            codec = excluded.codec,
            sample_rate = excluded.sample_rate,
            bit_depth = excluded.bit_depth,
            bitrate_kbps = excluded.bitrate_kbps,
            available_qualities = excluded.available_qualities,
            extra_metadata = excluded.extra_metadata;
        """

        let deleteFtsSQL = "DELETE FROM tracks_fts WHERE track_id = ?;"
        let insertFtsSQL = "INSERT INTO tracks_fts (track_id, title, artist, album, genre) VALUES (?, ?, ?, ?, ?);"

        var trackStmt: OpaquePointer?
        var deleteFtsStmt: OpaquePointer?
        var insertFtsStmt: OpaquePointer?

        guard sqlite3_prepare_v2(db, trackSQL, -1, &trackStmt, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, deleteFtsSQL, -1, &deleteFtsStmt, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, insertFtsSQL, -1, &insertFtsStmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer {
            sqlite3_finalize(trackStmt)
            sqlite3_finalize(deleteFtsStmt)
            sqlite3_finalize(insertFtsStmt)
        }

        for track in tracks {
            sqlite3_reset(trackStmt)
            sqlite3_clear_bindings(trackStmt)

            let qualitiesData = try encoder.encode(track.availableQualities)
            let qualitiesJson = String(data: qualitiesData, encoding: .utf8) ?? "[]"
            let extraData = try encoder.encode(track.extraMetadata)
            let extraJson = String(data: extraData, encoding: .utf8) ?? "{}"

            bindText(trackStmt, 1, track.id)
            bindText(trackStmt, 2, track.title)
            bindText(trackStmt, 3, track.artist)
            bindText(trackStmt, 4, track.album)
            bindText(trackStmt, 5, track.albumArtist)
            bindText(trackStmt, 6, track.genre)
            bindOptionalInt(trackStmt, 7, track.year)
            bindOptionalInt(trackStmt, 8, track.trackNumber)
            bindOptionalInt(trackStmt, 9, track.discNumber)
            sqlite3_bind_double(trackStmt, 10, track.duration)
            bindText(trackStmt, 11, track.sourceKind.rawValue)
            bindText(trackStmt, 12, track.sourceKey)
            bindOptionalText(trackStmt, 13, track.remoteId)
            bindOptionalText(trackStmt, 14, track.filePath)
            bindOptionalText(trackStmt, 15, track.cueFilePath)
            bindOptionalDouble(trackStmt, 16, track.cueStartTime)
            bindOptionalDouble(trackStmt, 17, track.cueEndTime)
            bindOptionalDouble(trackStmt, 18, track.fileModifiedAt?.timeIntervalSince1970)
            bindOptionalInt64(trackStmt, 19, track.fileSize)
            bindOptionalText(trackStmt, 20, track.artworkPath)
            bindOptionalText(trackStmt, 21, track.artworkURL)
            bindOptionalText(trackStmt, 22, track.embeddedLyrics)
            bindOptionalText(trackStmt, 23, track.codec)
            bindOptionalInt(trackStmt, 24, track.sampleRate)
            bindOptionalInt(trackStmt, 25, track.bitDepth)
            bindOptionalInt(trackStmt, 26, track.bitrateKbps)
            bindText(trackStmt, 27, qualitiesJson)
            sqlite3_bind_double(trackStmt, 28, track.dateAdded.timeIntervalSince1970)
            sqlite3_bind_int(trackStmt, 29, track.isFavorite ? 1 : 0)
            bindText(trackStmt, 30, extraJson)

            guard sqlite3_step(trackStmt) == SQLITE_DONE else {
                throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
            }

            sqlite3_reset(deleteFtsStmt)
            sqlite3_clear_bindings(deleteFtsStmt)
            bindText(deleteFtsStmt, 1, track.id)
            guard sqlite3_step(deleteFtsStmt) == SQLITE_DONE else {
                throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
            }

            sqlite3_reset(insertFtsStmt)
            sqlite3_clear_bindings(insertFtsStmt)
            bindText(insertFtsStmt, 1, track.id)
            bindText(insertFtsStmt, 2, track.title)
            bindText(insertFtsStmt, 3, track.artist)
            bindText(insertFtsStmt, 4, track.album)
            bindText(insertFtsStmt, 5, track.genre)
            guard sqlite3_step(insertFtsStmt) == SQLITE_DONE else {
                throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
            }
        }
    }

    public func fetchAllTracks(sourceKinds: [TrackSourceKind]? = nil) throws -> [Track] {
        let db = try requireDB()
        var sql = "SELECT * FROM tracks"
        if let sourceKinds, !sourceKinds.isEmpty {
            let placeholders = sourceKinds.map { _ in "?" }.joined(separator: ", ")
            sql += " WHERE source_kind IN (\(placeholders))"
        }
        sql += " ORDER BY date_added DESC, album ASC, COALESCE(disc_number, 1) ASC, COALESCE(track_number, 9999) ASC, title ASC;"

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }

        if let sourceKinds {
            for (idx, kind) in sourceKinds.enumerated() {
                bindText(stmt, Int32(idx + 1), kind.rawValue)
            }
        }

        return try readTracks(from: stmt)
    }

    public func fetchTrack(id: String) throws -> Track? {
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT * FROM tracks WHERE id = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        return try readTracks(from: stmt).first
    }

    public func searchTracks(query: String, limit: Int = 200) throws -> [Track] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return try fetchAllTracks()
        }
        let db = try requireDB()

        let sanitizedTerms = trimmed
            .split(whereSeparator: { $0.isWhitespace })
            .map { term -> String in
                let escaped = String(term).replacingOccurrences(of: "\"", with: "\"\"")
                return "\"\(escaped)\"*"
            }
            .joined(separator: " ")

        // Primary fast path: use FTS5 index without forcing a full-table LIKE scan
        let ftsSQL = """
        SELECT DISTINCT t.* FROM tracks t
        WHERE t.id IN (
            SELECT track_id FROM tracks_fts WHERE tracks_fts MATCH ?
        )
        ORDER BY t.date_added DESC, t.title ASC
        LIMIT ?;
        """

        var ftsStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, ftsSQL, -1, &ftsStmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(ftsStmt) }

        bindText(ftsStmt, 1, sanitizedTerms.isEmpty ? "\"\(trimmed)\"*" : sanitizedTerms)
        sqlite3_bind_int(ftsStmt, 2, Int32(limit))

        let ftsResults = try readTracks(from: ftsStmt)
        if !ftsResults.isEmpty {
            return ftsResults
        }

        // Bounded LIKE fallback for mid-word CJK or symbol substrings not tokenized by FTS5
        let likePattern = "%\(trimmed)%"
        let likeSQL = """
        SELECT * FROM tracks
        WHERE title LIKE ? COLLATE NOCASE
           OR artist LIKE ? COLLATE NOCASE
           OR album LIKE ? COLLATE NOCASE
           OR genre LIKE ? COLLATE NOCASE
        ORDER BY date_added DESC, title ASC
        LIMIT ?;
        """

        var likeStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, likeSQL, -1, &likeStmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(likeStmt) }

        bindText(likeStmt, 1, likePattern)
        bindText(likeStmt, 2, likePattern)
        bindText(likeStmt, 3, likePattern)
        bindText(likeStmt, 4, likePattern)
        sqlite3_bind_int(likeStmt, 5, Int32(limit))

        return try readTracks(from: likeStmt)
    }

    public func deleteTracks(withIds ids: [String]) throws {
        guard !ids.isEmpty else { return }
        let db = try requireDB()
        let placeholders = ids.map { _ in "?" }.joined(separator: ", ")

        try Migrations.execute(db: db, sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            let ftsSql = "DELETE FROM tracks_fts WHERE track_id IN (\(placeholders));"
            var ftsStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, ftsSql, -1, &ftsStmt, nil) == SQLITE_OK else {
                throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
            }
            defer { sqlite3_finalize(ftsStmt) }
            for (i, id) in ids.enumerated() {
                bindText(ftsStmt, Int32(i + 1), id)
            }
            guard sqlite3_step(ftsStmt) == SQLITE_DONE else {
                throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
            }

            let sql = "DELETE FROM tracks WHERE id IN (\(placeholders));"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
            }
            defer { sqlite3_finalize(stmt) }
            for (i, id) in ids.enumerated() {
                bindText(stmt, Int32(i + 1), id)
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
            }

            try Migrations.execute(db: db, sql: "COMMIT;")
        } catch {
            try? Migrations.execute(db: db, sql: "ROLLBACK;")
            throw error
        }
    }

    public func deleteLocalTracks(inFolder folderPath: String) throws {
        let normalized = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
        let db = try requireDB()
        let selectSQL = "SELECT id FROM tracks WHERE source_kind IN ('local', 'cue') AND (file_path LIKE ? OR cue_file_path LIKE ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, selectSQL, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, normalized + "%")
        bindText(stmt, 2, normalized + "%")

        var ids: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cStr = sqlite3_column_text(stmt, 0) {
                ids.append(String(cString: cStr))
            }
        }
        try deleteTracks(withIds: ids)
    }

    public func fetchFavoriteTracks() throws -> [Track] {
        let db = try requireDB()
        let sql = "SELECT * FROM tracks WHERE is_favorite = 1 ORDER BY date_added DESC, title ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        return try readTracks(from: stmt)
    }

    public func toggleFavorite(trackId: String) throws -> Bool {
        let db = try requireDB()
        let current = try fetchTrack(id: trackId)?.isFavorite ?? false
        let next = !current

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE tracks SET is_favorite = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, next ? 1 : 0)
        bindText(stmt, 2, trackId)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
        return next
    }

    // MARK: - Playlists

    public func createPlaylist(
        name: String,
        descriptionText: String = "",
        artworkURL: String? = nil,
        remoteSourceKey: String? = nil,
        remotePlaylistId: String? = nil,
        remoteShareURL: String? = nil,
        autoSync: Bool = false,
        lastSyncedAt: Date? = nil
    ) throws -> Playlist {
        let db = try requireDB()
        let now = Date()
        let playlist = Playlist(
            id: UUID().uuidString,
            name: name,
            descriptionText: descriptionText,
            artworkURL: artworkURL,
            createdAt: now,
            updatedAt: now,
            trackCount: 0,
            remoteSourceKey: remoteSourceKey,
            remotePlaylistId: remotePlaylistId,
            remoteShareURL: remoteShareURL,
            autoSync: autoSync,
            lastSyncedAt: lastSyncedAt
        )

        var stmt: OpaquePointer?
        let sql = """
        INSERT INTO playlists (
            id, name, description_text, artwork_path, artwork_url, is_system,
            created_at, updated_at, remote_source_key, remote_playlist_id,
            remote_share_url, auto_sync, last_synced_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, playlist.id)
        bindText(stmt, 2, playlist.name)
        bindText(stmt, 3, playlist.descriptionText)
        bindOptionalText(stmt, 4, playlist.artworkPath)
        bindOptionalText(stmt, 5, playlist.artworkURL)
        sqlite3_bind_int(stmt, 6, 0)
        sqlite3_bind_double(stmt, 7, playlist.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 8, playlist.updatedAt.timeIntervalSince1970)
        bindOptionalText(stmt, 9, playlist.remoteSourceKey)
        bindOptionalText(stmt, 10, playlist.remotePlaylistId)
        bindOptionalText(stmt, 11, playlist.remoteShareURL)
        sqlite3_bind_int(stmt, 12, playlist.autoSync ? 1 : 0)
        bindOptionalDouble(stmt, 13, playlist.lastSyncedAt?.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
        return playlist
    }

    public func upsertRemotePlaylist(
        remoteSourceKey: String,
        remotePlaylistId: String,
        remoteShareURL: String?,
        name: String,
        descriptionText: String,
        artworkURL: String?,
        autoSync: Bool,
        tracks: [Track]
    ) throws -> Playlist {
        let normalizedSource = remoteSourceKey.lowercased()
        let existing = try fetchPlaylists().first {
            $0.remoteSourceKey?.lowercased() == normalizedSource && $0.remotePlaylistId == remotePlaylistId
        }
        let targetId: String
        if let existing {
            targetId = existing.id
            try setPlaylistAutoSync(id: targetId, enabled: autoSync)
            if let remoteShareURL, !remoteShareURL.isEmpty {
                let db = try requireDB()
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "UPDATE playlists SET remote_share_url = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                    bindText(stmt, 1, remoteShareURL)
                    bindText(stmt, 2, targetId)
                    _ = sqlite3_step(stmt)
                    sqlite3_finalize(stmt)
                }
            }
        } else {
            let created = try createPlaylist(
                name: name,
                descriptionText: descriptionText,
                artworkURL: artworkURL,
                remoteSourceKey: normalizedSource,
                remotePlaylistId: remotePlaylistId,
                remoteShareURL: remoteShareURL,
                autoSync: autoSync,
                lastSyncedAt: Date()
            )
            targetId = created.id
        }

        return try replacePlaylistTracks(
            playlistId: targetId,
            name: name,
            descriptionText: descriptionText,
            artworkURL: artworkURL,
            tracks: tracks,
            markSyncedNow: true
        )
    }

    public func replacePlaylistTracks(
        playlistId: String,
        name: String? = nil,
        descriptionText: String? = nil,
        artworkURL: String? = nil,
        tracks: [Track],
        markSyncedNow: Bool = true
    ) throws -> Playlist {
        let db = try requireDB()
        let now = Date()
        let nowTS = now.timeIntervalSince1970

        try Migrations.execute(db: db, sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            if !tracks.isEmpty {
                try upsertTracksInTransaction(tracks, db: db)
            }
            var delStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM playlist_items WHERE playlist_id = ?;", -1, &delStmt, nil) == SQLITE_OK else {
                throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
            }
            defer { sqlite3_finalize(delStmt) }
            bindText(delStmt, 1, playlistId)
            guard sqlite3_step(delStmt) == SQLITE_DONE else {
                throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
            }

            if !tracks.isEmpty {
                var insStmt: OpaquePointer?
                let insSQL = "INSERT OR IGNORE INTO playlist_items (playlist_id, track_id, sort_order, added_at) VALUES (?, ?, ?, ?);"
                guard sqlite3_prepare_v2(db, insSQL, -1, &insStmt, nil) == SQLITE_OK else {
                    throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
                }
                defer { sqlite3_finalize(insStmt) }

                for (idx, track) in tracks.enumerated() {
                    sqlite3_reset(insStmt)
                    sqlite3_clear_bindings(insStmt)
                    bindText(insStmt, 1, playlistId)
                    bindText(insStmt, 2, track.id)
                    sqlite3_bind_int(insStmt, 3, Int32(idx))
                    sqlite3_bind_double(insStmt, 4, nowTS)
                    guard sqlite3_step(insStmt) == SQLITE_DONE else {
                        throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
                    }
                }
            }

            var updStmt: OpaquePointer?
            let updSQL = """
            UPDATE playlists
            SET name = COALESCE(NULLIF(?, ''), name),
                description_text = COALESCE(?, description_text),
                artwork_url = COALESCE(NULLIF(?, ''), artwork_url),
                updated_at = ?,
                last_synced_at = CASE WHEN ? = 1 THEN ? ELSE last_synced_at END
            WHERE id = ?;
            """
            guard sqlite3_prepare_v2(db, updSQL, -1, &updStmt, nil) == SQLITE_OK else {
                throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
            }
            defer { sqlite3_finalize(updStmt) }
            bindOptionalText(updStmt, 1, name)
            bindOptionalText(updStmt, 2, descriptionText)
            bindOptionalText(updStmt, 3, artworkURL)
            sqlite3_bind_double(updStmt, 4, nowTS)
            sqlite3_bind_int(updStmt, 5, markSyncedNow ? 1 : 0)
            sqlite3_bind_double(updStmt, 6, nowTS)
            bindText(updStmt, 7, playlistId)
            guard sqlite3_step(updStmt) == SQLITE_DONE else {
                throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
            }

            try Migrations.execute(db: db, sql: "COMMIT;")
        } catch {
            try? Migrations.execute(db: db, sql: "ROLLBACK;")
            throw error
        }

        if let updated = try fetchPlaylists().first(where: { $0.id == playlistId }) {
            return updated
        }
        return Playlist(id: playlistId, name: name ?? "播放列表", trackCount: tracks.count, lastSyncedAt: now)
    }

    public func setPlaylistAutoSync(id: String, enabled: Bool) throws {
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE playlists SET auto_sync = ?, updated_at = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, enabled ? 1 : 0)
        sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)
        bindText(stmt, 3, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
    }

    public func renamePlaylist(id: String, name: String) throws {
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE playlists SET name = ?, updated_at = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, name)
        sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)
        bindText(stmt, 3, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
    }

    public func deletePlaylist(id: String) throws {
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM playlists WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
    }

    public func fetchPlaylists() throws -> [Playlist] {
        let db = try requireDB()
        let sql = """
        SELECT p.id, p.name, p.description_text, p.artwork_path, p.artwork_url, p.is_system,
               p.created_at, p.updated_at,
               (SELECT COUNT(*) FROM playlist_items pi WHERE pi.playlist_id = p.id) AS track_count,
               p.remote_source_key, p.remote_playlist_id, p.remote_share_url, p.auto_sync, p.last_synced_at
        FROM playlists p
        ORDER BY p.created_at ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }

        var playlists: [Playlist] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            playlists.append(
                Playlist(
                    id: columnText(stmt, 0) ?? "",
                    name: columnText(stmt, 1) ?? "",
                    descriptionText: columnText(stmt, 2) ?? "",
                    artworkPath: columnText(stmt, 3),
                    artworkURL: columnText(stmt, 4),
                    isSystem: sqlite3_column_int(stmt, 5) != 0,
                    createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6)),
                    updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7)),
                    trackCount: Int(sqlite3_column_int(stmt, 8)),
                    remoteSourceKey: columnText(stmt, 9),
                    remotePlaylistId: columnText(stmt, 10),
                    remoteShareURL: columnText(stmt, 11),
                    autoSync: sqlite3_column_int(stmt, 12) != 0,
                    lastSyncedAt: columnOptionalDouble(stmt, 13).map { Date(timeIntervalSince1970: $0) }
                )
            )
        }
        return playlists
    }

    public func addTracksToPlaylist(playlistId: String, tracks: [Track]) throws {
        guard !tracks.isEmpty else { return }
        try upsertTracks(tracks)
        let db = try requireDB()

        var maxOrder = 0
        var orderStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(sort_order), -1) FROM playlist_items WHERE playlist_id = ?;", -1, &orderStmt, nil) == SQLITE_OK {
            bindText(orderStmt, 1, playlistId)
            if sqlite3_step(orderStmt) == SQLITE_ROW {
                maxOrder = Int(sqlite3_column_int(orderStmt, 0)) + 1
            }
            sqlite3_finalize(orderStmt)
        }

        let sql = "INSERT OR IGNORE INTO playlist_items (playlist_id, track_id, sort_order, added_at) VALUES (?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }

        let now = Date().timeIntervalSince1970
        for (offset, track) in tracks.enumerated() {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
            bindText(stmt, 1, playlistId)
            bindText(stmt, 2, track.id)
            sqlite3_bind_int(stmt, 3, Int32(maxOrder + offset))
            sqlite3_bind_double(stmt, 4, now)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
            }
        }
    }

    public func removeTrackFromPlaylist(playlistId: String, trackId: String) throws {
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM playlist_items WHERE playlist_id = ? AND track_id = ?;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, playlistId)
        bindText(stmt, 2, trackId)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
    }

    public func fetchPlaylistTracks(playlistId: String) throws -> [Track] {
        let db = try requireDB()
        let sql = """
        SELECT t.* FROM tracks t
        INNER JOIN playlist_items pi ON pi.track_id = t.id
        WHERE pi.playlist_id = ?
        ORDER BY pi.sort_order ASC, pi.added_at ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, playlistId)
        return try readTracks(from: stmt)
    }

    // MARK: - Watched Folders

    public func saveWatchedFolder(_ folder: WatchedFolder) throws {
        let db = try requireDB()
        let sql = """
        INSERT INTO watched_folders (id, path, bookmark_data, last_scanned_at, track_count)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(path) DO UPDATE SET
            bookmark_data = COALESCE(excluded.bookmark_data, watched_folders.bookmark_data),
            last_scanned_at = excluded.last_scanned_at,
            track_count = excluded.track_count;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, folder.id)
        bindText(stmt, 2, folder.path)
        bindOptionalBlob(stmt, 3, folder.bookmarkData)
        bindOptionalDouble(stmt, 4, folder.lastScannedAt?.timeIntervalSince1970)
        sqlite3_bind_int(stmt, 5, Int32(folder.trackCount))
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
    }

    public func fetchWatchedFolders() throws -> [WatchedFolder] {
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, path, bookmark_data, last_scanned_at, track_count FROM watched_folders ORDER BY path ASC;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }

        var folders: [WatchedFolder] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            folders.append(
                WatchedFolder(
                    id: columnText(stmt, 0) ?? "",
                    path: columnText(stmt, 1) ?? "",
                    bookmarkData: columnBlob(stmt, 2),
                    lastScannedAt: columnOptionalDouble(stmt, 3).map { Date(timeIntervalSince1970: $0) },
                    trackCount: Int(sqlite3_column_int(stmt, 4))
                )
            )
        }
        return folders
    }

    public func removeWatchedFolder(id: String) throws {
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM watched_folders WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
    }

    // MARK: - Installed Plugins

    public func savePlugin(_ plugin: InstalledPluginRecord) throws {
        let db = try requireDB()
        let metaJson = String(data: try encoder.encode(plugin.metadata), encoding: .utf8) ?? "{}"
        let capsJson = String(data: try encoder.encode(plugin.capabilities), encoding: .utf8) ?? "[]"

        let sql = """
        INSERT INTO installed_plugins (
            id, kind, metadata_json, file_path, is_enabled, is_primary_stream_source, capabilities_json, installed_at, last_error
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            kind = excluded.kind,
            metadata_json = excluded.metadata_json,
            file_path = excluded.file_path,
            is_enabled = excluded.is_enabled,
            is_primary_stream_source = excluded.is_primary_stream_source,
            capabilities_json = excluded.capabilities_json,
            last_error = excluded.last_error;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, 1, plugin.id)
        bindText(stmt, 2, plugin.kind.rawValue)
        bindText(stmt, 3, metaJson)
        bindText(stmt, 4, plugin.filePath)
        sqlite3_bind_int(stmt, 5, plugin.isEnabled ? 1 : 0)
        sqlite3_bind_int(stmt, 6, plugin.isPrimaryStreamSource ? 1 : 0)
        bindText(stmt, 7, capsJson)
        sqlite3_bind_double(stmt, 8, plugin.installedAt.timeIntervalSince1970)
        bindOptionalText(stmt, 9, plugin.lastError)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
    }

    public func fetchPlugins() throws -> [InstalledPluginRecord] {
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT * FROM installed_plugins ORDER BY installed_at ASC;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }

        var plugins: [InstalledPluginRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = columnText(stmt, 0) ?? ""
            let kindRaw = columnText(stmt, 1) ?? PluginKind.lxCustomSource.rawValue
            let metaJson = columnText(stmt, 2) ?? "{}"
            let filePath = columnText(stmt, 3) ?? ""
            let isEnabled = sqlite3_column_int(stmt, 4) != 0
            let isPrimary = sqlite3_column_int(stmt, 5) != 0
            let capsJson = columnText(stmt, 6) ?? "[]"
            let installedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
            let lastError = columnText(stmt, 8)

            let metadata = (try? decoder.decode(PluginMetadata.self, from: Data(metaJson.utf8))) ?? PluginMetadata()
            let capabilities = (try? decoder.decode([SourcePlatformCapability].self, from: Data(capsJson.utf8))) ?? []

            plugins.append(
                InstalledPluginRecord(
                    id: id,
                    kind: PluginKind(rawValue: kindRaw) ?? .lxCustomSource,
                    metadata: metadata,
                    filePath: filePath,
                    isEnabled: isEnabled,
                    isPrimaryStreamSource: isPrimary,
                    capabilities: capabilities,
                    installedAt: installedAt,
                    lastError: lastError
                )
            )
        }
        return plugins
    }

    public func deletePlugin(id: String) throws {
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM installed_plugins WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
    }

    // MARK: - Play History & Settings

    public func recordPlayHistory(track: Track) throws {
        try upsertTracks([track])
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO play_history (id, track_id, played_at) VALUES (?, ?, ?);", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, UUID().uuidString)
        bindText(stmt, 2, track.id)
        sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
    }

    public func fetchRecentlyPlayed(limit: Int = 50) throws -> [PlayHistoryEntry] {
        let db = try requireDB()
        let sql = """
        SELECT h.id, h.track_id, h.played_at, t.*
        FROM play_history h
        INNER JOIN tracks t ON t.id = h.track_id
        ORDER BY h.played_at DESC
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))

        var entries: [PlayHistoryEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let entryId = columnText(stmt, 0) ?? ""
            let trackId = columnText(stmt, 1) ?? ""
            let playedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
            let track = decodeTrackRow(stmt: stmt, offset: 3)
            entries.append(PlayHistoryEntry(id: entryId, trackId: trackId, playedAt: playedAt, track: track))
        }
        return entries
    }

    public func setSetting<T: Encodable>(key: String, value: T) throws {
        let data = try encoder.encode(value)
        let json = String(data: data, encoding: .utf8) ?? ""
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO app_settings (key, value) VALUES (?, ?);", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        bindText(stmt, 2, json)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw SQLiteError.stepFailed(Migrations.errorMessage(db: db))
        }
    }

    public func getSetting<T: Decodable>(key: String, as type: T.Type) throws -> T? {
        let db = try requireDB()
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM app_settings WHERE key = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else {
            throw SQLiteError.prepareFailed(Migrations.errorMessage(db: db))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        guard sqlite3_step(stmt) == SQLITE_ROW, let json = columnText(stmt, 0) else {
            return nil
        }
        return try decoder.decode(T.self, from: Data(json.utf8))
    }

    // MARK: - Row Decoding & Binding Helpers

    private func readTracks(from stmt: OpaquePointer?) throws -> [Track] {
        var result: [Track] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            result.append(decodeTrackRow(stmt: stmt, offset: 0))
        }
        return result
    }

    private func decodeTrackRow(stmt: OpaquePointer?, offset: Int32) -> Track {
        let qualitiesJson = columnText(stmt, offset + 26) ?? "[]"
        let qualities = (try? decoder.decode([AudioQuality].self, from: Data(qualitiesJson.utf8))) ?? []
        let extraJson = columnText(stmt, offset + 29) ?? "{}"
        let extra = (try? decoder.decode([String: String].self, from: Data(extraJson.utf8))) ?? [:]

        let sourceKindRaw = columnText(stmt, offset + 10) ?? TrackSourceKind.local.rawValue
        return Track(
            id: columnText(stmt, offset + 0) ?? "",
            title: columnText(stmt, offset + 1) ?? "",
            artist: columnText(stmt, offset + 2) ?? "",
            album: columnText(stmt, offset + 3) ?? "",
            albumArtist: columnText(stmt, offset + 4) ?? "",
            genre: columnText(stmt, offset + 5) ?? "",
            year: columnOptionalInt(stmt, offset + 6),
            trackNumber: columnOptionalInt(stmt, offset + 7),
            discNumber: columnOptionalInt(stmt, offset + 8),
            duration: sqlite3_column_double(stmt, offset + 9),
            sourceKind: TrackSourceKind(rawValue: sourceKindRaw) ?? .local,
            sourceKey: columnText(stmt, offset + 11) ?? "local",
            remoteId: columnText(stmt, offset + 12),
            filePath: columnText(stmt, offset + 13),
            cueFilePath: columnText(stmt, offset + 14),
            cueStartTime: columnOptionalDouble(stmt, offset + 15),
            cueEndTime: columnOptionalDouble(stmt, offset + 16),
            fileModifiedAt: columnOptionalDouble(stmt, offset + 17).map { Date(timeIntervalSince1970: $0) },
            fileSize: columnOptionalInt64(stmt, offset + 18),
            artworkPath: columnText(stmt, offset + 19),
            artworkURL: columnText(stmt, offset + 20),
            embeddedLyrics: columnText(stmt, offset + 21),
            codec: columnText(stmt, offset + 22),
            sampleRate: columnOptionalInt(stmt, offset + 23),
            bitDepth: columnOptionalInt(stmt, offset + 24),
            bitrateKbps: columnOptionalInt(stmt, offset + 25),
            availableQualities: qualities,
            dateAdded: Date(timeIntervalSince1970: sqlite3_column_double(stmt, offset + 27)),
            isFavorite: sqlite3_column_int(stmt, offset + 28) != 0,
            extraMetadata: extra
        )
    }

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String) {
        _ = value.withCString { cStr in
            sqlite3_bind_text(stmt, idx, cStr, -1, sqliteTransient)
        }
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String?) {
        if let value {
            bindText(stmt, idx, value)
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func bindOptionalInt(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Int?) {
        if let value {
            sqlite3_bind_int(stmt, idx, Int32(value))
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func bindOptionalInt64(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Int64?) {
        if let value {
            sqlite3_bind_int64(stmt, idx, value)
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func bindOptionalDouble(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Double?) {
        if let value {
            sqlite3_bind_double(stmt, idx, value)
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func bindOptionalBlob(_ stmt: OpaquePointer?, _ idx: Int32, _ data: Data?) {
        if let data {
            _ = data.withUnsafeBytes { ptr in
                sqlite3_bind_blob(stmt, idx, ptr.baseAddress, Int32(data.count), sqliteTransient)
            }
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func columnText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, idx) else {
            return nil
        }
        return String(cString: cStr)
    }

    private func columnOptionalInt(_ stmt: OpaquePointer?, _ idx: Int32) -> Int? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int(stmt, idx))
    }

    private func columnOptionalInt64(_ stmt: OpaquePointer?, _ idx: Int32) -> Int64? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(stmt, idx)
    }

    private func columnOptionalDouble(_ stmt: OpaquePointer?, _ idx: Int32) -> Double? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        return sqlite3_column_double(stmt, idx)
    }

    private func columnBlob(_ stmt: OpaquePointer?, _ idx: Int32) -> Data? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let bytes = sqlite3_column_blob(stmt, idx) else {
            return nil
        }
        let count = Int(sqlite3_column_bytes(stmt, idx))
        return Data(bytes: bytes, count: count)
    }
}
