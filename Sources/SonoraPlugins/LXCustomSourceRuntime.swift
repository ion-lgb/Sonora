import Foundation
@preconcurrency import JavaScriptCore
import SonoraCore

/// Thread-safe JavaScriptCore runtime executing a single LX Music v2 custom source script.
public final class LXCustomSourceRuntime: AudioStreamResolver, @unchecked Sendable {
    public let id: String
    public let metadata: PluginMetadata
    public let rawScript: String

    private let vmQueue: DispatchQueue
    private let stateLock = NSLock()
    private let runtimeEnv: JSRuntimeEnvironment
    private let networkBridge: JSNetworkBridge

    private var vm: JSVirtualMachine?
    private var context: JSContext?

    private var _capabilities: [SourcePlatformCapability] = []
    private var _supportedSources: [String: [AudioQuality]] = [:]
    private var _logs: [PluginDiagnosticLog] = []
    private var _updateAlert: PluginUpdateAlert?
    private var _onUpdateAlert: (@Sendable (PluginUpdateAlert) -> Void)?
    private var pendingContinuationCancelers: [UUID: @Sendable () -> Void] = [:]
    private var activeLoadFailureHandler: (@Sendable (Error) -> Void)?

    public var capabilities: [SourcePlatformCapability] {
        stateLock.withLock { _capabilities }
    }

    public var supportedSources: [String: [AudioQuality]] {
        stateLock.withLock { _supportedSources }
    }

    public var logs: [PluginDiagnosticLog] {
        stateLock.withLock { _logs }
    }

    public var updateAlert: PluginUpdateAlert? {
        stateLock.withLock { _updateAlert }
    }

    public var updateAlertMessage: String? {
        stateLock.withLock { _updateAlert?.log }
    }

    public func setOnUpdateAlert(_ handler: (@Sendable (PluginUpdateAlert) -> Void)?) {
        stateLock.withLock {
            _onUpdateAlert = handler
        }
    }

    public init(id: String, script: String, fallbackName: String = "LX 自定义音源") {
        self.id = id
        self.rawScript = script
        self.metadata = SourceMetadataParser.parseMetadata(from: script, fallbackName: fallbackName)
        self.vmQueue = DispatchQueue(label: "com.sonora.lx.vm.\(id)")
        self.runtimeEnv = JSRuntimeEnvironment(vmQueue: self.vmQueue)
        self.networkBridge = JSNetworkBridge(vmQueue: self.vmQueue)

        self.runtimeEnv.onLog = { [weak self] level, message in
            self?.appendLog(level: level, message: message)
        }
    }

    deinit {
        let cancelers = stateLock.withLock { () -> [@Sendable () -> Void] in
            let list = Array(pendingContinuationCancelers.values)
            pendingContinuationCancelers.removeAll()
            activeLoadFailureHandler = nil
            return list
        }
        for cancel in cancelers {
            cancel()
        }
        networkBridge.cancelAll()
        runtimeEnv.invalidate()
    }

