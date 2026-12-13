import AppKit
import Foundation
import Observation
import SonoraAudio
import SonoraCore
import SonoraData
import SonoraLibrary
import SonoraLyrics
import SonoraPlugins
import SwiftUI
import UniformTypeIdentifiers

public enum SidebarDestination: Hashable, Sendable {
    case home
    case search
    case recentlyAdded
    case albums
    case artists
    case songs
    case losslessAndCue
    case favorites
    case playlist(String)
    case plugins
    case settings
}

public struct AlbumGroup: Identifiable, Hashable, Sendable {
    public var id: String { "\(album)|\(albumArtist)" }
    public var album: String
    public var albumArtist: String
    public var year: Int?
    public var artworkPath: String?
    public var artworkURL: String?
    public var tracks: [Track]
    public var maxQualityBadge: String
}

private struct BoundedLRUCache<Key: Hashable, Value> {
    private let capacity: Int
    private var storage: [Key: Value] = [:]
    private var order: [Key] = []

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    mutating func value(forKey key: Key) -> Value? {
        guard let val = storage[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return val
    }

    mutating func setValue(_ value: Value, forKey key: Key) {
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        storage[key] = value
        order.append(key)
        while order.count > capacity {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }
}

@MainActor
@Observable
public final class AppState {
    // Core subsystems
    public let store: SQLiteStore
    public let artworkCache: ArtworkCache
    public let scanner: LocalLibraryScanner
    public let pluginManager: PluginManager
    public let audioEngine: AudioEngine
    public let lyricsCoordinator: LyricsCoordinator
    public let systemMediaBridge: SystemMediaBridge
    public let themeManager: ThemeManager

    public var desktopLyricsPanel: DesktopLyricsPanel?
    public var menuBarController: MenuBarController?

    // Navigation & overlays
    public var selectedDestination: SidebarDestination = .home
    public var selectedAlbum: AlbumGroup?
    public var selectedArtistName: String?
    public var showImmersiveLyrics: Bool = false
    public var showQueueDrawer: Bool = false
    public var showEqualizerPopover: Bool = false
    public var showQualityPopover: Bool = false
    public var searchFocusNonce: Int = 0

    // Home Online Playlists (各大平台网络歌单广场)
    public var homePlatform: String = "wy"
    public var homeSelectedTag: String = "全部"
    public var homePlaylists: [RemotePlaylist] = []
    public var homePage: Int = 1
    public var homeHasMore: Bool = false
    public var isLoadingHomePlaylists: Bool = false
    public var selectedRemotePlaylist: RemotePlaylist?
    public var selectedRemotePlaylistDetail: RemotePlaylistDetail?
    public var isLoadingRemotePlaylistDetail: Bool = false
    private var homePlaylistCache = BoundedLRUCache<String, RemotePlaylistPage>(capacity: 24)
    private var remotePlaylistDetailCache = BoundedLRUCache<String, RemotePlaylistDetail>(capacity: 10)
    private var homeFetchGeneration: UInt64 = 0

    public func requestSearchFocus() {
        selectedDestination = .search
        showImmersiveLyrics = false
        searchFocusNonce &+= 1
    }

    // Library data
    public var allTracks: [Track] = []
    public var favoriteTracks: [Track] = []
    public private(set) var favoriteTrackIDs: Set<String> = []
    public var playlists: [Playlist] = []
    public var selectedPlaylistTracks: [Track] = []
    public var showImportPlaylistSheet: Bool = false
    public var isImportingRemotePlaylist: Bool = false
    public var playlistImportError: String?
    public var syncingPlaylistIDs: Set<String> = []
    public var playlistSyncMessage: String?
    public var watchedFolders: [WatchedFolder] = []
    public var recentlyPlayed: [PlayHistoryEntry] = []
    public var isScanning: Bool = false
    public var scanProgress: ScanProgress?

    // Search & Plugins
    public var searchQuery: String = ""
    public var selectedSearchPlatform: String? = nil
    public var activeLXPlatforms: [String] = []
    public var localSearchResults: [Track] = []
    public var remoteSearchPages: [SearchResultPage] = []
    public var isSearchingRemote: Bool = false
    public var installedPlugins: [InstalledPluginRecord] = []
    public var selectedPluginLogs: [PluginDiagnosticLog] = []
    public var pluginUpdateAlerts: [String: PluginUpdateAlert] = [:]
    public var updatingPluginIDs: Set<String> = []
    public var isImportingRemotePlugin: Bool = false
    public var pluginErrorBanner: String?
    public var pluginSuccessBanner: String?

    // Playback & Queue
    public var queue: [Track] = []
    public var currentQueueIndex: Int?
    public var currentTrack: Track?
    public var currentArtworkImage: NSImage?
    public var playbackState: PlaybackState = .stopped
    public var currentTime: TimeInterval = 0
    public var duration: TimeInterval = 0
    public var formatInfo = SonoraCore.AudioFormatInfo()
    public var spectrumBands: [Float] = Array(repeating: 0, count: 32)
    public var volume: Float = 0.85
    public var isShuffle: Bool = false
    public var repeatMode: RepeatMode = .off
    public var equalizerState = EqualizerState()

    // Third-party quality switching
    public var qualityPreference = QualityPreference()
    public var currentPlayingQuality: AudioQuality?
    public var availableQualitiesForCurrentTrack: [AudioQuality] = []
    public var isSwitchingQuality: Bool = false
    public var qualitySwitchError: String?
    public var playbackErrorMessage: String?

    // Lyrics & System controls
    public var lyricDocument = LyricDocument()
    public var activeLyricIndex: Int?
    public var showDesktopLyrics: Bool = false {
        didSet {
            desktopLyricsPanel?.setVisible(showDesktopLyrics)
            persistSetting(key: "showDesktopLyrics", value: showDesktopLyrics)
        }
    }
    public var desktopLyricsLocked: Bool = false {
        didSet {
            desktopLyricsPanel?.setClickThroughLocked(desktopLyricsLocked)
            menuBarController?.refreshStatusTitle()
            persistSetting(key: "desktopLyricsLocked", value: desktopLyricsLocked)
        }
    }
    public var desktopLyricsFontSize: Double = 24 {
        didSet { persistSetting(key: "desktopLyricsFontSize", value: desktopLyricsFontSize) }
    }
    public var desktopLyricsShowTranslation: Bool = true {
        didSet { persistSetting(key: "desktopLyricsShowTranslation", value: desktopLyricsShowTranslation) }
    }
    public var showMenuBarLyrics: Bool = true {
        didSet {
            menuBarController?.refreshStatusTitle()
            persistSetting(key: "showMenuBarLyrics", value: showMenuBarLyrics)
        }
    }

    @ObservationIgnored private let artworkMemoryCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 128 * 1024 * 1024
        return cache
    }()
    @ObservationIgnored private var pendingSettingWriters: [String: @Sendable () async -> Void] = [:]
    @ObservationIgnored private var activeSettingPersistTasks: [String: Task<Void, Never>] = [:]
    private var playGeneration: UInt64 = 0
    private var qualitySwitchGeneration: UInt64 = 0
    private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var playlistAutoSyncTask: Task<Void, Never>?
    private var lastNowPlayingPushTime: CFAbsoluteTime = 0
    private var lastNowPlayingState: PlaybackState = .stopped
    private var didBootstrap = false
    private var keyMonitor: Any?

    public init(
        databaseURL: URL? = nil,
        artworkDirectoryURL: URL? = nil,
        pluginsDirectoryURL: URL? = nil,
        enableBuiltInLXCatalog: Bool = true
    ) throws {
        let store = try SQLiteStore(databaseURL: databaseURL)
        let artCache = try ArtworkCache(directoryURL: artworkDirectoryURL)
        let pm = try PluginManager(
            store: store,
            pluginsDirectory: pluginsDirectoryURL,
            enableBuiltInLXCatalog: enableBuiltInLXCatalog
        )
        self.store = store
        self.artworkCache = artCache
        self.scanner = LocalLibraryScanner(store: store, artworkCache: artCache)
        self.pluginManager = pm
        self.audioEngine = AudioEngine()
        self.lyricsCoordinator = LyricsCoordinator { track in
            await pm.fetchLyric(for: track)
        }
        self.systemMediaBridge = SystemMediaBridge()
        self.themeManager = ThemeManager()

        wireAudioEngineCallbacks()
        wireSystemMediaBridge()
    }

    public func bootstrapIfNeeded(attachSystemUI: Bool = true) async {
        guard !didBootstrap else { return }
        didBootstrap = true

        // Restore persisted settings
        if let savedTheme: SonoraThemeID = try? await store.getSetting(key: "selectedTheme", as: SonoraThemeID.self) {
            themeManager.selectedTheme = savedTheme
        }
        if let savedQP: QualityPreference = try? await store.getSetting(key: "qualityPreference", as: QualityPreference.self) {
            qualityPreference = savedQP
        }
        if let savedEQ: EqualizerState = try? await store.getSetting(key: "equalizerState", as: EqualizerState.self) {
            equalizerState = savedEQ
            audioEngine.applyEQ(savedEQ)
        }
        if let savedVol: Float = try? await store.getSetting(key: "volume", as: Float.self) {
            volume = savedVol
            audioEngine.setVolume(savedVol)
        }
        if let savedMenuLyrics: Bool = try? await store.getSetting(key: "showMenuBarLyrics", as: Bool.self) {
            showMenuBarLyrics = savedMenuLyrics
        }
        if let savedFontSize: Double = try? await store.getSetting(key: "desktopLyricsFontSize", as: Double.self) {
            desktopLyricsFontSize = savedFontSize
        }
        if let savedShowTrans: Bool = try? await store.getSetting(key: "desktopLyricsShowTranslation", as: Bool.self) {
            desktopLyricsShowTranslation = savedShowTrans
        }
        if let savedLocked: Bool = try? await store.getSetting(key: "desktopLyricsLocked", as: Bool.self) {
            desktopLyricsLocked = savedLocked
        }

        // Attach macOS desktop lyrics & menu bar controllers (skipped in headless unit tests)
        if attachSystemUI {
            if desktopLyricsPanel == nil {
                desktopLyricsPanel = DesktopLyricsPanel(appState: self)
            }
            if menuBarController == nil {
                menuBarController = MenuBarController(appState: self)
            }
        }
        if let savedDeskLyrics: Bool = try? await store.getSetting(key: "showDesktopLyrics", as: Bool.self) {
            showDesktopLyrics = savedDeskLyrics
        }
        if attachSystemUI {
            desktopLyricsPanel?.setClickThroughLocked(desktopLyricsLocked)
            systemMediaBridge.installCommandsIfNeeded()
            installSpacebarShortcutMonitor()
        }

        await reloadLibraryAndPlaylists()
        await pluginManager.setOnUpdateAlert { [weak self] alert in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pluginUpdateAlerts[alert.pluginId] = alert
            }
        }
        _ = try? await pluginManager.loadAll()
        await refreshPluginsState()
        if let preferredPlatform = activeLXPlatforms.first, !activeLXPlatforms.contains(homePlatform) {
            homePlatform = preferredPlatform
            homeSelectedTag = LXPlatformCatalogProvider.playlistTags(for: preferredPlatform).first?.value ?? ""
        }
        menuBarController?.refreshStatusTitle()
        await loadHomePlaylists(forceRefresh: false)
        if attachSystemUI {
            startPeriodicPlaylistAutoSync()
            Task { @MainActor [weak self] in
                await self?.syncAllAutoSyncPlaylists(force: false)
            }
        }
    }

