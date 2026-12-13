import Foundation
import SonoraCore
import SonoraData

public actor PluginManager {
    public let pluginsDirectory: URL
    private let store: SQLiteStore

    private var records: [InstalledPluginRecord] = []
    private var lxRuntimes: [String: LXCustomSourceRuntime] = [:]
    private var catalogRuntimes: [String: SonoraJSCatalogRuntime] = [:]
    private var updateAlerts: [String: PluginUpdateAlert] = [:]
    private var onUpdateAlertHandler: (@Sendable (PluginUpdateAlert) -> Void)?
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

    public func setOnUpdateAlert(_ handler: (@Sendable (PluginUpdateAlert) -> Void)?) {
        onUpdateAlertHandler = handler
    }

    public func allUpdateAlerts() -> [String: PluginUpdateAlert] {
        updateAlerts
    }

    public func dismissUpdateAlert(for pluginId: String) {
        updateAlerts.removeValue(forKey: pluginId)
    }

    public func installPlugin(from sourceURL: URL) async throws -> InstalledPluginRecord {
        let script = try String(contentsOf: sourceURL, encoding: .utf8)
        return try await installPlugin(scriptContent: script, fileName: sourceURL.lastPathComponent)
    }

    /// Downloads a remote `.js` source script from an HTTP(S) URL and installs it.
    /// Returns `.webPageRequired` if the URL points to an HTML page rather than a script.
    public func installPlugin(fromRemoteURL url: URL) async throws -> PluginRemoteUpdateOutcome {
        switch try await fetchRemoteScriptPayload(from: url) {
        case .webPage(let finalURL):
            return .webPageRequired(finalURL)
        case .script(let scriptContent, let suggestedFileName):
            let record = try await installPlugin(scriptContent: scriptContent, fileName: suggestedFileName)
            return .updatedInPlace(record)
        }
    }

    /// Downloads a newer script from `url`, validates it in a fresh runtime before modifying disk state,
    /// and atomically replaces the existing plugin in place while preserving its ID, enabled state, and primary flag.
    public func updatePluginInPlace(id: String, fromRemoteURL url: URL) async throws -> PluginRemoteUpdateOutcome {
        guard let idx = records.firstIndex(where: { $0.id == id }) else {
            throw PluginError.remoteUpdateFailed("未找到需要更新的插件记录")
        }

        let scriptContent: String
        switch try await fetchRemoteScriptPayload(from: url) {
        case .webPage(let finalURL):
            return .webPageRequired(finalURL)
        case .script(let content, _):
            scriptContent = content
        }

        let newKind = SourceMetadataParser.detectKind(from: scriptContent)
        let fallbackName = records[idx].metadata.name

        do {
            switch newKind {
            case .lxCustomSource:
                let candidate = LXCustomSourceRuntime(id: id, script: scriptContent, fallbackName: fallbackName)
                attachUpdateAlertForwarder(to: candidate, pluginId: id)
                let caps = try await candidate.load(timeoutSeconds: 8.0)

                // Validation passed — now commit atomically to disk and swap runtime
                let destURL = URL(fileURLWithPath: records[idx].filePath)
                try scriptContent.write(to: destURL, atomically: true, encoding: .utf8)

                catalogRuntimes.removeValue(forKey: id)
                lxRuntimes[id] = candidate
                records[idx].kind = .lxCustomSource
                records[idx].metadata = candidate.metadata
                records[idx].capabilities = caps
                records[idx].lastError = nil
                records[idx].installedAt = Date()
                updateAlerts.removeValue(forKey: id)
                if let freshAlert = candidate.updateAlert {
                    updateAlerts[id] = freshAlert
                }
                try await store.savePlugin(records[idx])
                return .updatedInPlace(records[idx])

            case .sonoraCatalog:
                let candidate = SonoraJSCatalogRuntime(id: id, script: scriptContent, fallbackName: fallbackName)
                try await candidate.load()

                let destURL = URL(fileURLWithPath: records[idx].filePath)
                try scriptContent.write(to: destURL, atomically: true, encoding: .utf8)

                lxRuntimes.removeValue(forKey: id)
                catalogRuntimes[id] = candidate
                records[idx].kind = .sonoraCatalog
                records[idx].metadata = candidate.metadata
                records[idx].capabilities = []
                records[idx].lastError = nil
                records[idx].installedAt = Date()
                updateAlerts.removeValue(forKey: id)
                try await store.savePlugin(records[idx])
                return .updatedInPlace(records[idx])
            }
        } catch let err as PluginError {
            throw PluginError.remoteUpdateFailed("新版脚本校验失败（已保留旧版）：\(err.localizedDescription)")
        } catch {
            throw PluginError.remoteUpdateFailed("新版脚本校验失败（已保留旧版）：\(error.localizedDescription)")
        }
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
            updateAlerts.removeValue(forKey: id)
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
        updateAlerts.removeValue(forKey: id)
        if records[idx].isEnabled {
            await activateRuntime(at: idx)
        }
        try await store.savePlugin(records[idx])
    }

    public func removePlugin(id: String) async throws {
        lxRuntimes.removeValue(forKey: id)
        catalogRuntimes.removeValue(forKey: id)
        updateAlerts.removeValue(forKey: id)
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

    public func fetchRemotePlaylistDetail(playlist: RemotePlaylist, limit: Int = 10_000) async -> RemotePlaylistDetail {
        await lxCatalogProvider.fetchPlaylistDetail(playlist: playlist, limit: limit)
    }

    public func resolveAndFetchRemotePlaylist(
        fromShareInput input: String,
        preferredPlatform: String? = nil,
        limit: Int = 10_000
    ) async -> (detail: RemotePlaylistDetail, resolvedShareURL: String?)? {
        await lxCatalogProvider.resolveAndFetchPlaylist(
            fromShareInput: input,
            preferredPlatform: preferredPlatform,
            limit: limit
        )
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

    private enum RemoteScriptFetchResult {
        case script(content: String, suggestedFileName: String)
        case webPage(URL)
    }

    private func fetchRemoteScriptPayload(from url: URL, depth: Int = 0) async throws -> RemoteScriptFetchResult {
        guard depth <= 2 else {
            throw PluginError.remoteUpdateFailed("远程重定向层级过多")
        }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw PluginError.remoteUpdateFailed("仅支持 http/https 更新链接")
        }

        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        req.setValue("*/*", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: req)
        let httpResp = response as? HTTPURLResponse
        let finalURL = httpResp?.url ?? url
        if let status = httpResp?.statusCode, !(200..<300).contains(status) {
            throw PluginError.remoteUpdateFailed("服务器返回 HTTP \(status)")
        }

        let rawText = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PluginError.remoteUpdateFailed("远程返回内容为空")
        }

        let mime = httpResp?.mimeType?.lowercased() ?? ""
        let lowerPrefix = String(trimmed.prefix(256)).lowercased()
        let looksLikeHTML = lowerPrefix.hasPrefix("<!doctype html")
            || lowerPrefix.hasPrefix("<html")
            || lowerPrefix.hasPrefix("<head")
            || lowerPrefix.hasPrefix("<body")
            || (mime.contains("text/html") && !Self.looksLikeSourceScript(trimmed))

        if looksLikeHTML {
            return .webPage(finalURL)
        }

        // Some custom source APIs wrap script text or download URL inside a JSON envelope
        if trimmed.hasPrefix("{"),
           let jsonData = trimmed.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any] {
            if let embeddedScript = (obj["script"] as? String ?? obj["data"] as? String),
               Self.looksLikeSourceScript(embeddedScript) {
                return .script(
                    content: embeddedScript,
                    suggestedFileName: Self.suggestedFileName(from: finalURL, response: httpResp)
                )
            }
            if let nestedURLStr = (
                obj["downloadUrl"] as? String
                ?? obj["updateUrl"] as? String
                ?? obj["url"] as? String
                ?? (obj["data"] as? [String: Any])?["updateUrl"] as? String
                ?? (obj["data"] as? [String: Any])?["url"] as? String
            ), let nestedURL = URL(string: nestedURLStr) {
                return try await fetchRemoteScriptPayload(from: nestedURL, depth: depth + 1)
            }
            if let msg = (obj["msg"] as? String ?? obj["message"] as? String), !msg.isEmpty {
                throw PluginError.remoteUpdateFailed(msg)
            }
            throw PluginError.remoteUpdateFailed("远程接口返回了 JSON 数据而非可执行的 .js 音源脚本")
        }

        guard Self.looksLikeSourceScript(trimmed) else {
            return .webPage(finalURL)
        }

        return .script(
            content: rawText,
            suggestedFileName: Self.suggestedFileName(from: finalURL, response: httpResp)
        )
    }

    private static func looksLikeSourceScript(_ text: String) -> Bool {
        let markers = [
            "globalThis.lx",
            "EVENT_NAMES",
            "globalThis.sonoraPlugin",
            "lx.send",
            "lx.on",
            "@name",
            "module.exports"
        ]
        return markers.contains { text.contains($0) }
    }

    private static func suggestedFileName(from url: URL, response: HTTPURLResponse?) -> String {
        if let suggested = response?.suggestedFilename,
           !suggested.isEmpty,
           suggested.lowercased().hasSuffix(".js") {
            return suggested
        }
        let last = url.lastPathComponent
        if !last.isEmpty && last != "/" {
            return last.lowercased().hasSuffix(".js") ? last : "\(last).js"
        }
        return "remote-source.js"
    }

    private func recordUpdateAlert(_ alert: PluginUpdateAlert, from runtime: LXCustomSourceRuntime) {
        // Ignore alerts emitted by a stale runtime that has already been replaced or removed
        guard lxRuntimes[alert.pluginId] === runtime else { return }
        updateAlerts[alert.pluginId] = alert
        onUpdateAlertHandler?(alert)
    }

    private func attachUpdateAlertForwarder(to runtime: LXCustomSourceRuntime, pluginId: String) {
        runtime.setOnUpdateAlert { [weak self, weak runtime] alert in
            guard let self, let runtime else { return }
            Task {
                await self.recordUpdateAlert(alert, from: runtime)
            }
        }
    }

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
                attachUpdateAlertForwarder(to: runtime, pluginId: record.id)
                let caps = try await runtime.load()
                lxRuntimes[record.id] = runtime
                records[idx].capabilities = caps
                records[idx].metadata = runtime.metadata
                records[idx].lastError = nil
                if let alert = runtime.updateAlert {
                    updateAlerts[record.id] = alert
                    onUpdateAlertHandler?(alert)
                }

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