    /// Evaluates the script and awaits `send(EVENT_NAMES.inited, { sources })`.
    @discardableResult
    public func load(timeoutSeconds: TimeInterval = 5.0) async throws -> [SourcePlatformCapability] {
        let pluginName = metadata.name
        return try await withCheckedThrowingContinuation { continuation in
            let resumeBox = OnceContinuationBox<[SourcePlatformCapability]>(continuation)
            let loadToken = UUID()

            let finishLoad: @Sendable (Result<[SourcePlatformCapability], Error>) -> Void = { [weak self] result in
                if let self {
                    self.stateLock.withLock {
                        _ = self.pendingContinuationCancelers.removeValue(forKey: loadToken)
                        self.activeLoadFailureHandler = nil
                    }
                }
                switch result {
                case .success(let caps):
                    resumeBox.resume(returning: caps)
                case .failure(let error):
                    resumeBox.resume(throwing: error)
                }
            }

            stateLock.withLock {
                pendingContinuationCancelers[loadToken] = {
                    resumeBox.resume(throwing: PluginError.scriptExecutionFailed("插件运行时已释放"))
                }
                activeLoadFailureHandler = { error in
                    finishLoad(.failure(error))
                }
            }

            // Timeout guard: unconditionally resumes continuation even if runtime was deallocated
            vmQueue.asyncAfter(deadline: .now() + timeoutSeconds) {
                finishLoad(.failure(PluginError.initializationTimeout(pluginName)))
            }

            vmQueue.async { [weak self] in
                guard let self else {
                    finishLoad(.failure(PluginError.scriptExecutionFailed("插件运行时已释放")))
                    return
                }
                let vm = JSVirtualMachine()!
                let ctx = JSContext(virtualMachine: vm)!
                self.vm = vm
                self.context = ctx

                self.runtimeEnv.install(into: ctx)

                // Build globalThis.lx object
                let lxObj = JSValue(newObjectIn: ctx)!
                let eventsObj = JSValue(newObjectIn: ctx)!
                eventsObj.setObject("inited", forKeyedSubscript: "inited" as NSString)
                eventsObj.setObject("request", forKeyedSubscript: "request" as NSString)
                eventsObj.setObject("updateAlert", forKeyedSubscript: "updateAlert" as NSString)

                lxObj.setObject(eventsObj, forKeyedSubscript: "EVENT_NAMES" as NSString)
                lxObj.setObject("desktop", forKeyedSubscript: "env" as NSString)
                lxObj.setObject("2.0.0", forKeyedSubscript: "version" as NSString)

                let scriptInfo = JSValue(newObjectIn: ctx)!
                scriptInfo.setObject(self.metadata.name, forKeyedSubscript: "name" as NSString)
                scriptInfo.setObject(self.metadata.description, forKeyedSubscript: "description" as NSString)
                scriptInfo.setObject(self.metadata.version, forKeyedSubscript: "version" as NSString)
                scriptInfo.setObject(self.metadata.author, forKeyedSubscript: "author" as NSString)
                scriptInfo.setObject(self.metadata.homepage, forKeyedSubscript: "homepage" as NSString)
                scriptInfo.setObject(self.rawScript, forKeyedSubscript: "rawScript" as NSString)
                lxObj.setObject(scriptInfo, forKeyedSubscript: "currentScriptInfo" as NSString)

                // utils: buffer, crypto, zlib
                let utilsObj = JSValue(newObjectIn: ctx)!
                JSBufferBridge.install(on: utilsObj, in: ctx)
                JSCryptoBridge.install(on: utilsObj, in: ctx)
                JSZlibBridge.install(on: utilsObj, in: ctx)
                lxObj.setObject(utilsObj, forKeyedSubscript: "utils" as NSString)

                // request
                self.networkBridge.install(on: lxObj, in: ctx)

                // Event handler registry inside JS
                ctx.evaluateScript("globalThis.__sonoraLXHandlers = {}; globalThis.__sonoraPendingReq = {};")

                let onFn: @convention(block) (JSValue, JSValue) -> Void = { eventVal, handlerVal in
                    let eventName = eventVal.toString() ?? ""
                    ctx.objectForKeyedSubscript("__sonoraLXHandlers")?.setObject(handlerVal, forKeyedSubscript: eventName as NSString)
                }
                lxObj.setObject(unsafeBitCast(onFn, to: AnyObject.self), forKeyedSubscript: "on" as NSString)

                let sendFn: @convention(block) (JSValue, JSValue) -> JSValue = { [weak self] eventVal, dataVal in
                    guard let self else { return JSValue(undefinedIn: ctx) }
                    let eventName = eventVal.toString() ?? ""
                    if eventName == "inited" {
                        let parsedCaps = Self.parseInitedSources(from: dataVal)
                        var sourceMap: [String: [AudioQuality]] = [:]
                        for cap in parsedCaps {
                            sourceMap[cap.sourceKey] = cap.qualities
                        }
                        self.stateLock.withLock {
                            self._capabilities = parsedCaps
                            self._supportedSources = sourceMap
                        }
                        self.appendLog(level: .info, message: "初始化成功，支持平台：\(parsedCaps.map(\.sourceKey).joined(separator: ", "))")
                        finishLoad(.success(parsedCaps))
                    } else if eventName == "updateAlert" {
                        if let dict = dataVal.toDictionary() {
                            let logText = (dict["log"] as? String)?
                                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            let rawURL = (
                                dict["updateUrl"] as? String
                                ?? dict["updateURL"] as? String
                                ?? dict["url"] as? String
                            )?.trimmingCharacters(in: .whitespacesAndNewlines)
                            let updateURL = (rawURL?.isEmpty == false) ? rawURL : nil
                            if !logText.isEmpty || updateURL != nil {
                                let displayLog = logText.isEmpty ? "发现新版本音源脚本" : logText
                                let alert = PluginUpdateAlert(
                                    pluginId: self.id,
                                    log: displayLog,
                                    updateURL: updateURL
                                )
                                let callback = self.stateLock.withLock { () -> (@Sendable (PluginUpdateAlert) -> Void)? in
                                    self._updateAlert = alert
                                    return self._onUpdateAlert
                                }
                                if let updateURL {
                                    let safeURL = Self.redactSensitiveQuery(in: updateURL)
                                    self.appendLog(level: .info, message: "源更新提示：\(displayLog)（更新地址：\(safeURL)）")
                                } else {
                                    self.appendLog(level: .info, message: "源更新提示：\(displayLog)")
                                }
                                callback?(alert)
                            }
                        }
                    }
                    return ctx.evaluateScript("Promise.resolve()")
                }
                lxObj.setObject(unsafeBitCast(sendFn, to: AnyObject.self), forKeyedSubscript: "send" as NSString)

                ctx.setObject(lxObj, forKeyedSubscript: "lx" as NSString)

                // Evaluate JS dispatcher helper supporting both Promise return & callback style
                ctx.evaluateScript("""
                globalThis.__sonoraInvokeLXRequest = function(reqId, payload, doneCb) {
                    const handler = globalThis.__sonoraLXHandlers['request'];
                    if (typeof handler !== 'function') {
                        doneCb(reqId, 'No request handler registered in LX script', null);
                        return;
                    }
                    try {
                        if (handler.length >= 2) {
                            let settled = false;
                            const ret = handler(payload, function(err, res) {
                                if (settled) return;
                                settled = true;
                                if (err) doneCb(reqId, String(err && err.message ? err.message : err), null);
                                else doneCb(reqId, null, res);
                            });
                            if (ret && typeof ret.then === 'function') {
                                ret.then(
                                    res => { if (!settled) { settled = true; doneCb(reqId, null, res); } },
                                    err => { if (!settled) { settled = true; doneCb(reqId, String(err && err.message ? err.message : err), null); } }
                                );
                            }
                        } else {
                            const ret = handler(payload);
                            if (ret && typeof ret.then === 'function') {
                                ret.then(
                                    res => doneCb(reqId, null, res),
                                    err => doneCb(reqId, String(err && err.message ? err.message : err), null)
                                );
                            } else {
                                doneCb(reqId, null, ret);
                            }
                        }
                    } catch (e) {
                        doneCb(reqId, String(e && e.message ? e.message : e), null);
                    }
                };
                """)

                let prevExceptionHandler = ctx.exceptionHandler
                ctx.exceptionHandler = { [weak self] context, exception in
                    prevExceptionHandler?(context, exception)
                    if let exception, !exception.isUndefined {
                        let msg = exception.toString() ?? "Script syntax/runtime error"
                        let loadFail = self?.stateLock.withLock { self?.activeLoadFailureHandler }
                        loadFail?(PluginError.invalidScript(msg))
                    }
                }

                ctx.evaluateScript(self.rawScript)
                if let ex = ctx.exception, !ex.isUndefined {
                    let msg = ex.toString() ?? "Script syntax/runtime error"
                    self.appendLog(level: .error, message: msg)
                    finishLoad(.failure(PluginError.invalidScript(msg)))
                }
            }
        }
    }