    // MARK: - Home Online Playlists (歌单广场)

    public var homeAvailablePlatforms: [String] {
        activeLXPlatforms.isEmpty ? LXPlatformInfo.searchablePlatformKeys : activeLXPlatforms
    }

    public var homeTagOptions: [PlaylistTagOption] {
        LXPlatformCatalogProvider.playlistTags(for: homePlatform)
    }

    public func selectHomePlatform(_ platform: String) {
        let normalized = platform.lowercased()
        guard normalized != homePlatform || homePlaylists.isEmpty else { return }
        homePlatform = normalized
        homeSelectedTag = LXPlatformCatalogProvider.playlistTags(for: normalized).first?.value ?? ""
        selectedRemotePlaylist = nil
        selectedRemotePlaylistDetail = nil
        Task { @MainActor in
            await loadHomePlaylists(forceRefresh: false)
        }
    }

    public func selectHomeTag(_ tagValue: String) {
        guard tagValue != homeSelectedTag else { return }
        homeSelectedTag = tagValue
        Task { @MainActor in
            await loadHomePlaylists(forceRefresh: false)
        }
    }

    public func loadHomePlaylists(forceRefresh: Bool = false) async {
        let cacheKey = "\(homePlatform)::\(homeSelectedTag)"
        if !forceRefresh, let cached = homePlaylistCache.value(forKey: cacheKey), !cached.playlists.isEmpty {
            homePlaylists = cached.playlists
            homePage = cached.page
            homeHasMore = cached.hasMore
            isLoadingHomePlaylists = false
            return
        }

        homeFetchGeneration &+= 1
        let gen = homeFetchGeneration
        isLoadingHomePlaylists = true
        let platform = homePlatform
        let tag = homeSelectedTag

        let pageResult = await pluginManager.fetchRemotePlaylists(platform: platform, tagValue: tag, page: 1, limit: 24)
        guard homeFetchGeneration == gen else { return }
        homePlaylists = pageResult.playlists
        homePage = pageResult.page
        homeHasMore = pageResult.hasMore
        isLoadingHomePlaylists = false
        if !pageResult.playlists.isEmpty {
            homePlaylistCache.setValue(pageResult, forKey: cacheKey)
        }
    }

