import Foundation
import SonoraCore
import SonoraData

public actor PluginManager {
    public let pluginsDirectory: URL
    private let store: SQLiteStore

    private var records: [InstalledPluginRecord] = []
    private var lxRuntimes: [String: LXCustomSourceRuntime] = [:]
    private var catalogRuntimes: [String: SonoraJSCatalogRuntime] = [:]
    private let lxCatalogProvider = LXPlatformCatalogProvider()
    private let enableBuiltInLXCatalog: Bool

    public init(store: SQLiteStore, pluginsDirectory: URL? = nil, enableBuiltInLXCatalog: Bool = true) throws {
        self.store = store
        self.enableBuiltInLXCatalog = enableBuiltInLXCatalog
        if let pluginsDirectory {
            self.pluginsDirectory = pluginsDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.pluginsDirectory = appSupport.appendingPathComponent("Sonora/Plugins", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: self.pluginsDirectory, withIntermediateDirectories: true)
    }

    public func loadAll() async throws -> [InstalledPluginRecord] {
        records = try await store.fetchPlugins()
        for idx in records.indices {
            if records[idx].isEnabled {
                await activateRuntime(at: idx)
                try? await store.savePlugin(records[idx])
            }
        }
        return records
    }

    public func allRecords() -> [InstalledPluginRecord] {
        records
    }

    public func installPlugin(from sourceURL: URL) async throws -> InstalledPluginRecord {
        let script = try String(contentsOf: sourceURL, encoding: .utf8)
        return try await installPlugin(scriptContent: script, fileName: sourceURL.lastPathComponent)
    }

    @discardableResult
    public func installPlugin(scriptContent: String, fileName: String) async throws -> InstalledPluginRecord {
        let kind = SourceMetadataParser.detectKind(from: scriptContent)
        let metadata = SourceMetadataParser.parseMetadata(
            from: scriptContent,
            fallbackName: URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        )
        let pluginId = UUID().uuidString
        let safeFileName = "\(pluginId)-\(URL(fileURLWithPath: fileName).lastPathComponent)"
        let destURL = pluginsDirectory.appendingPathComponent(safeFileName)
        try scriptContent.write(to: destURL, atomically: true, encoding: .utf8)

        let hasPrimaryLX = records.contains { $0.kind == .lxCustomSource && $0.isPrimaryStreamSource && $0.isEnabled }
        var record = InstalledPluginRecord(
            id: pluginId,
            kind: kind,
            metadata: metadata,
            filePath: destURL.path,
            isEnabled: true,
            isPrimaryStreamSource: (kind == .lxCustomSource && !hasPrimaryLX)
        )

        records.append(record)
        let idx = records.count - 1
        await activateRuntime(at: idx)
        record = records[idx]
        try await store.savePlugin(record)
        return record
    }

    public func setPluginEnabled(id: String, enabled: Bool) async throws {
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        records[idx].isEnabled = enabled
        if enabled {
            await activateRuntime(at: idx)
        } else {
            lxRuntimes.removeValue(forKey: id)
            catalogRuntimes.removeValue(forKey: id)
        }
        try await store.savePlugin(records[idx])
    }

    public func setPrimaryStreamSource(id: String) async throws {
        for idx in records.indices where records[idx].kind == .lxCustomSource {
            records[idx].isPrimaryStreamSource = (records[idx].id == id)
            if records[idx].id == id && !records[idx].isEnabled {
                records[idx].isEnabled = true
                await activateRuntime(at: idx)
            }
            try await store.savePlugin(records[idx])
        }
    }

    public func reloadPlugin(id: String) async throws {
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        lxRuntimes.removeValue(forKey: id)
        catalogRuntimes.removeValue(forKey: id)
        if records[idx].isEnabled {
            await activateRuntime(at: idx)
        }
        try await store.savePlugin(records[idx])
    }

    public func removePlugin(id: String) async throws {
        lxRuntimes.removeValue(forKey: id)
        catalogRuntimes.removeValue(forKey: id)
        if let idx = records.firstIndex(where: { $0.id == id }) {
            try? FileManager.default.removeItem(atPath: records[idx].filePath)
            records.remove(at: idx)
        }
        try await store.deletePlugin(id: id)
    }

    public func logs(for pluginId: String) -> [PluginDiagnosticLog] {
        if let lx = lxRuntimes[pluginId] {
            return lx.logs
        }
        if let cat = catalogRuntimes[pluginId] {
            return cat.logs
        }
        return []
    }

    // MARK: - Playback & Catalog Routing

    public func activeStreamResolver(for track: Track) -> LXCustomSourceRuntime? {
        if let primaryRecord = records.first(where: { $0.kind == .lxCustomSource && $0.isEnabled && $0.isPrimaryStreamSource }),
           let primary = lxRuntimes[primaryRecord.id],
           primary.canResolve(track: track) {
            return primary
        }
        for record in records where record.kind == .lxCustomSource && record.isEnabled {
            if let runtime = lxRuntimes[record.id], runtime.canResolve(track: track) {
                return runtime
            }
        }
        return nil
    }

    public func availableQualities(for track: Track) -> [AudioQuality] {
        guard track.isRemote else {
            return track.availableQualities
        }
        if let resolver = activeStreamResolver(for: track) {
            return resolver.availableQualities(for: track)
        }
        return track.availableQualities
    }

    public func resolveStream(
        for track: Track,
        preferredQuality: AudioQuality,
        allowFallback: Bool
    ) async throws -> ResolvedAudioStream {
        guard let resolver = activeStreamResolver(for: track) else {
            throw PluginError.noActiveStreamSource
        }
        return try await resolver.resolveStream(
            for: track,
            preferredQuality: preferredQuality,
            allowFallback: allowFallback
        )
    }

    public func enabledCatalogProviders() -> [SonoraJSCatalogRuntime] {
        records
            .filter { $0.kind == .sonoraCatalog && $0.isEnabled }
            .compactMap { catalogRuntimes[$0.id] }
    }

    /// Returns deduplicated searchable platform keys backed by currently enabled LX custom sources.
    public func activeLXPlatformKeys() -> [String] {
        var keys: [String] = []
        var seen = Set<String>()
        let lxRecords = records
            .filter { $0.kind == .lxCustomSource && $0.isEnabled }
            .sorted { $0.isPrimaryStreamSource && !$1.isPrimaryStreamSource }

        for rec in lxRecords {
            for cap in rec.capabilities {
                let key = cap.sourceKey.lowercased()
                if LXPlatformInfo.searchablePlatformKeys.contains(key) && seen.insert(key).inserted {
                    keys.append(key)
                }
            }
        }
        // Sort in preferred order wy, kw, kg, tx, mg
        let order = Dictionary(uniqueKeysWithValues: LXPlatformInfo.searchablePlatformKeys.enumerated().map { ($0.element, $0.offset) })
        return keys.sorted { (order[$0] ?? 99) < (order[$1] ?? 99) }
    }

    public func searchAllCatalogs(
        query: String,
        platformFilter: String? = nil,
        page: Int = 1,
        limit: Int = 25
    ) async -> [SearchResultPage] {
        let providers = enabledCatalogProviders()
        let lxPlatforms: [String]
        if !enableBuiltInLXCatalog {
            lxPlatforms = []
        } else if let filter = platformFilter?.lowercased(), !filter.isEmpty {
            lxPlatforms = LXPlatformInfo.searchablePlatformKeys.contains(filter) ? [filter] : []
        } else {
            lxPlatforms = activeLXPlatformKeys()
        }

        async let customPages: [SearchResultPage] = withTaskGroup(of: SearchResultPage?.self) { group in
            for provider in providers where platformFilter == nil {
                group.addTask {
                    try? await provider.search(query: query, page: page, limit: limit)
                }
            }
            var pages: [SearchResultPage] = []
            for await pageResult in group {
                if let pageResult {
                    pages.append(pageResult)
                }
            }
            return pages
        }

        async let builtInPages: [SearchResultPage] = lxPlatforms.isEmpty
            ? []
            : lxCatalogProvider.search(query: query, platforms: lxPlatforms, page: page, limit: limit)

        return await builtInPages + customPages
    }

    public func fetchLyric(for track: Track) async -> LyricPayload? {
        if let resolver = activeStreamResolver(for: track),
           let lyric = try? await resolver.fetchLyric(for: track) {
            return lyric
        }
        for provider in enabledCatalogProviders() {
            if let lyric = try? await provider.fetchLyric(for: track) {
                return lyric
            }
        }
        if let builtIn = await lxCatalogProvider.fetchLyric(for: track) {
            return builtIn
        }
        return nil
    }

    public func fetchCoverURL(for track: Track) async -> String? {
        await lxCatalogProvider.fetchCoverURL(for: track)
    }

    public func playlistTags(for platform: String) -> [PlaylistTagOption] {
        LXPlatformCatalogProvider.playlistTags(for: platform)
    }

    public func fetchRemotePlaylists(
        platform: String,
        tagValue: String? = nil,
        page: Int = 1,
        limit: Int = 24
    ) async -> RemotePlaylistPage {
        await lxCatalogProvider.fetchPlaylists(platform: platform, tagValue: tagValue, page: page, limit: limit)
    }

    public func fetchRemotePlaylistDetail(playlist: RemotePlaylist, limit: Int = 100) async -> RemotePlaylistDetail {
        await lxCatalogProvider.fetchPlaylistDetail(playlist: playlist, limit: limit)
    }

    /// Loads bundled sample plugins when user wants to test or inspect the plugin format.
    public func installSamplePlugins(from directory: URL) async throws {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let jsFiles = files.filter { $0.pathExtension.lowercased() == "js" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for fileURL in jsFiles {
            let script = try String(contentsOf: fileURL, encoding: .utf8)
            let meta = SourceMetadataParser.parseMetadata(from: script)
            let alreadyInstalled = records.contains { $0.metadata.name == meta.name && $0.metadata.version == meta.version }
            if !alreadyInstalled {
                _ = try await installPlugin(scriptContent: script, fileName: fileURL.lastPathComponent)
            }
        }
    }

    // MARK: - Private

    private func activateRuntime(at idx: Int) async {
        let record = records[idx]
        guard let script = try? String(contentsOfFile: record.filePath, encoding: .utf8) else {
            records[idx].lastError = "无法读取脚本文件"
            return
        }

        do {
            switch record.kind {
            case .lxCustomSource:
                let runtime = LXCustomSourceRuntime(id: record.id, script: script, fallbackName: record.metadata.name)
                let caps = try await runtime.load()
                lxRuntimes[record.id] = runtime
                records[idx].capabilities = caps
                records[idx].metadata = runtime.metadata
                records[idx].lastError = nil

            case .sonoraCatalog:
                let runtime = SonoraJSCatalogRuntime(id: record.id, script: script, fallbackName: record.metadata.name)
                try await runtime.load()
                catalogRuntimes[record.id] = runtime
                records[idx].metadata = runtime.metadata
                records[idx].lastError = nil
            }
        } catch {
            records[idx].lastError = error.localizedDescription
        }
    }
}