    // MARK: - AudioStreamResolver

    public func canResolve(track: Track) -> Bool {
        guard track.isRemote else { return false }
        return stateLock.withLock {
            _supportedSources[track.sourceKey] != nil
        }
    }

    public func availableQualities(for track: Track) -> [AudioQuality] {
        let sourceQualities = stateLock.withLock {
            _supportedSources[track.sourceKey] ?? []
        }
        guard !sourceQualities.isEmpty else { return [] }
        if track.availableQualities.isEmpty {
            return sourceQualities
        }
        let trackSet = Set(track.availableQualities)
        let intersected = sourceQualities.filter { trackSet.contains($0) }
        return intersected.isEmpty ? sourceQualities : intersected
    }

    public func resolveStream(
        for track: Track,
        preferredQuality: AudioQuality,
        allowFallback: Bool
    ) async throws -> ResolvedAudioStream {
        let sourceQualities = stateLock.withLock {
            _supportedSources[track.sourceKey]
        }
        guard let sourceQualities, !sourceQualities.isEmpty else {
            throw PluginError.unsupportedSource(track.sourceKey)
        }

        let avail = availableQualities(for: track)
        let attempts = AudioQuality.fallbackSequence(from: preferredQuality, available: avail, allowFallback: allowFallback)
        guard !attempts.isEmpty else {
            throw PluginError.unsupportedQuality(requested: preferredQuality, available: avail)
        }

        var lastError: Error = PluginError.unsupportedQuality(requested: preferredQuality, available: avail)
        for quality in attempts {
            do {
                let result = try await invokeRequest(
                    source: track.sourceKey,
                    action: "musicUrl",
                    track: track,
                    quality: quality
                )
                if let resolved = parseStreamResult(result, quality: quality) {
                    appendLog(level: .info, message: "解析成功 [\(track.title)] 音质: \(quality.shortBadge)")
                    return resolved
                }
                lastError = PluginError.scriptExecutionFailed("音源返回了无效的空播放地址 (\(quality.shortBadge))")
                appendLog(level: .warning, message: "音质 \(quality.shortBadge) 返回空或无效播放地址，继续尝试下一档")
            } catch {
                lastError = error
                appendLog(level: .warning, message: "音质 \(quality.shortBadge) 解析失败: \(error.localizedDescription)")
            }
        }
        throw lastError
    }

