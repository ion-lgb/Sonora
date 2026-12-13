import AppKit
import Foundation
@preconcurrency import MediaPlayer
import Testing
@testable import SonoraApp
@testable import SonoraAudio
@testable import SonoraCore
@testable import SonoraData
@testable import SonoraLibrary
@testable import SonoraLyrics
@testable import SonoraPlugins

@Suite("Sonora Full End-to-End Automated Tests", .serialized)
struct SonoraEndToEndTests {
    @MainActor
    private func waitUntil(timeoutMs: Int = 4000, condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(40))
        }
    }
    private func makeSandboxDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SonoraE2E-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func runFFmpeg(_ args: [String]) throws {
        let ffmpegURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        #expect(FileManager.default.fileExists(atPath: ffmpegURL.path), "FFmpeg must exist at /opt/homebrew/bin/ffmpeg")
        let proc = Process()
        proc.executableURL = ffmpegURL
        proc.arguments = ["-y", "-hide_banner", "-loglevel", "error"] + args
        let pipe = Pipe()
        proc.standardError = pipe
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errData = pipe.fileHandleForReading.readDataToEndOfFile()
            let errStr = String(data: errData, encoding: .utf8) ?? "ffmpeg failed"
            Issue.record("FFmpeg failed: \(errStr)")
        }
    }

    @MainActor
    private func makeAppState(in dir: URL, enableBuiltInLXCatalog: Bool = true) throws -> AppState {
        try AppState(
            databaseURL: dir.appendingPathComponent("sonora-e2e.sqlite"),
            artworkDirectoryURL: dir.appendingPathComponent("ArtworkCache", isDirectory: true),
            pluginsDirectoryURL: dir.appendingPathComponent("Plugins", isDirectory: true),
            enableBuiltInLXCatalog: enableBuiltInLXCatalog
        )
    }

    // MARK: - 1. All Settings Persistence & Theme Studio Verification

    @Test("All app settings (theme, quality, EQ, volume, desktop/menu lyrics) persist and restore across cold restart")
    @MainActor
    func allSettingsPersistenceAndThemes() async throws {
        let dir = try makeSandboxDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let state1 = try makeAppState(in: dir, enableBuiltInLXCatalog: false)
        await state1.bootstrapIfNeeded(attachSystemUI: false)

        // Exercise every theme & verify visual tokens + aura extraction
        for theme in SonoraThemeID.allCases {
            state1.setTheme(theme)
            #expect(state1.themeManager.selectedTheme == theme)
            #expect(!theme.displayName.isEmpty)
            #expect(!theme.subtitle.isEmpty)
            _ = state1.themeManager.accentColor
            _ = state1.themeManager.contentBackground
            _ = state1.themeManager.cardBackground
            _ = state1.themeManager.subtleStroke
            _ = state1.themeManager.usesVibrancySidebar
            _ = state1.themeManager.preferredColorScheme
        }
        state1.setTheme(.dark)

        // Exercise AlbumAuraExtractor with a real synthesized NSImage & nil
        let sampleImg = NSImage(size: NSSize(width: 64, height: 64))
        sampleImg.lockFocus()
        NSColor(calibratedRed: 0.85, green: 0.22, blue: 0.35, alpha: 1.0).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 64, height: 64)).fill()
        sampleImg.unlockFocus()
        state1.themeManager.updateAura(with: sampleImg)
        state1.themeManager.updateAura(with: nil)

        // Quality preference
        let customQualityPref = QualityPreference(preferredQuality: .hiRes24Bit, allowAutomaticFallback: false)
        state1.updateQualityPreference(customQualityPref)
        #expect(state1.qualityPreference == customQualityPref)

        // Equalizer (exercise all presets + custom gain + clamping)
        var eq = EqualizerState()
        for preset in EqualizerPreset.allCases {
            eq.applyPreset(preset)
        }
        eq.isEnabled = true
        eq.preampDb = 3.5
        eq.setGain(99.0, at: 0) // clamps to +12
        eq.setGain(-99.0, at: 9) // clamps to -12
        state1.updateEqualizer(eq)
        #expect(state1.equalizerState.bandGains[0] == 12.0)
        #expect(state1.equalizerState.bandGains[9] == -12.0)
        #expect(state1.equalizerState.isEnabled == true)

        // Volume clamping & persistence
        state1.updateVolume(1.5)
        #expect(state1.volume == 1.0)
        state1.updateVolume(-0.4)
        #expect(state1.volume == 0.0)
        state1.updateVolume(0.62)
        #expect(abs(state1.volume - 0.62) < 0.001)

        // Lyrics & menu bar toggles
        state1.showDesktopLyrics = true
        state1.desktopLyricsLocked = true
        state1.desktopLyricsFontSize = 30
        state1.desktopLyricsShowTranslation = false
        state1.showMenuBarLyrics = false

        // Wait briefly for async SQLite persistSetting tasks to commit
        try await Task.sleep(for: .milliseconds(250))

        // Cold restart: fresh AppState on same SQLite database
        let state2 = try makeAppState(in: dir, enableBuiltInLXCatalog: false)
        await state2.bootstrapIfNeeded(attachSystemUI: false)

        #expect(state2.themeManager.selectedTheme == .dark)
        #expect(state2.qualityPreference == customQualityPref)
        #expect(state2.equalizerState.isEnabled == true)
        #expect(abs(state2.equalizerState.preampDb - 3.5) < 0.01)
        #expect(state2.equalizerState.bandGains[0] == 12.0)
        #expect(state2.equalizerState.bandGains[9] == -12.0)
        #expect(abs(state2.volume - 0.62) < 0.001)
        #expect(state2.showDesktopLyrics == true)
        #expect(state2.desktopLyricsLocked == true)
        #expect(state2.desktopLyricsFontSize == 30)
        #expect(state2.desktopLyricsShowTranslation == false)
        #expect(state2.showMenuBarLyrics == false)
    }

    // MARK: - 2. Local Library, CUE, Search, Favorites, Playlists & Folder Management

    @Test("Local library scanning, CUE splitting, FTS5 search, favorites, playlists, and folder removal work end-to-end")
    @MainActor
    func localLibraryAndPlaylistsFlow() async throws {
        let dir = try makeSandboxDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let musicDir = dir.appendingPathComponent("MusicLibrary", isDirectory: true)
        try FileManager.default.createDirectory(at: musicDir, withIntermediateDirectories: true)

        // 1. Standalone FLAC with Chinese metadata & sidecar LRC
        let flacURL = musicDir.appendingPathComponent("qingtian.flac")
        try runFFmpeg([
            "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=2.0",
            "-ac", "2", "-c:a", "flac",
            "-metadata", "title=晴天测试",
            "-metadata", "artist=周杰伦测试",
            "-metadata", "album=叶惠美测试",
            flacURL.path
        ])
        let sidecarLrc = musicDir.appendingPathComponent("qingtian.lrc")
        try "[00:00.00]故事的小黄花\n[00:01.00]从出生那年就飘着".write(to: sidecarLrc, atomically: true, encoding: .utf8)

        // 2. CUE sheet + multi-track FLAC image
        let cueImageURL = musicDir.appendingPathComponent("AlbumImage.flac")
        try runFFmpeg([
            "-f", "lavfi", "-i", "sine=frequency=523.25:sample_rate=44100:duration=3.0",
            "-ac", "2", "-c:a", "flac",
            cueImageURL.path
        ])
        let cueContent = """
        PERFORMER "Acoustic Ensemble"
        TITLE "Studio Master Session"
        FILE "AlbumImage.wav" WAVE
          TRACK 01 AUDIO
            TITLE "Opening Prelude"
            PERFORMER "Acoustic Ensemble"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Closing Finale"
            PERFORMER "Acoustic Ensemble"
            INDEX 01 00:01:30
        """
        try cueContent.write(to: musicDir.appendingPathComponent("Studio.cue"), atomically: true, encoding: .utf8)

        let app = try makeAppState(in: dir, enableBuiltInLXCatalog: false)
        await app.bootstrapIfNeeded(attachSystemUI: false)

        // Scan folder
        await app.scanMusicFolder(musicDir)
        #expect(app.watchedFolders.count == 1)
        #expect(app.allTracks.count == 3) // 1 standalone FLAC + 2 CUE tracks
        #expect(app.losslessAndCueTracks.count == 3)
        #expect(app.albums.count >= 2)
        #expect(app.artists.count >= 2)

        // FTS5 Chinese + English search
        app.searchQuery = "晴天测试"
        await app.performSearch()
        #expect(app.localSearchResults.count == 1)
        #expect(app.localSearchResults.first?.title == "晴天测试")

        app.searchQuery = "Prelude"
        await app.performSearch()
        #expect(app.localSearchResults.count == 1)
        #expect(app.localSearchResults.first?.sourceKind == .cue)

        // Favorites toggle
        let targetTrack = try #require(app.allTracks.first(where: { $0.title == "晴天测试" }))
        #expect(app.favoriteTracks.isEmpty)
        await app.toggleFavorite(targetTrack)
        #expect(app.favoriteTracks.count == 1)
        await app.toggleFavorite(targetTrack)
        #expect(app.favoriteTracks.isEmpty)

        // Playlists CRUD
        await app.createPlaylist(name: "发烧测试歌单")
        #expect(app.playlists.count == 1)
        let playlist = try #require(app.playlists.first)
        await app.addTrack(targetTrack, to: playlist)
        await app.loadPlaylistTracks(playlistId: playlist.id)
        #expect(app.selectedPlaylistTracks.count == 1)
        #expect(app.selectedPlaylistTracks.first?.id == targetTrack.id)

        await app.deletePlaylist(playlist)
        #expect(app.playlists.isEmpty)

        // Rescan idempotency (no duplicates)
        await app.rescanAllFolders()
        #expect(app.allTracks.count == 3)

        // Remove watched folder cleans tracks & folder
        let folder = try #require(app.watchedFolders.first)
        await app.removeWatchedFolder(folder)
        #expect(app.watchedFolders.isEmpty)
        #expect(app.allTracks.isEmpty)
    }

    // MARK: - 3. Full Playback, Queue, Shuffle, Repeat, Lyrics & MediaRemote Background Safety

    @Test("Playback controls, queue ops, repeat/shuffle, lyrics sync, and background MediaRemote artwork succeed cleanly")
    @MainActor
    func playbackQueueAndMediaRemoteSafety() async throws {
        let dir = try makeSandboxDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let track1URL = dir.appendingPathComponent("t1.flac")
        let track2URL = dir.appendingPathComponent("t2.flac")
        let track3URL = dir.appendingPathComponent("t3.flac")
        for (idx, url) in [track1URL, track2URL, track3URL].enumerated() {
            try runFFmpeg([
                "-f", "lavfi", "-i", "sine=frequency=\(440 + idx * 110):sample_rate=44100:duration=2.5",
                "-ac", "2", "-c:a", "flac",
                url.path
            ])
        }
        try "[00:00.00]第一行测试歌词\n[00:01.00]第二行测试歌词".write(
            to: dir.appendingPathComponent("t1.lrc"),
            atomically: true,
            encoding: .utf8
        )

        let app = try makeAppState(in: dir, enableBuiltInLXCatalog: false)
        await app.bootstrapIfNeeded(attachSystemUI: false)
        app.updateVolume(0.0) // Silent automated test

        let tracks = [
            Track(id: "e2e-1", title: "Track One", artist: "Artist", album: "Album", duration: 2.5, sourceKind: .local, filePath: track1URL.path),
            Track(id: "e2e-2", title: "Track Two", artist: "Artist", album: "Album", duration: 2.5, sourceKind: .local, filePath: track2URL.path),
            Track(id: "e2e-3", title: "Track Three", artist: "Artist", album: "Album", duration: 2.5, sourceKind: .local, filePath: track3URL.path)
        ]

        // Start playback
        app.play(track: tracks[0], in: [tracks[0], tracks[1]])
        await waitUntil { app.playbackState == .playing && !app.lyricDocument.lines.isEmpty && !app.recentlyPlayed.isEmpty }

        #expect(app.currentTrack?.id == "e2e-1")
        #expect(app.playbackState == .playing)
        #expect(app.duration > 2.0)
        #expect(app.formatInfo.isLossless == true)
        #expect(app.lyricDocument.lines.count == 2)
        #expect(app.recentlyPlayed.count >= 1)

        // Queue manipulation: playNext, removeFromQueue, clearUpNext
        app.playNext(track: tracks[2])
        #expect(app.queue.map(\.id) == ["e2e-1", "e2e-3", "e2e-2"])
        #expect(app.upNextTracks.count == 2)

        app.removeFromQueue(at: 2)
        #expect(app.queue.map(\.id) == ["e2e-1", "e2e-3"])

        // Pause / Resume / Seek
        app.togglePlayPause()
        #expect(app.audioEngine.isPlaying == false)
        app.togglePlayPause()
        #expect(app.audioEngine.isPlaying == true)

        app.seek(to: 1.2)
        await waitUntil { app.audioEngine.currentTime >= 1.0 }
        #expect(app.audioEngine.currentTime >= 1.0)

        // Next & Previous track
        app.nextTrack()
        await waitUntil { app.currentTrack?.id == "e2e-3" && app.playbackState == .playing }
        #expect(app.currentTrack?.id == "e2e-3")

        app.previousTrack()
        await waitUntil { app.currentTrack?.id == "e2e-1" && app.playbackState == .playing }
        #expect(app.currentTrack?.id == "e2e-1")

        // Repeat mode cycle & clear up next
        #expect(app.repeatMode == .off)
        app.repeatMode = app.repeatMode.next
        #expect(app.repeatMode == .all)
        app.repeatMode = app.repeatMode.next
        #expect(app.repeatMode == .one)
        app.repeatMode = app.repeatMode.next
        #expect(app.repeatMode == .off)

        app.clearUpNext()
        #expect(app.queue.count == 1)

        // Playing a track absent from contextList appends it instead of pointing index 0 to the wrong track
        app.play(track: tracks[2], in: [tracks[0], tracks[1]])
        #expect(app.queue.map(\.id) == ["e2e-1", "e2e-2", "e2e-3"])
        #expect(app.currentQueueIndex == 2)
        await waitUntil { app.currentTrack?.id == "e2e-3" && app.playbackState == .playing }
        #expect(app.currentTrack?.id == "e2e-3")

        // Corrupted database path throws cleanly from AppState.init instead of trapping with try!
        let badDB = dir.appendingPathComponent("corrupt.sqlite")
        try Data("not-a-valid-sqlite-database".utf8).write(to: badDB)
        #expect(throws: Error.self) {
            _ = try AppState(
                databaseURL: badDB,
                artworkDirectoryURL: dir.appendingPathComponent("ArtworkCache2", isDirectory: true),
                pluginsDirectoryURL: dir.appendingPathComponent("Plugins2", isDirectory: true),
                enableBuiltInLXCatalog: false
            )
        }

        // Regression test: SystemMediaBridge MPMediaItemArtwork requestHandler MUST NOT crash when called off main thread!
        let artImage = NSImage(size: NSSize(width: 64, height: 64))
        artImage.lockFocus()
        NSColor.systemPink.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 64, height: 64)).fill()
        artImage.unlockFocus()
        app.systemMediaBridge.updateNowPlaying(
            track: tracks[0],
            isPlaying: true,
            elapsedTime: 1.0,
            duration: 2.5,
            artworkImage: artImage
        )
        if let mediaArtwork = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork {
            let renderedOffMain = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let img = mediaArtwork.image(at: NSSize(width: 64, height: 64))
                    continuation.resume(returning: img != nil)
                }
            }
            #expect(renderedOffMain == true)
        }

        app.audioEngine.stop()
        app.systemMediaBridge.updateNowPlaying(track: nil, isPlaying: false, elapsedTime: 0, duration: 0, artworkImage: nil)
    }

    // MARK: - 4. Plugin Lifecycle, Sample Plugins & Position-Preserving Quality Switching

    @Test("Plugin install/toggle/reload/remove and live switchQuality keeping playback position work cleanly")
    @MainActor
    func pluginLifecycleAndLiveQualitySwitch() async throws {
        let dir = try makeSandboxDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let flac320 = dir.appendingPathComponent("q320.flac")
        let flacHiRes = dir.appendingPathComponent("qhires.flac")
        try runFFmpeg([
            "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=3.0",
            "-ac", "2", "-c:a", "flac", flac320.path
        ])
        try runFFmpeg([
            "-f", "lavfi", "-i", "sine=frequency=660:sample_rate=48000:duration=3.0",
            "-ac", "2", "-c:a", "flac", flacHiRes.path
        ])

        let app = try makeAppState(in: dir, enableBuiltInLXCatalog: false)
        await app.bootstrapIfNeeded(attachSystemUI: false)
        app.updateVolume(0.0)

        // Write a local test LX script that serves local file:// URLs for 320k/flac and bare-host stub for flac24bit
        let pluginFile = dir.appendingPathComponent("local-test-lx.js")
        let script = """
        /**
         * @name E2E Test LX Source
         * @version 1.0.0
         * @author SonoraE2E
         */
        const { EVENT_NAMES, on, send } = globalThis.lx;
        on(EVENT_NAMES.request, ({ info }) => {
          if (info.type === 'flac24bit') return Promise.resolve('https://aqqmusic.tc.qq.com/');
          if (info.type === 'flac') return Promise.resolve('\(flacHiRes.absoluteString)');
          return Promise.resolve('\(flac320.absoluteString)');
        });
        send(EVENT_NAMES.inited, {
          sources: {
            tx: { name: 'tx', type: 'music', actions: ['musicUrl'], qualitys: ['320k', 'flac', 'flac24bit'] }
          }
        });
        """
        try script.write(to: pluginFile, atomically: true, encoding: .utf8)

        await app.installPlugin(from: pluginFile)
        #expect(app.installedPlugins.count == 1)
        let rec = try #require(app.installedPlugins.first)
        #expect(rec.kind == .lxCustomSource)
        #expect(rec.isEnabled == true)
        #expect(app.activeLXPlatforms.contains("tx"))

        // Reload & logs
        await app.reloadPlugin(id: rec.id)
        await app.refreshPluginLogs(id: rec.id)
        #expect(!app.selectedPluginLogs.isEmpty)

        // Play remote track with preferredQuality=flac24bit & fallback=true -> must auto-fallback from stub URL to flac!
        app.updateQualityPreference(QualityPreference(preferredQuality: .hiRes24Bit, allowAutomaticFallback: true))
        let remoteTrack = Track(
            id: "remote:tx:e2e-mid",
            title: "Remote Quality Test",
            artist: "Tester",
            album: "E2E",
            duration: 3.0,
            sourceKind: .remotePlugin,
            sourceKey: "tx",
            remoteId: "e2e-mid",
            extraMetadata: ["songmid": "e2e-mid"]
        )
        #expect(app.availableQualitiesSync(for: remoteTrack) == [.high320, .losslessFlac, .hiRes24Bit])

        app.play(track: remoteTrack)
        await waitUntil { app.playbackState == .playing && app.currentPlayingQuality == .losslessFlac }
        #expect(app.playbackState == .playing)
        #expect(app.currentPlayingQuality == .losslessFlac)

        // Seek to 1.2s then switch quality live to 320k keeping playback position
        app.seek(to: 1.2)
        await waitUntil { app.audioEngine.currentTime >= 1.0 }
        await app.switchQuality(to: .high320)
        #expect(app.currentPlayingQuality == .high320)
        #expect(app.qualitySwitchError == nil)
        #expect(app.audioEngine.currentTime >= 1.0)

        app.audioEngine.stop()

        // Toggle disable -> enable -> primary -> remove
        await app.setPluginEnabled(id: rec.id, enabled: false)
        #expect(app.installedPlugins.first?.isEnabled == false)
        await app.setPluginEnabled(id: rec.id, enabled: true)
        await app.setPrimaryStreamSource(id: rec.id)
        #expect(app.installedPlugins.first?.isPrimaryStreamSource == true)
        await app.removePlugin(id: rec.id)
        #expect(app.installedPlugins.isEmpty)

        // Verify bundled SamplePlugins load cleanly
        await app.loadBundledSamplePlugins()
        #expect(app.installedPlugins.count == 2)
    }

    // MARK: - 5. Live 5-Platform Online Integration (Search, Playlists, Details, Lyrics, Covers)

    @Test("Live 5-platform online catalog (wy, tx, kw, kg, mg): search, playlists, details, lyrics, and covers")
    @MainActor
    func liveFivePlatformIntegration() async throws {
        let dir = try makeSandboxDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let app = try makeAppState(in: dir, enableBuiltInLXCatalog: true)
        await app.bootstrapIfNeeded(attachSystemUI: false)

        let provider = LXPlatformCatalogProvider()
        let platforms = ["wy", "tx", "kw", "kg", "mg"]

        // 1. Live search across all 5 platforms
        let searchPages = await provider.search(query: "晴天", platforms: platforms, page: 1, limit: 5)
        let searchedPlatforms = Set(searchPages.compactMap { $0.tracks.first?.sourceKey })
        for p in platforms {
            #expect(searchedPlatforms.contains(p), "Expected live search results from platform \(p)")
        }

        // 2. Live Home playlist plaza + detail across all 5 platforms
        for p in platforms {
            let page = await app.pluginManager.fetchRemotePlaylists(platform: p, tagValue: nil, page: 1, limit: 6)
            #expect(!page.playlists.isEmpty, "Expected live playlists from platform \(p)")
            let firstPlaylist = try #require(page.playlists.first)
            #expect(!firstPlaylist.title.isEmpty)
            #expect(firstPlaylist.coverURL != nil, "Expected playlist cover URL for \(p)")

            let detail = await app.pluginManager.fetchRemotePlaylistDetail(playlist: firstPlaylist, limit: 15)
            #expect(!detail.tracks.isEmpty, "Expected tracks inside playlist detail for \(p)")
        }

        // 3. Verify AppState Home platform switching & pagination flow
        app.selectHomePlatform("tx")
        await waitUntil(timeoutMs: 8000) { app.homePlatform == "tx" && !app.homePlaylists.isEmpty && !app.isLoadingHomePlaylists }
        #expect(app.homePlatform == "tx")
        #expect(!app.homePlaylists.isEmpty)

        // 4. Live lyrics across wy / tx / kw / kg + cross-platform fallback for a no-lyric WY track
        for page in searchPages {
            guard let track = page.tracks.first, ["wy", "tx", "kw", "kg"].contains(track.sourceKey) else { continue }
            let lyric = await provider.fetchLyric(for: track)
            #expect(lyric != nil && !(lyric?.lrc.isEmpty ?? true), "Expected live lyrics for \(track.sourceKey): \(track.title)")
        }

        // Cross-platform lyric fallback check on WY track known to have empty native lyrics (id 3407961260)
        let emptyWyTrack = Track(
            id: "remote:wy:3407961260",
            title: "以父之名",
            artist: "柒月",
            sourceKind: .remotePlugin,
            sourceKey: "wy",
            remoteId: "3407961260"
        )
        let fallbackLyric = await provider.fetchLyric(for: emptyWyTrack)
        #expect(fallbackLyric != nil && !(fallbackLyric?.lrc.isEmpty ?? true), "Expected cross-platform fallback lyrics for no-lyric WY track")
    }
}
