import Foundation
@preconcurrency import JavaScriptCore
import SonoraCore

/// Thread-safe JavaScriptCore runtime for open Sonora Catalog plugins (`globalThis.sonoraPlugin`).
public final class SonoraJSCatalogRuntime: MusicCatalogProvider, @unchecked Sendable {
    public let id: String
    public let metadata: PluginMetadata
    public let rawScript: String

    private let vmQueue: DispatchQueue
    private let stateLock = NSLock()
    private let runtimeEnv: JSRuntimeEnvironment
    private let networkBridge: JSNetworkBridge

    private var vm: JSVirtualMachine?
    private var context: JSContext?
    private var _displayName: String
    private var _defaultSourceKey: String
    private var _capabilities: CatalogCapabilities = [.search]
    private var _logs: [PluginDiagnosticLog] = []

    public var displayName: String {
        stateLock.withLock { _displayName }
    }

    public var capabilities: CatalogCapabilities {
        stateLock.withLock { _capabilities }
    }

    public var logs: [PluginDiagnosticLog] {
        stateLock.withLock { _logs }
    }

    public init(id: String, script: String, fallbackName: String = "目录源插件") {
        self.id = id
        self.rawScript = script
        let meta = SourceMetadataParser.parseMetadata(from: script, fallbackName: fallbackName)
        self.metadata = meta
        self._displayName = meta.name
        self._defaultSourceKey = meta.sourceKey ?? "custom"
        self.vmQueue = DispatchQueue(label: "com.sonora.catalog.vm.\(id)")
        self.runtimeEnv = JSRuntimeEnvironment(vmQueue: self.vmQueue)
        self.networkBridge = JSNetworkBridge(vmQueue: self.vmQueue)

        self.runtimeEnv.onLog = { [weak self] level, msg in
            let entry = PluginDiagnosticLog(pluginId: id, level: level, message: msg)
            self?.stateLock.withLock {
                self?._logs.append(entry)
                if let count = self?._logs.count, count > 200 {
                    self?._logs.removeFirst(count - 200)
                }
            }
        }
    }

    deinit {
        networkBridge.cancelAll()
        runtimeEnv.invalidate()
    }

    public func load() async throws {
        try await withCheckedThrowingContinuation { continuation in
            let box = OnceContinuationBox<Void>(continuation)
            vmQueue.async { [weak self] in
                guard let self else { return }
                let vm = JSVirtualMachine()!
                let ctx = JSContext(virtualMachine: vm)!
                self.vm = vm
                self.context = ctx

                self.runtimeEnv.install(into: ctx)

                let sonoraObj = JSValue(newObjectIn: ctx)!
                let utilsObj = JSValue(newObjectIn: ctx)!
                JSBufferBridge.install(on: utilsObj, in: ctx)
                JSCryptoBridge.install(on: utilsObj, in: ctx)
                JSZlibBridge.install(on: utilsObj, in: ctx)
                sonoraObj.setObject(utilsObj, forKeyedSubscript: "utils" as NSString)
                self.networkBridge.install(on: sonoraObj, in: ctx)
                ctx.setObject(sonoraObj, forKeyedSubscript: "sonora" as NSString)

                ctx.evaluateScript("""
                globalThis.__sonoraCallCatalog = function(methodName, args, doneCb) {
                    const plugin = globalThis.sonoraPlugin;
                    if (!plugin || typeof plugin[methodName] !== 'function') {
                        doneCb('Method not implemented: ' + methodName, null);
                        return;
                    }
                    try {
                        const ret = plugin[methodName].apply(plugin, args || []);
                        if (ret && typeof ret.then === 'function') {
                            ret.then(
                                res => doneCb(null, res),
                                err => doneCb(String(err && err.message ? err.message : err), null)
                            );
                        } else {
                            doneCb(null, ret);
                        }
                    } catch (e) {
                        doneCb(String(e && e.message ? e.message : e), null);
                    }
                };
                """)

                ctx.evaluateScript(self.rawScript)
                if let ex = ctx.exception, !ex.isUndefined {
                    box.resume(throwing: PluginError.invalidScript(ex.toString() ?? "Script error"))
                    return
                }

                guard let pluginObj = ctx.objectForKeyedSubscript("sonoraPlugin"),
                      !pluginObj.isUndefined, !pluginObj.isNull else {
                    box.resume(throwing: PluginError.invalidScript("未找到 globalThis.sonoraPlugin 导出对象"))
                    return
                }

                var caps: CatalogCapabilities = []
                if pluginObj.objectForKeyedSubscript("search")?.isUndefined == false {
                    caps.insert(.search)
                }
                if pluginObj.objectForKeyedSubscript("getPlaylist")?.isUndefined == false {
                    caps.insert(.playlists)
                }
                if pluginObj.objectForKeyedSubscript("getLyric")?.isUndefined == false {
                    caps.insert(.lyrics)
                }

                let name = pluginObj.objectForKeyedSubscript("name")?.toString()
                let srcKey = pluginObj.objectForKeyedSubscript("sourceKey")?.toString()

                self.stateLock.withLock {
                    if let name, !name.isEmpty, name != "undefined" {
                        self._displayName = name
                    }
                    if let srcKey, !srcKey.isEmpty, srcKey != "undefined" {
                        self._defaultSourceKey = srcKey
                    }
                    self._capabilities = caps
                }
                box.resume(returning: ())
            }
        }
    }