    public func fetchLyric(for track: Track) async throws -> LyricPayload? {
        let supportsLyric = stateLock.withLock {
            _capabilities.first(where: { $0.sourceKey == track.sourceKey })?.actions.contains("lyric") ?? false
        }
        guard supportsLyric else { return nil }
        let res = try await invokeRequest(source: track.sourceKey, action: "lyric", track: track, quality: .standard128)
        if let dict = res.value as? [String: Any] {
            let lrc = dict["lyric"] as? String ?? dict["lrc"] as? String ?? ""
            guard !lrc.isEmpty else { return nil }
            return LyricPayload(
                lrc: lrc,
                tlyric: dict["tlyric"] as? String,
                rlyric: dict["rlyric"] as? String,
                sourceLabel: metadata.name
            )
        } else if let str = res.value as? String, !str.isEmpty {
            return LyricPayload(lrc: str, sourceLabel: metadata.name)
        }
        return nil
    }

    // MARK: - Internal Request Invocation

    private func invokeRequest(
        source: String,
        action: String,
        track: Track,
        quality: AudioQuality
    ) async throws -> SendableJSBox {
        let reqId = UUID().uuidString
        let qualityBadge = quality.shortBadge
        return try await withCheckedThrowingContinuation { continuation in
            let box = OnceContinuationBox<SendableJSBox>(continuation)
            let reqToken = UUID()

            let finishRequest: @Sendable (Result<SendableJSBox, Error>) -> Void = { [weak self] result in
                if let self {
                    self.stateLock.withLock {
                        _ = self.pendingContinuationCancelers.removeValue(forKey: reqToken)
                    }
                }
                switch result {
                case .success(let value):
                    box.resume(returning: value)
                case .failure(let error):
                    box.resume(throwing: error)
                }
            }

            stateLock.withLock {
                pendingContinuationCancelers[reqToken] = {
                    box.resume(throwing: PluginError.scriptExecutionFailed("插件运行时已释放"))
                }
            }

            vmQueue.asyncAfter(deadline: .now() + 15.0) { [weak self] in
                if let self {
                    self.context?.objectForKeyedSubscript("__sonoraPendingReq")?.deleteProperty(reqId)
                }
                finishRequest(.failure(PluginError.scriptExecutionFailed("请求超时 (\(qualityBadge))")))
            }

            vmQueue.async { [weak self] in
                guard let self, let ctx = self.context else {
                    finishRequest(.failure(PluginError.scriptExecutionFailed("JS Context 尚未初始化")))
                    return
                }

                let songId = track.remoteId ?? track.id
                var musicInfo: [String: Any] = [
                    "name": track.title,
                    "singer": track.artist,
                    "albumName": track.album,
                    "interval": track.displayDuration,
                    "source": source,
                    "meta": [
                        "songId": songId,
                        "albumName": track.album
                    ]
                ]
                switch source.lowercased() {
                case "kg":
                    musicInfo["hash"] = track.extraMetadata["hash"] ?? songId
                    musicInfo["id"] = songId
                case "tx", "kw":
                    musicInfo["songmid"] = track.extraMetadata["songmid"] ?? songId
                    musicInfo["id"] = track.extraMetadata["numericId"] ?? songId
                case "mg":
                    let mgId = track.extraMetadata["id"] ?? songId
                    musicInfo["songmid"] = mgId
                    musicInfo["id"] = mgId
                    if let cid = track.extraMetadata["copyrightId"] {
                        musicInfo["copyrightId"] = cid
                    }
                    if let contentId = track.extraMetadata["contentId"] {
                        musicInfo["contentId"] = contentId
                    }
                default:
                    musicInfo["id"] = songId
                    musicInfo["songmid"] = songId
                }
                for (k, v) in track.extraMetadata {
                    if musicInfo[k] == nil {
                        musicInfo[k] = v
                    }
                }

                let payload: [String: Any] = [
                    "source": source,
                    "action": action,
                    "info": [
                        "type": quality.lxKey,
                        "musicInfo": musicInfo
                    ]
                ]

                let doneBlock: @convention(block) (String, JSValue, JSValue) -> Void = { _, errVal, resVal in
                    if !errVal.isNull && !errVal.isUndefined {
                        finishRequest(.failure(PluginError.scriptExecutionFailed(errVal.toString() ?? "Unknown script error")))
                        return
                    }
                    if let obj = resVal.toObject() {
                        finishRequest(.success(SendableJSBox(obj)))
                    } else if resVal.isString, let str = resVal.toString() {
                        finishRequest(.success(SendableJSBox(str)))
                    } else {
                        finishRequest(.failure(PluginError.scriptExecutionFailed("脚本返回空结果")))
                    }
                }

                let dispatcher = ctx.objectForKeyedSubscript("__sonoraInvokeLXRequest")
                dispatcher?.call(withArguments: [reqId, payload, unsafeBitCast(doneBlock, to: AnyObject.self)])
            }
        }
    }