    public func loadMoreHomePlaylists() async {
        guard !isLoadingHomePlaylists, homeHasMore else { return }
        let nextPage = homePage + 1
        homeFetchGeneration &+= 1
        let gen = homeFetchGeneration
        isLoadingHomePlaylists = true
        let platform = homePlatform
        let tag = homeSelectedTag

        let pageResult = await pluginManager.fetchRemotePlaylists(platform: platform, tagValue: tag, page: nextPage, limit: 24)
        guard homeFetchGeneration == gen else { return }
        let existingIds = Set(homePlaylists.map(\.id))
        let appended = pageResult.playlists.filter { !existingIds.contains($0.id) }
        homePlaylists.append(contentsOf: appended)
        homePage = pageResult.page
        homeHasMore = pageResult.hasMore && !appended.isEmpty
        isLoadingHomePlaylists = false
        homePlaylistCache.setValue(
            RemotePlaylistPage(
                playlists: homePlaylists,
                page: homePage,
                hasMore: homeHasMore,
                sourceKey: platform
            ),
            forKey: "\(platform)::\(tag)"
        )
    }

    public func openRemotePlaylist(_ playlist: RemotePlaylist) {
        selectedRemotePlaylist = playlist
        if let cached = remotePlaylistDetailCache.value(forKey: playlist.id) {
            selectedRemotePlaylistDetail = cached
            isLoadingRemotePlaylistDetail = false
            return
        }
        selectedRemotePlaylistDetail = nil
        isLoadingRemotePlaylistDetail = true
        let targetId = playlist.id
        Task { @MainActor [weak self] in
            guard let self else { return }
            let detail = await self.pluginManager.fetchRemotePlaylistDetail(playlist: playlist, limit: 100)
            guard self.selectedRemotePlaylist?.id == targetId else { return }
            self.selectedRemotePlaylistDetail = detail
            self.isLoadingRemotePlaylistDetail = false
            if !detail.tracks.isEmpty {
                self.remotePlaylistDetailCache.setValue(detail, forKey: targetId)
            }
        }
    }

