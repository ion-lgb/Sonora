import Foundation
import Testing
@testable import SonoraCore
@testable import SonoraData

@Suite("SonoraData Tests")
struct SonoraDataTests {
    private func makeTempDBURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SonoraDataTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("test.sqlite")
    }

    @Test("SQLiteStore tracks CRUD and FTS5 Chinese + English search")
    func tracksCRUDAndSearch() async throws {
        let dbURL = makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }

        let store = try SQLiteStore(databaseURL: dbURL)

        let tracks = [
            Track(
                id: "t1",
                title: "晴天",
                artist: "周杰伦",
                album: "叶惠美",
                genre: "Pop",
                duration: 269,
                sourceKind: .local,
                filePath: "/Music/Jay/晴天.flac",
                codec: "flac",
                sampleRate: 44_100,
                bitDepth: 16,
                availableQualities: [.losslessFlac]
            ),
            Track(
                id: "t2",
                title: "Bohemian Rhapsody",
                artist: "Queen",
                album: "A Night at the Opera",
                genre: "Rock",
                duration: 354,
                sourceKind: .cue,
                cueFilePath: "/Music/Queen/Album.cue",
                cueStartTime: 0,
                cueEndTime: 354,
                codec: "ape",
                sampleRate: 96_000,
                bitDepth: 24,
                availableQualities: [.hiRes24Bit]
            )
        ]

        try await store.upsertTracks(tracks)

        let all = try await store.fetchAllTracks()
        #expect(all.count == 2)

        let zhHits = try await store.searchTracks(query: "周杰")
        #expect(zhHits.count == 1)
        #expect(zhHits.first?.id == "t1")

        let enHits = try await store.searchTracks(query: "Bohemian")
        #expect(enHits.count == 1)
        #expect(enHits.first?.id == "t2")

        let favState = try await store.toggleFavorite(trackId: "t1")
        #expect(favState == true)
        let fetched = try await store.fetchTrack(id: "t1")
        #expect(fetched?.isFavorite == true)

        let remoteTrack = Track(
            id: "remote-wy-123",
            title: "Forever Yours",
            artist: "Avicii",
            album: "TIM",
            duration: 240,
            sourceKind: .remotePlugin,
            sourceKey: "wy",
            remoteId: "123",
            availableQualities: [.hiRes24Bit]
        )
        try await store.upsertTracks([remoteTrack])
        let remoteFavState = try await store.toggleFavorite(trackId: remoteTrack.id)
        #expect(remoteFavState == true)

        // Subsequent upsert (e.g. re-playing from search/playlist) must preserve is_favorite = 1
        try await store.upsertTracks([remoteTrack])
        let favorites = try await store.fetchFavoriteTracks()
        #expect(favorites.count == 2)
        #expect(Set(favorites.map(\.id)) == Set(["t1", remoteTrack.id]))

        // Local-only query must still exclude remote tracks
        let localOnly = try await store.fetchAllTracks(sourceKinds: [.local, .cue])
        #expect(localOnly.count == 2)
        #expect(!localOnly.contains(where: { $0.id == remoteTrack.id }))
    }

    @Test("SQLiteStore playlists, watched folders, plugins, and history")
    func playlistsPluginsAndHistory() async throws {
        let dbURL = makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }

        let store = try SQLiteStore(databaseURL: dbURL)
        let track = Track(id: "t-pl-1", title: "Hotel California", artist: "Eagles", album: "Hotel California", duration: 390)
        try await store.upsertTracks([track])

        let playlist = try await store.createPlaylist(name: "发烧试音碟")
        try await store.addTracksToPlaylist(playlistId: playlist.id, tracks: [track])

        let playlists = try await store.fetchPlaylists()
        #expect(playlists.count == 1)
        #expect(playlists.first?.trackCount == 1)

        let playlistTracks = try await store.fetchPlaylistTracks(playlistId: playlist.id)
        #expect(playlistTracks.map(\.id) == ["t-pl-1"])

        let folder = WatchedFolder(path: "/Users/test/Music", trackCount: 12)
        try await store.saveWatchedFolder(folder)
        let folders = try await store.fetchWatchedFolders()
        #expect(folders.count == 1)
        #expect(folders.first?.path == "/Users/test/Music")

        let plugin = InstalledPluginRecord(
            id: "lx-demo",
            kind: .lxCustomSource,
            metadata: PluginMetadata(name: "Demo LX", version: "1.0.0", author: "Tester"),
            filePath: "/tmp/demo.js",
            isEnabled: true,
            isPrimaryStreamSource: true,
            capabilities: [SourcePlatformCapability(sourceKey: "kw", displayName: "Demo KW", qualities: [.high320, .losslessFlac])]
        )
        try await store.savePlugin(plugin)
        let plugins = try await store.fetchPlugins()
        #expect(plugins.count == 1)
        #expect(plugins.first?.capabilities.first?.qualities == [.high320, .losslessFlac])

        try await store.recordPlayHistory(track: track)
        let history = try await store.fetchRecentlyPlayed(limit: 10)
        #expect(history.count == 1)
        #expect(history.first?.track?.title == "Hotel California")
    }
}