    private func parseStreamResult(_ boxed: SendableJSBox, quality: AudioQuality) -> ResolvedAudioStream? {
        let raw = boxed.value
        if let urlStr = raw as? String,
           let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)),
           Self.isPlayableStreamURL(url) {
            return ResolvedAudioStream(url: url, quality: quality, sourcePluginId: id)
        }
        if let dict = raw as? [String: Any],
           let urlStr = dict["url"] as? String,
           let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)),
           Self.isPlayableStreamURL(url) {
            var headers: [String: String] = [:]
            if let rawHeaders = dict["headers"] as? [String: Any] {
                for (k, v) in rawHeaders {
                    headers[k] = String(describing: v)
                }
            }
            let actualQuality = (dict["type"] as? String).flatMap { AudioQuality(lxKey: $0) } ?? quality
            return ResolvedAudioStream(url: url, headers: headers, quality: actualQuality, sourcePluginId: id)
        }
        return nil
    }

    /// Rejects stub/empty-path URLs returned by some sources when a tier is unavailable
    /// (for example QQ Music returning `"https://aqqmusic.tc.qq.com/"` with an empty purl).
    private static func isPlayableStreamURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "file" {
            return !url.path.isEmpty
        }
        guard scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return false
        }
        let path = url.path
        let hasMeaningfulPath = !path.isEmpty && path != "/"
        let hasQuery = !(url.query?.isEmpty ?? true)
        return hasMeaningfulPath || hasQuery
    }

    private static func parseInitedSources(from dataVal: JSValue) -> [SourcePlatformCapability] {
        guard let dict = dataVal.toDictionary(),
              let sources = dict["sources"] as? [String: Any] else {
            return []
        }

        var result: [SourcePlatformCapability] = []
        for (sourceKey, rawVal) in sources {
            guard let srcDict = rawVal as? [String: Any] else { continue }
            let name = (srcDict["name"] as? String) ?? sourceKey.uppercased()
            let type = (srcDict["type"] as? String) ?? "music"
            let actions = (srcDict["actions"] as? [String]) ?? ["musicUrl"]

            var parsedQualities: [AudioQuality] = []
            if let qArray = srcDict["qualitys"] as? [String] {
                parsedQualities = qArray.compactMap { AudioQuality(lxKey: $0) }
            } else if let qArray = srcDict["qualities"] as? [String] {
                parsedQualities = qArray.compactMap { AudioQuality(lxKey: $0) }
            } else {
                // Support shorthand map format: { '128k': '128', '320k': '320', flac: 'flac' }
                parsedQualities = srcDict.keys.compactMap { AudioQuality(lxKey: $0) }.sorted()
            }
            var seenQ = Set<AudioQuality>()
            parsedQualities = parsedQualities.filter { seenQ.insert($0).inserted }

            let friendlyName: String
            if name.lowercased() == sourceKey.lowercased() {
                friendlyName = LXPlatformInfo.displayName(for: sourceKey)
            } else {
                friendlyName = name
            }

            result.append(
                SourcePlatformCapability(
                    sourceKey: sourceKey,
                    displayName: friendlyName,
                    type: type,
                    actions: actions,
                    qualities: parsedQualities
                )
            )
        }
        return result.sorted { $0.sourceKey < $1.sourceKey }
    }

    private func appendLog(level: PluginDiagnosticLog.Level, message: String) {
        let entry = PluginDiagnosticLog(pluginId: id, level: level, message: message)
        stateLock.withLock {
            _logs.append(entry)
            if _logs.count > 200 {
                _logs.removeFirst(_logs.count - 200)
            }
        }
    }

    private static func redactSensitiveQuery(in rawURL: String) -> String {
        guard var comps = URLComponents(string: rawURL), let items = comps.queryItems, !items.isEmpty else {
            return rawURL
        }
        let sensitiveKeys: Set<String> = ["key", "apikey", "api_key", "token", "secret", "password", "pwd", "auth", "sign"]
        comps.queryItems = items.map { item in
            if sensitiveKeys.contains(item.name.lowercased()) {
                return URLQueryItem(name: item.name, value: "REDACTED")
            }
            return item
        }
        return comps.string ?? rawURL
    }
}

struct SendableJSBox: @unchecked Sendable {
    let value: Any

    init(_ value: Any) {
        self.value = value
    }
}

final class OnceContinuationBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        let cont = lock.withLock { () -> CheckedContinuation<T, Error>? in
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        let cont = lock.withLock { () -> CheckedContinuation<T, Error>? in
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(throwing: error)
    }
}