    public func playRemotePlaylistImmediately(_ playlist: RemotePlaylist) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let detail: RemotePlaylistDetail
            if let cached = self.remotePlaylistDetailCache.value(forKey: playlist.id), !cached.tracks.isEmpty {
                detail = cached
            } else {
                detail = await self.pluginManager.fetchRemotePlaylistDetail(playlist: playlist, limit: 100)
                if !detail.tracks.isEmpty {
                    self.remotePlaylistDetailCache.setValue(detail, forKey: playlist.id)
                }
            }
            if let first = detail.tracks.first {
                self.play(track: first, in: detail.tracks)
            }
        }
    }

    private func refreshPluginsState() async {
        installedPlugins = await pluginManager.allRecords()
        activeLXPlatforms = await pluginManager.activeLXPlatformKeys()
        pluginUpdateAlerts = await pluginManager.allUpdateAlerts()
    }

    // MARK: - Computed Library Views

    public var albums: [AlbumGroup] {
        let localAndCue = allTracks.filter { $0.sourceKind != .remotePlugin }
        let grouped = Dictionary(grouping: localAndCue) { track in
            "\(track.album)|\(track.albumArtist)"
        }
        return grouped.values.map { tracks in
            let sorted = tracks.sorted {
                ($0.discNumber ?? 1, $0.trackNumber ?? 999, $0.title) < ($1.discNumber ?? 1, $1.trackNumber ?? 999, $1.title)
            }
            let first = sorted[0]
            let badge = sorted.map(\.formatInfo).contains(where: \.isHiRes) ? "Hi-Res Lossless"
                : (sorted.map(\.formatInfo).contains(where: \.isLossless) ? "Lossless" : first.primaryQualityBadge)
            return AlbumGroup(
                album: first.album,
                albumArtist: first.albumArtist,
                year: first.year,
                artworkPath: sorted.compactMap(\.artworkPath).first,
                artworkURL: sorted.compactMap(\.artworkURL).first,
                tracks: sorted,
                maxQualityBadge: badge
            )
        }
        .sorted { $0.album.localizedStandardCompare($1.album) == .orderedAscending }
    }

    public var artists: [(name: String, tracks: [Track])] {
        let localAndCue = allTracks.filter { $0.sourceKind != .remotePlugin }
        let grouped = Dictionary(grouping: localAndCue) { $0.artist }
        return grouped
            .map { (name: $0.key, tracks: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func isFavorite(_ track: Track) -> Bool {
        favoriteTrackIDs.contains(track.id)
    }

    public var losslessAndCueTracks: [Track] {
        allTracks.filter { $0.sourceKind == .cue || $0.formatInfo.isLossless }
    }

    public var activeLyricLine: LyricLine? {
        guard let idx = activeLyricIndex, idx >= 0, idx < lyricDocument.lines.count else { return nil }
        return lyricDocument.lines[idx]
    }

    public var upNextTracks: [Track] {
        guard let idx = currentQueueIndex, idx + 1 < queue.count else { return [] }
        return Array(queue[(idx + 1)...])
    }

    // MARK: - Library & Folder Management

    public func reloadLibraryAndPlaylists() async {
        allTracks = (try? await store.fetchAllTracks(sourceKinds: [.local, .cue])) ?? []
        let fetchedFavorites = (try? await store.fetchFavoriteTracks()) ?? []
        favoriteTracks = fetchedFavorites
        favoriteTrackIDs = Set(fetchedFavorites.map(\.id))
        if let currentId = currentTrack?.id {
            currentTrack?.isFavorite = favoriteTrackIDs.contains(currentId)
        }
        playlists = (try? await store.fetchPlaylists()) ?? []
        watchedFolders = (try? await store.fetchWatchedFolders()) ?? []
        recentlyPlayed = (try? await store.fetchRecentlyPlayed(limit: 40)) ?? []

        if case .playlist(let plId) = selectedDestination {
            selectedPlaylistTracks = (try? await store.fetchPlaylistTracks(playlistId: plId)) ?? []
        }
    }

    public func promptAndAddMusicFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择本地音乐文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "导入扫描"
        guard panel.runModal() == .OK else { return }

        let urls = panel.urls
        Task {
            for url in urls {
                await scanMusicFolder(url)
            }
        }
    }

    public func scanMusicFolder(_ url: URL) async {
        isScanning = true
        let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        _ = try? await scanner.scanFolder(url: url, bookmarkData: bookmark) { [weak self] progress in
            Task { @MainActor [weak self] in
                self?.scanProgress = progress
            }
        }
        isScanning = false
        scanProgress = nil
        await reloadLibraryAndPlaylists()
    }

    public func rescanAllFolders() async {
        for folder in watchedFolders {
            let url = URL(fileURLWithPath: folder.path)
            await scanMusicFolder(url)
        }
    }

    public func removeWatchedFolder(_ folder: WatchedFolder) async {
        try? await store.deleteLocalTracks(inFolder: folder.path)
        try? await store.removeWatchedFolder(id: folder.id)
        await reloadLibraryAndPlaylists()
    }

    // MARK: - Playlists & Favorites

    public func toggleFavorite(_ track: Track) async {
        try? await store.upsertTracks([track])
        if let newFav = try? await store.toggleFavorite(trackId: track.id) {
            if newFav {
                favoriteTrackIDs.insert(track.id)
                if !favoriteTracks.contains(where: { $0.id == track.id }) {
                    var favoritedTrack = track
                    favoritedTrack.isFavorite = true
                    favoriteTracks.insert(favoritedTrack, at: 0)
                }
            } else {
                favoriteTrackIDs.remove(track.id)
                favoriteTracks.removeAll { $0.id == track.id }
            }
            if currentTrack?.id == track.id {
                currentTrack?.isFavorite = newFav
            }
            if let idx = allTracks.firstIndex(where: { $0.id == track.id }) {
                allTracks[idx].isFavorite = newFav
            }
            if let qIdx = queue.firstIndex(where: { $0.id == track.id }) {
                queue[qIdx].isFavorite = newFav
            }
        }
        await reloadLibraryAndPlaylists()
    }

    public func createPlaylist(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let pl = try? await store.createPlaylist(name: trimmed) {
            await reloadLibraryAndPlaylists()
            selectedDestination = .playlist(pl.id)
            selectedPlaylistTracks = []
        }
    }

    public func deletePlaylist(_ playlist: Playlist) async {
        try? await store.deletePlaylist(id: playlist.id)
        if case .playlist(let id) = selectedDestination, id == playlist.id {
            selectedDestination = .recentlyAdded
        }
        await reloadLibraryAndPlaylists()
    }

    public func addTrack(_ track: Track, to playlist: Playlist) async {
        try? await store.addTracksToPlaylist(playlistId: playlist.id, tracks: [track])
        await reloadLibraryAndPlaylists()
    }

    public func loadPlaylistTracks(playlistId: String) async {
        selectedPlaylistTracks = (try? await store.fetchPlaylistTracks(playlistId: playlistId)) ?? []
        if let pl = playlists.first(where: { $0.id == playlistId }), pl.isRemoteSynced && pl.autoSync {
            Task { @MainActor [weak self] in
                await self?.syncRemotePlaylist(id: playlistId, force: false, silent: true)
            }
        }
    }

    // MARK: - Remote Playlist Import, Save & Auto-Sync

    public func savedPlaylist(for remote: RemotePlaylist) -> Playlist? {
        let key = remote.sourceKey.lowercased()
        return playlists.first {
            $0.remoteSourceKey?.lowercased() == key && $0.remotePlaylistId == remote.remoteId
        }
    }

    public func isRemotePlaylistSaved(_ remote: RemotePlaylist) -> Bool {
        savedPlaylist(for: remote) != nil
    }

    @discardableResult
    public func importRemotePlaylist(
        shareInput: String,
        preferredPlatform: String? = nil,
        autoSync: Bool = true
    ) async -> Playlist? {
        let trimmed = shareInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            playlistImportError = "请粘贴歌单分享链接或歌单 ID。"
            return nil
        }

        playlistImportError = nil
        playlistSyncMessage = nil
        isImportingRemotePlaylist = true
        defer { isImportingRemotePlaylist = false }

        guard let resolved = await pluginManager.resolveAndFetchRemotePlaylist(
            fromShareInput: trimmed,
            preferredPlatform: preferredPlatform,
            limit: 10_000
        ) else {
            playlistImportError = "无法识别该歌单链接或拉取曲目失败，请确认歌单已设为公开（支持网易云、QQ 音乐、酷我、酷狗、咪咕）。"
            return nil
        }

        let pl = resolved.detail.playlist
        let tracks = resolved.detail.tracks
        do {
            let saved = try await store.upsertRemotePlaylist(
                remoteSourceKey: pl.sourceKey,
                remotePlaylistId: pl.remoteId,
                remoteShareURL: resolved.resolvedShareURL ?? trimmed,
                name: pl.title,
                descriptionText: pl.descriptionText,
                artworkURL: pl.coverURL,
                autoSync: autoSync,
                tracks: tracks
            )
            await reloadLibraryAndPlaylists()
            selectedDestination = .playlist(saved.id)
            selectedPlaylistTracks = (try? await store.fetchPlaylistTracks(playlistId: saved.id)) ?? tracks
            playlistSyncMessage = "已导入「\(saved.name)」（共 \(tracks.count) 首）"
            return saved
        } catch {
            playlistImportError = "保存歌单失败：\(error.localizedDescription)"
            return nil
        }
    }

    public func toggleSaveRemotePlaylist(_ remote: RemotePlaylist, prefetchedTracks: [Track]? = nil) async {
        if let existing = savedPlaylist(for: remote) {
            await deletePlaylist(existing)
            playlistSyncMessage = "已取消收藏歌单「\(existing.name)」"
            return
        }

        let detail: RemotePlaylistDetail
        if let prefetchedTracks, !prefetchedTracks.isEmpty {
            detail = RemotePlaylistDetail(playlist: remote, tracks: prefetchedTracks)
        } else {
            detail = await pluginManager.fetchRemotePlaylistDetail(playlist: remote, limit: 10_000)
        }

        do {
            let saved = try await store.upsertRemotePlaylist(
                remoteSourceKey: detail.playlist.sourceKey,
                remotePlaylistId: detail.playlist.remoteId,
                remoteShareURL: nil,
                name: detail.playlist.title.isEmpty ? remote.title : detail.playlist.title,
                descriptionText: detail.playlist.descriptionText.isEmpty ? remote.descriptionText : detail.playlist.descriptionText,
                artworkURL: detail.playlist.coverURL ?? remote.coverURL,
                autoSync: true,
                tracks: detail.tracks
            )
            await reloadLibraryAndPlaylists()
            playlistSyncMessage = "已收藏歌单「\(saved.name)」到播放列表并开启自动更新"
        } catch {
            playlistImportError = "收藏歌单失败：\(error.localizedDescription)"
        }
    }

    public func setPlaylistAutoSync(id: String, enabled: Bool) async {
        try? await store.setPlaylistAutoSync(id: id, enabled: enabled)
        await reloadLibraryAndPlaylists()
        if enabled {
            await syncRemotePlaylist(id: id, force: true, silent: false)
        }
    }

    public func syncRemotePlaylist(id: String, force: Bool = false, silent: Bool = false) async {
        guard !syncingPlaylistIDs.contains(id) else { return }
        guard let playlist = playlists.first(where: { $0.id == id }),
              let src = playlist.remoteSourceKey, !src.isEmpty,
              let rid = playlist.remotePlaylistId, !rid.isEmpty else {
            return
        }

        if !force, let lastSynced = playlist.lastSyncedAt, Date().timeIntervalSince(lastSynced) < 300 {
            return
        }

        syncingPlaylistIDs.insert(id)
        defer { syncingPlaylistIDs.remove(id) }

        let seed = RemotePlaylist(
            remoteId: rid,
            sourceKey: src,
            title: playlist.name,
            descriptionText: playlist.descriptionText,
            coverURL: playlist.artworkURL
        )
        let detail = await pluginManager.fetchRemotePlaylistDetail(playlist: seed, limit: 10_000)

        // Never wipe existing tracks on a transient network error
        if detail.tracks.isEmpty && playlist.trackCount > 0 {
            if !silent {
                playlistSyncMessage = "同步失败：未能获取到远端曲目，已保留本地缓存"
            }
            return
        }

        let oldIds = Set(((try? await store.fetchPlaylistTracks(playlistId: id)) ?? []).map(\.id))
        let newIds = Set(detail.tracks.map(\.id))
        let added = newIds.subtracting(oldIds).count
        let removed = oldIds.subtracting(newIds).count

        do {
            _ = try await store.replacePlaylistTracks(
                playlistId: id,
                name: detail.playlist.title.isEmpty ? nil : detail.playlist.title,
                descriptionText: detail.playlist.descriptionText.isEmpty ? nil : detail.playlist.descriptionText,
                artworkURL: detail.playlist.coverURL,
                tracks: detail.tracks,
                markSyncedNow: true
            )
            await reloadLibraryAndPlaylists()
            if case .playlist(let activeId) = selectedDestination, activeId == id {
                selectedPlaylistTracks = (try? await store.fetchPlaylistTracks(playlistId: id)) ?? detail.tracks
            }
            if !silent {
                if added > 0 && removed > 0 {
                    playlistSyncMessage = "同步完成：新增 \(added) 首，移除 \(removed) 首"
                } else if added > 0 {
                    playlistSyncMessage = "同步完成：新增 \(added) 首歌曲"
                } else if removed > 0 {
                    playlistSyncMessage = "同步完成：移除 \(removed) 首已删歌曲"
                } else {
                    playlistSyncMessage = "已是最新（共 \(detail.tracks.count) 首）"
                }
            }
        } catch {
            if !silent {
                playlistSyncMessage = "同步失败：\(error.localizedDescription)"
            }
        }
    }

    public func syncAllAutoSyncPlaylists(force: Bool = false) async {
        let targets = playlists.filter { $0.isRemoteSynced && $0.autoSync }
        for pl in targets {
            await syncRemotePlaylist(id: pl.id, force: force, silent: true)
        }
    }

    private func startPeriodicPlaylistAutoSync() {
        playlistAutoSyncTask?.cancel()
        playlistAutoSyncTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1800)) // 30 minutes
                guard !Task.isCancelled, let self else { break }
                await self.syncAllAutoSyncPlaylists(force: false)
            }
        }
    }

    // MARK: - Search & Plugins

    public func scheduleSearch(immediate: Bool = false) {
        searchTask?.cancel()
        searchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if !immediate {
                try? await Task.sleep(for: .milliseconds(320))
            }
            guard !Task.isCancelled else { return }
            await self.performSearch()
        }
    }

    public func performSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            localSearchResults = allTracks
            remoteSearchPages = []
            isSearchingRemote = false
            return
        }
        localSearchResults = (try? await store.searchTracks(query: q)) ?? []
        isSearchingRemote = true
        let pages = await pluginManager.searchAllCatalogs(
            query: q,
            platformFilter: selectedSearchPlatform,
            page: 1,
            limit: 25
        )
        guard !Task.isCancelled, searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == q else {
            return
        }
        remoteSearchPages = pages
        isSearchingRemote = false
    }

    public func promptAndInstallPlugin() {
        let panel = NSOpenPanel()
        panel.title = "导入音乐源 JS 插件（支持 LX 自定义源 / Sonora 目录源）"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.javaScript, .sourceCode]
        panel.prompt = "导入插件"
        guard panel.runModal() == .OK else { return }

        let urls = panel.urls
        Task {
            for url in urls {
                await installPlugin(from: url)
            }
        }
    }

    public func installPlugin(from url: URL) async {
        pluginErrorBanner = nil
        pluginSuccessBanner = nil
        do {
            let record = try await pluginManager.installPlugin(from: url)
            await refreshPluginsState()
            selectedPluginLogs = await pluginManager.logs(for: record.id)
            if let err = record.lastError {
                pluginErrorBanner = err
            } else {
                pluginSuccessBanner = "已成功导入「\(record.metadata.name)」"
            }
        } catch {
            pluginErrorBanner = error.localizedDescription
        }
    }

    public func installPlugin(fromRemoteURLString rawURL: String) async -> Bool {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            pluginErrorBanner = "请输入有效的 http:// 或 https:// 音源脚本链接。"
            return false
        }

        pluginErrorBanner = nil
        pluginSuccessBanner = nil
        isImportingRemotePlugin = true
        defer { isImportingRemotePlugin = false }

        do {
            let outcome = try await pluginManager.installPlugin(fromRemoteURL: url)
            switch outcome {
            case .updatedInPlace(let record):
                await refreshPluginsState()
                selectedPluginLogs = await pluginManager.logs(for: record.id)
                if let err = record.lastError {
                    pluginErrorBanner = err
                } else {
                    pluginSuccessBanner = "已从远程链接导入「\(record.metadata.name)」"
                }
                return true
            case .webPageRequired(let pageURL):
                NSWorkspace.shared.open(pageURL)
                pluginSuccessBanner = "该地址为网页而非 .js 脚本，已在浏览器中打开；下载脚本后拖入此处即可导入。"
                return true
            }
        } catch {
            pluginErrorBanner = error.localizedDescription
            return false
        }
    }

    public func resolvedUpdateURL(for pluginId: String) -> URL? {
        if let raw = pluginUpdateAlerts[pluginId]?.updateURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: raw),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return url
        }
        if let homepage = installedPlugins.first(where: { $0.id == pluginId })?.metadata.homepage.trimmingCharacters(in: .whitespacesAndNewlines),
           let url = URL(string: homepage),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return url
        }
        return nil
    }

    public func applyRemoteUpdate(for pluginId: String) async {
        guard let url = resolvedUpdateURL(for: pluginId) else {
            pluginErrorBanner = "该音源未提供远程更新下载链接，请手动下载新版 .js 后导入。"
            return
        }
        guard !updatingPluginIDs.contains(pluginId) else { return }

        pluginErrorBanner = nil
        pluginSuccessBanner = nil
        updatingPluginIDs.insert(pluginId)
        defer { updatingPluginIDs.remove(pluginId) }

        do {
            let outcome = try await pluginManager.updatePluginInPlace(id: pluginId, fromRemoteURL: url)
            switch outcome {
            case .updatedInPlace(let updated):
                await refreshPluginsState()
                selectedPluginLogs = await pluginManager.logs(for: updated.id)
                let ver = updated.metadata.version.hasPrefix("v") || updated.metadata.version.hasPrefix("V")
                    ? updated.metadata.version
                    : "v\(updated.metadata.version)"
                pluginSuccessBanner = "「\(updated.metadata.name)」已在线更新至 \(ver)"
            case .webPageRequired(let pageURL):
                NSWorkspace.shared.open(pageURL)
                pluginSuccessBanner = "该更新地址为网页，已在浏览器中打开；下载新版 .js 脚本后拖入此处即可更新。"
            }
        } catch {
            pluginErrorBanner = error.localizedDescription
        }
    }

    public func openPluginUpdateURL(for pluginId: String) {
        guard let url = resolvedUpdateURL(for: pluginId) else { return }
        NSWorkspace.shared.open(url)
    }

    public func dismissPluginUpdateAlert(for pluginId: String) async {
        pluginUpdateAlerts.removeValue(forKey: pluginId)
        await pluginManager.dismissUpdateAlert(for: pluginId)
    }

    public func loadBundledSamplePlugins() async {
        pluginErrorBanner = nil
        var candidateDirs: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            candidateDirs.append(resURL.appendingPathComponent("SamplePlugins"))
        }
        let repoSampleDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/SamplePlugins")
        candidateDirs.append(repoSampleDir)

        for dir in candidateDirs where FileManager.default.fileExists(atPath: dir.path) {
            try? await pluginManager.installSamplePlugins(from: dir)
            break
        }
        await refreshPluginsState()
    }

    public func setPluginEnabled(id: String, enabled: Bool) async {
        try? await pluginManager.setPluginEnabled(id: id, enabled: enabled)
        await refreshPluginsState()
    }

    public func setPrimaryStreamSource(id: String) async {
        try? await pluginManager.setPrimaryStreamSource(id: id)
        await refreshPluginsState()
    }

    public func reloadPlugin(id: String) async {
        try? await pluginManager.reloadPlugin(id: id)
        await refreshPluginsState()
        selectedPluginLogs = await pluginManager.logs(for: id)
    }

    public func removePlugin(id: String) async {
        try? await pluginManager.removePlugin(id: id)
        await refreshPluginsState()
    }

    public func refreshPluginLogs(id: String) async {
        selectedPluginLogs = await pluginManager.logs(for: id)
    }

    // MARK: - Playback & Dynamic Third-Party Quality Switching

    /// Synchronously computes supported qualities for a track from active third-party LX source capabilities.
    public func availableQualitiesSync(for track: Track) -> [AudioQuality] {
        guard track.isRemote else {
            return track.availableQualities
        }

        let lxRecords = installedPlugins.filter { $0.kind == .lxCustomSource && $0.isEnabled }
        let ordered = lxRecords.sorted { $0.isPrimaryStreamSource && !$1.isPrimaryStreamSource }

        for rec in ordered {
            if let cap = rec.capabilities.first(where: { $0.sourceKey == track.sourceKey }) {
                if track.availableQualities.isEmpty {
                    return cap.qualities
                }
                let trackSet = Set(track.availableQualities)
                let matched = cap.qualities.filter { trackSet.contains($0) }
                return matched.isEmpty ? cap.qualities : matched
            }
        }
        return track.availableQualities
    }

    public func play(track: Track, in contextList: [Track]? = nil, requestedQuality: AudioQuality? = nil) {
        playbackErrorMessage = nil
        qualitySwitchError = nil

        if let contextList, !contextList.isEmpty {
            if let foundIdx = contextList.firstIndex(where: { $0.id == track.id }) {
                queue = contextList
                currentQueueIndex = foundIdx
            } else {
                queue = contextList + [track]
                currentQueueIndex = queue.count - 1
            }
        } else if let existingIdx = queue.firstIndex(where: { $0.id == track.id }) {
            currentQueueIndex = existingIdx
        } else {
            queue.append(track)
            currentQueueIndex = queue.count - 1
        }

        playCurrentTrack(track, requestedQuality: requestedQuality)
    }

    public func playNext(track: Track) {
        if queue.isEmpty {
            play(track: track)
            return
        }
        let insertIndex = min((currentQueueIndex ?? 0) + 1, queue.count)
        queue.insert(track, at: insertIndex)
    }

    public func playFromQueue(at index: Int) {
        guard index >= 0, index < queue.count else { return }
        currentQueueIndex = index
        playCurrentTrack(queue[index], requestedQuality: nil)
    }

    public func removeFromQueue(at index: Int) {
        guard index >= 0, index < queue.count else { return }
        if index == currentQueueIndex { return }
        queue.remove(at: index)
        if let cur = currentQueueIndex, index < cur {
            currentQueueIndex = cur - 1
        }
    }

    public func clearUpNext() {
        guard let cur = currentQueueIndex, cur < queue.count else {
            queue.removeAll()
            currentQueueIndex = nil
            return
        }
        queue = [queue[cur]]
        currentQueueIndex = 0
    }

    public func togglePlayPause() {
        if currentTrack == nil, let first = allTracks.first {
            play(track: first, in: allTracks)
            return
        }
        audioEngine.togglePlayPause()
    }

    public func nextTrack() {
        guard !queue.isEmpty else { return }
        if isShuffle && queue.count > 1 {
            var nextIdx = Int.random(in: 0..<queue.count)
            if nextIdx == currentQueueIndex {
                nextIdx = (nextIdx + 1) % queue.count
            }
            currentQueueIndex = nextIdx
            playCurrentTrack(queue[nextIdx], requestedQuality: nil)
            return
        }
        let current = currentQueueIndex ?? -1
        let nextIdx = current + 1
        if nextIdx < queue.count {
            currentQueueIndex = nextIdx
            playCurrentTrack(queue[nextIdx], requestedQuality: nil)
        } else if repeatMode == .all {
            currentQueueIndex = 0
            playCurrentTrack(queue[0], requestedQuality: nil)
        } else {
            audioEngine.stop()
        }
    }

    public func previousTrack() {
        if currentTime > 3.5 {
            seek(to: 0)
            return
        }
        guard !queue.isEmpty else { return }
        let current = currentQueueIndex ?? 0
        let prevIdx = current - 1
        if prevIdx >= 0 {
            currentQueueIndex = prevIdx
            playCurrentTrack(queue[prevIdx], requestedQuality: nil)
        } else if repeatMode == .all {
            let last = queue.count - 1
            currentQueueIndex = last
            playCurrentTrack(queue[last], requestedQuality: nil)
        } else {
            seek(to: 0)
        }
    }

    public func seek(to seconds: TimeInterval) {
        audioEngine.seek(to: seconds)
    }

    public func updateVolume(_ value: Float) {
        volume = min(max(value, 0), 1)
        audioEngine.setVolume(volume)
        persistSetting(key: "volume", value: volume)
    }

    public func updateEqualizer(_ newState: EqualizerState) {
        equalizerState = newState
        audioEngine.applyEQ(newState)
        persistSetting(key: "equalizerState", value: newState)
    }

    public func setTheme(_ theme: SonoraThemeID) {
        themeManager.selectedTheme = theme
        persistSetting(key: "selectedTheme", value: theme)
    }

    public func updateQualityPreference(_ pref: QualityPreference) {
        qualityPreference = pref
        persistSetting(key: "qualityPreference", value: pref)
    }

    /// Switches quality for the currently playing remote track while preserving the exact playback position!
    public func switchQuality(to targetQuality: AudioQuality) async {
        guard let track = currentTrack, track.isRemote else { return }
        guard targetQuality != currentPlayingQuality else { return }

        let expectedPlayGen = playGeneration
        qualitySwitchGeneration &+= 1
        let switchGen = qualitySwitchGeneration
        isSwitchingQuality = true
        qualitySwitchError = nil

        do {
            let resolved = try await pluginManager.resolveStream(
                for: track,
                preferredQuality: targetQuality,
                allowFallback: false
            )
            guard playGeneration == expectedPlayGen, qualitySwitchGeneration == switchGen else {
                if qualitySwitchGeneration == switchGen {
                    isSwitchingQuality = false
                }
                return
            }
            try await audioEngine.switchStreamKeepingPosition(newStream: resolved, fallbackDuration: track.duration)
            guard playGeneration == expectedPlayGen, qualitySwitchGeneration == switchGen else {
                if qualitySwitchGeneration == switchGen {
                    isSwitchingQuality = false
                }
                return
            }
            currentPlayingQuality = resolved.quality
            formatInfo = audioEngine.currentSnapshot().formatInfo
            isSwitchingQuality = false
        } catch {
            if qualitySwitchGeneration == switchGen {
                isSwitchingQuality = false
                qualitySwitchError = error.localizedDescription
            }
        }
    }

    // MARK: - Artwork Helper

    private func cachedArtwork(forKey key: String) -> NSImage? {
        artworkMemoryCache.object(forKey: key as NSString)
    }

    private func storeCachedArtwork(_ image: NSImage, forKey key: String) {
        let cost = max(Int(image.size.width * image.size.height * 4), 1)
        artworkMemoryCache.setObject(image, forKey: key as NSString, cost: cost)
    }

    public func artworkImage(for track: Track) -> NSImage? {
        if let path = track.artworkPath {
            if let cached = cachedArtwork(forKey: path) {
                return cached
            }
            if let img = NSImage(contentsOfFile: path) {
                storeCachedArtwork(img, forKey: path)
                return img
            }
        }
        return nil
    }

    public func artworkImage(path: String?, remoteURL: String?) -> NSImage? {
        if let path {
            if let cached = cachedArtwork(forKey: path) { return cached }
            if let img = NSImage(contentsOfFile: path) {
                storeCachedArtwork(img, forKey: path)
                return img
            }
        }
        if let remoteURL {
            if let cached = cachedArtwork(forKey: remoteURL) { return cached }
        }
        return nil
    }

    // MARK: - Internal Playback Flow

    private func playCurrentTrack(_ track: Track, requestedQuality: AudioQuality?) {
        playGeneration &+= 1
        let gen = playGeneration

        var normalizedTrack = track
        normalizedTrack.isFavorite = favoriteTrackIDs.contains(track.id)
        currentTrack = normalizedTrack
        playbackState = .loading
        currentTime = 0
        duration = track.duration
        lyricDocument = LyricDocument()
        activeLyricIndex = nil
        qualitySwitchError = nil

        if track.isRemote {
            availableQualitiesForCurrentTrack = availableQualitiesSync(for: track)
        } else {
            availableQualitiesForCurrentTrack = track.availableQualities
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let loadedArt = await self.loadArtwork(for: track)
            guard self.playGeneration == gen else { return }
            self.currentArtworkImage = loadedArt
            self.themeManager.updateAura(with: loadedArt)

            // Resolve stream
            do {
                if track.isRemote {
                    let targetQ = requestedQuality ?? self.qualityPreference.preferredQuality
                    let allowFallback = (requestedQuality == nil) ? self.qualityPreference.allowAutomaticFallback : false
                    let refreshedQualities = await self.pluginManager.availableQualities(for: track)
                    if self.playGeneration == gen && !refreshedQualities.isEmpty {
                        self.availableQualitiesForCurrentTrack = refreshedQualities
                    }

                    // Try resolving & opening the stream; if opening fails (e.g., CDN 403/404) and automatic fallback is enabled,
                    // transparently try remaining lower qualities before giving up.
                    let candidates = AudioQuality.fallbackSequence(
                        from: targetQ,
                        available: refreshedQualities.isEmpty ? self.availableQualitiesForCurrentTrack : refreshedQualities,
                        allowFallback: allowFallback
                    )
                    let attemptQualities = candidates.isEmpty ? [targetQ] : candidates
                    var opened = false
                    var lastPlayError: Error?

                    for (idx, candidateQuality) in attemptQualities.enumerated() {
                        guard self.playGeneration == gen else { return }
                        do {
                            let stream = try await self.pluginManager.resolveStream(
                                for: track,
                                preferredQuality: candidateQuality,
                                allowFallback: idx == 0 && allowFallback && attemptQualities.count == 1
                            )
                            guard self.playGeneration == gen else { return }
                            self.currentPlayingQuality = stream.quality
                            try await self.audioEngine.loadAndPlay(stream: stream, fallbackDuration: track.duration)
                            opened = true
                            break
                        } catch {
                            lastPlayError = error
                            if !allowFallback {
                                throw error
                            }
                        }
                    }

                    guard opened else {
                        throw lastPlayError ?? AudioEngineError.openFailed("所有可用音质均无法播放")
                    }
                } else {
                    guard let filePath = track.filePath else {
                        throw AudioEngineError.openFailed("本地文件路径缺失")
                    }
                    let resolved = ResolvedAudioStream(
                        url: URL(fileURLWithPath: filePath),
                        quality: track.availableQualities.first ?? .original,
                        rangeStart: track.cueStartTime,
                        rangeEnd: track.cueEndTime
                    )
                    guard self.playGeneration == gen else { return }
                    self.currentPlayingQuality = resolved.quality
                    try await self.audioEngine.loadAndPlay(stream: resolved, fallbackDuration: track.duration)
                }

                guard self.playGeneration == gen else { return }

                let snap = self.audioEngine.currentSnapshot()
                self.duration = snap.duration > 0 ? snap.duration : track.duration
                self.formatInfo = snap.formatInfo
                self.playbackState = .playing

                self.systemMediaBridge.updateNowPlaying(
                    track: track,
                    isPlaying: true,
                    elapsedTime: 0,
                    duration: self.duration,
                    artworkImage: loadedArt
                )

                try? await self.store.recordPlayHistory(track: track)
                self.recentlyPlayed = (try? await self.store.fetchRecentlyPlayed(limit: 40)) ?? self.recentlyPlayed

                // Load lyrics concurrently
                let doc = await self.lyricsCoordinator.loadLyrics(for: track)
                if self.playGeneration == gen {
                    self.lyricDocument = doc
                    self.updateLyricsAndSystemClock(time: self.currentTime)
                }

                // Preload next local/CUE track for gapless playback
                await self.preloadNextIfLocal(gen: gen)
            } catch {
                guard self.playGeneration == gen else { return }
                self.playbackState = .error
                self.playbackErrorMessage = error.localizedDescription
            }
        }
    }

    private func preloadNextIfLocal(gen: UInt64) async {
        guard repeatMode != .one,
              let curIdx = currentQueueIndex,
              curIdx + 1 < queue.count else {
            await audioEngine.preloadNext(stream: nil)
            return
        }
        let nextTrack = queue[curIdx + 1]
        guard !nextTrack.isRemote, let path = nextTrack.filePath else {
            await audioEngine.preloadNext(stream: nil)
            return
        }
        guard playGeneration == gen else { return }
        let stream = ResolvedAudioStream(
            url: URL(fileURLWithPath: path),
            quality: nextTrack.availableQualities.first ?? .original,
            rangeStart: nextTrack.cueStartTime,
            rangeEnd: nextTrack.cueEndTime
        )
        await audioEngine.preloadNext(stream: stream)
    }

    private func loadArtwork(for track: Track) async -> NSImage? {
        if let path = track.artworkPath {
            if let cached = cachedArtwork(forKey: path) {
                return cached
            }
            if let img = NSImage(contentsOfFile: path) {
                storeCachedArtwork(img, forKey: path)
                return img
            }
        }
        if let urlStr = track.artworkURL, let img = await fetchAndCacheImage(urlString: urlStr) {
            return img
        }
        // Fallback: dynamically resolve cover URL for remote tracks (e.g. Kuwo/Kugou/QQ tracks missing cover in search results)
        if track.isRemote,
           let fallbackURL = await pluginManager.fetchCoverURL(for: track),
           let img = await fetchAndCacheImage(urlString: fallbackURL) {
            if currentTrack?.id == track.id {
                currentTrack?.artworkURL = fallbackURL
            }
            return img
        }
        return nil
    }

    private func fetchAndCacheImage(urlString: String) async -> NSImage? {
        guard let url = URL(string: urlString) else { return nil }
        if let cached = cachedArtwork(forKey: urlString) {
            return cached
        }
        if let localPath = await artworkCache.fetchAndCache(url: url),
           let img = NSImage(contentsOfFile: localPath) {
            storeCachedArtwork(img, forKey: urlString)
            storeCachedArtwork(img, forKey: localPath)
            return img
        }
        return nil
    }

    private func wireAudioEngineCallbacks() {
        audioEngine.onSnapshot = { @Sendable [weak self] snap in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.playbackState = snap.state
                self.currentTime = snap.currentTime
                if snap.duration > 0 {
                    self.duration = snap.duration
                }
                if !snap.formatInfo.codec.isEmpty {
                    self.formatInfo = snap.formatInfo
                }
                self.updateLyricsAndSystemClock(time: snap.currentTime)
            }
        }

        audioEngine.onSpectrum = { @Sendable [weak self] bands in
            Task { @MainActor [weak self] in
                self?.spectrumBands = bands
            }
        }

        audioEngine.onTrackFinished = { @Sendable [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.repeatMode == .one, let track = self.currentTrack {
                    self.playCurrentTrack(track, requestedQuality: self.currentPlayingQuality)
                } else {
                    self.nextTrack()
                }
            }
        }

        audioEngine.onGaplessTransition = { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let curIdx = self.currentQueueIndex, curIdx + 1 < self.queue.count else { return }
                self.playGeneration &+= 1
                let gen = self.playGeneration

                let nextIdx = curIdx + 1
                self.currentQueueIndex = nextIdx
                var nextTrack = self.queue[nextIdx]
                nextTrack.isFavorite = self.favoriteTrackIDs.contains(nextTrack.id)
                self.currentTrack = nextTrack
                self.currentTime = 0
                let snap = self.audioEngine.currentSnapshot()
                self.duration = snap.duration > 0 ? snap.duration : nextTrack.duration
                if !snap.formatInfo.codec.isEmpty {
                    self.formatInfo = snap.formatInfo
                }
                self.lyricDocument = LyricDocument()
                self.activeLyricIndex = nil
                self.availableQualitiesForCurrentTrack = nextTrack.availableQualities
                self.currentPlayingQuality = nextTrack.availableQualities.first ?? .original
                self.updateLyricsAndSystemClock(time: 0)

                let art = await self.loadArtwork(for: nextTrack)
                guard self.playGeneration == gen else { return }
                self.currentArtworkImage = art
                self.themeManager.updateAura(with: art)
                self.systemMediaBridge.updateNowPlaying(
                    track: nextTrack,
                    isPlaying: true,
                    elapsedTime: 0,
                    duration: self.duration,
                    artworkImage: art
                )

                let doc = await self.lyricsCoordinator.loadLyrics(for: nextTrack)
                guard self.playGeneration == gen else { return }
                self.lyricDocument = doc
                self.updateLyricsAndSystemClock(time: self.currentTime)

                try? await self.store.recordPlayHistory(track: nextTrack)
                self.recentlyPlayed = (try? await self.store.fetchRecentlyPlayed(limit: 40)) ?? self.recentlyPlayed
                guard self.playGeneration == gen else { return }
                await self.preloadNextIfLocal(gen: gen)
            }
        }

        audioEngine.onError = { @Sendable [weak self] msg in
            Task { @MainActor [weak self] in
                self?.playbackErrorMessage = msg
            }
        }
    }

    private func wireSystemMediaBridge() {
        systemMediaBridge.onPlay = { [weak self] in self?.audioEngine.play() }
        systemMediaBridge.onPause = { [weak self] in self?.audioEngine.pause() }
        systemMediaBridge.onTogglePlayPause = { [weak self] in self?.togglePlayPause() }
        systemMediaBridge.onNext = { [weak self] in self?.nextTrack() }
        systemMediaBridge.onPrevious = { [weak self] in self?.previousTrack() }
        systemMediaBridge.onSeek = { [weak self] time in self?.seek(to: time) }
    }

    private func updateLyricsAndSystemClock(time: TimeInterval) {
        let nextIdx = lyricDocument.activeLineIndex(at: time)
        if nextIdx != activeLyricIndex {
            activeLyricIndex = nextIdx
            menuBarController?.refreshStatusTitle()
        }
        let now = CFAbsoluteTimeGetCurrent()
        let stateChanged = playbackState != lastNowPlayingState
        if (playbackState == .playing || playbackState == .paused) && (stateChanged || now - lastNowPlayingPushTime >= 1.0) {
            lastNowPlayingPushTime = now
            lastNowPlayingState = playbackState
            systemMediaBridge.updateNowPlaying(
                track: currentTrack,
                isPlaying: playbackState == .playing,
                elapsedTime: time,
                duration: duration,
                artworkImage: currentArtworkImage
            )
        }
    }

    private func persistSetting<T: Encodable & Sendable>(key: String, value: T) {
        let storeRef = self.store
        pendingSettingWriters[key] = {
            try? await storeRef.setSetting(key: key, value: value)
        }
        guard activeSettingPersistTasks[key] == nil else { return }
        activeSettingPersistTasks[key] = Task { @MainActor [weak self] in
            defer { self?.activeSettingPersistTasks.removeValue(forKey: key) }
            while let self, let writer = self.pendingSettingWriters.removeValue(forKey: key) {
                await writer()
            }
        }
    }

    private func installSpacebarShortcutMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 49, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
                return event
            }
            if NSApp.keyWindow?.firstResponder is NSTextView {
                return event
            }
            Task { @MainActor [weak self] in
                self?.togglePlayPause()
            }
            return nil
        }
    }
}