    public func search(query: String, page: Int, limit: Int) async throws -> SearchResultPage {
        let boxed = try await callMethod("search", args: SendableJSBox([query, page, limit]))
        let raw = boxed.value
        let defaultSource = stateLock.withLock { _defaultSourceKey }
        let srcName = displayName

        if let dict = raw as? [String: Any] {
            let items = (dict["tracks"] as? [[String: Any]]) ?? (dict["list"] as? [[String: Any]]) ?? []
            let tracks = items.compactMap { decodeTrack($0, defaultSourceKey: defaultSource) }
            let total = (dict["total"] as? Int) ?? tracks.count
            let hasMore = (dict["hasMore"] as? Bool) ?? (tracks.count >= limit)
            return SearchResultPage(tracks: tracks, page: page, totalCount: total, hasMore: hasMore, sourceName: srcName)
        } else if let items = raw as? [[String: Any]] {
            let tracks = items.compactMap { decodeTrack($0, defaultSourceKey: defaultSource) }
            return SearchResultPage(tracks: tracks, page: page, totalCount: tracks.count, hasMore: false, sourceName: srcName)
        }
        return SearchResultPage(tracks: [], page: page, totalCount: 0, hasMore: false, sourceName: srcName)
    }

    public func fetchPlaylist(id: String) async throws -> PlaylistDetail {
        let boxed = try await callMethod("getPlaylist", args: SendableJSBox([id]))
        let raw = boxed.value
        let defaultSource = stateLock.withLock { _defaultSourceKey }
        let dict = (raw as? [String: Any]) ?? [:]
        let items = (dict["tracks"] as? [[String: Any]]) ?? []
        let tracks = items.compactMap { decodeTrack($0, defaultSourceKey: defaultSource) }
        return PlaylistDetail(
            id: (dict["id"] as? String) ?? id,
            name: (dict["name"] as? String) ?? "歌单",
            descriptionText: (dict["description"] as? String) ?? "",
            artworkURL: dict["artworkURL"] as? String,
            tracks: tracks,
            sourceName: displayName
        )
    }

    public func fetchLyric(for track: Track) async throws -> LyricPayload? {
        guard capabilities.contains(.lyrics) else { return nil }
        let trackDict: [String: Any] = [
            "id": track.remoteId ?? track.id,
            "title": track.title,
            "artist": track.artist,
            "album": track.album,
            "sourceKey": track.sourceKey
        ]
        let boxed = try await callMethod("getLyric", args: SendableJSBox([trackDict]))
        let raw = boxed.value
        if let dict = raw as? [String: Any] {
            let lrc = (dict["lrc"] as? String) ?? (dict["lyric"] as? String) ?? ""
            guard !lrc.isEmpty else { return nil }
            return LyricPayload(
                lrc: lrc,
                tlyric: dict["tlyric"] as? String,
                rlyric: dict["rlyric"] as? String,
                sourceLabel: displayName
            )
        } else if let str = raw as? String, !str.isEmpty {
            return LyricPayload(lrc: str, sourceLabel: displayName)
        }
        return nil
    }

    private func callMethod(_ name: String, args: SendableJSBox) async throws -> SendableJSBox {
        try await withCheckedThrowingContinuation { continuation in
            let box = OnceContinuationBox<SendableJSBox>(continuation)

            vmQueue.asyncAfter(deadline: .now() + 15.0) {
                box.resume(throwing: PluginError.scriptExecutionFailed("目录插件调用超时：\(name)"))
            }

            vmQueue.async { [weak self] in
                guard let self, let ctx = self.context else {
                    box.resume(throwing: PluginError.scriptExecutionFailed("目录插件未加载"))
                    return
                }
                let doneBlock: @convention(block) (JSValue, JSValue) -> Void = { errVal, resVal in
                    if !errVal.isNull && !errVal.isUndefined {
                        box.resume(throwing: PluginError.scriptExecutionFailed(errVal.toString() ?? "Unknown error"))
                        return
                    }
                    if let obj = resVal.toObject() {
                        box.resume(returning: SendableJSBox(obj))
                    } else if resVal.isString, let str = resVal.toString() {
                        box.resume(returning: SendableJSBox(str))
                    } else {
                        box.resume(returning: SendableJSBox([:] as [String: Any]))
                    }
                }
                let dispatcher = ctx.objectForKeyedSubscript("__sonoraCallCatalog")
                let jsArgs = (args.value as? [Any]) ?? []
                dispatcher?.call(withArguments: [name, jsArgs, unsafeBitCast(doneBlock, to: AnyObject.self)])
            }
        }
    }

    private func decodeTrack(_ dict: [String: Any], defaultSourceKey: String) -> Track? {
        guard let title = dict["title"] as? String ?? dict["name"] as? String, !title.isEmpty else {
            return nil
        }
        let remoteId = (dict["remoteId"] as? String) ?? (dict["id"] as? String) ?? UUID().uuidString
        let sourceKey = (dict["sourceKey"] as? String) ?? defaultSourceKey
        let artist = (dict["artist"] as? String) ?? (dict["singer"] as? String) ?? "未知艺人"
        let album = (dict["album"] as? String) ?? (dict["albumName"] as? String) ?? "未知专辑"
        let duration = (dict["duration"] as? Double) ?? Double(dict["duration"] as? Int ?? 0)
        let artworkURL = (dict["artworkURL"] as? String) ?? (dict["pic"] as? String)
        let qualityStrings = (dict["qualities"] as? [String]) ?? (dict["availableQualities"] as? [String]) ?? []
        let qualities = qualityStrings.compactMap { AudioQuality(lxKey: $0) }

        var extra: [String: String] = [:]
        if let rawExtra = dict["extra"] as? [String: Any] {
            for (k, v) in rawExtra {
                extra[k] = String(describing: v)
            }
        }

        return Track(
            id: "remote:\(sourceKey):\(remoteId)",
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            sourceKind: .remotePlugin,
            sourceKey: sourceKey,
            remoteId: remoteId,
            artworkURL: artworkURL,
            availableQualities: qualities,
            extraMetadata: extra
        )
    }
}
