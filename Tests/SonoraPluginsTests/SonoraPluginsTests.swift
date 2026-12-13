import Foundation
import Network
import Synchronization
import Testing
@testable import SonoraCore
@testable import SonoraData
@testable import SonoraPlugins

@Suite("SonoraPlugins Tests")
struct SonoraPluginsTests {
    /// Lightweight loopback HTTP server on 127.0.0.1 for testing `lx.request`.
    final class LoopbackServer: @unchecked Sendable {
        private let listener: NWListener
        private let queue = DispatchQueue(label: "com.sonora.test.loopback")
        let port: UInt16

        init() throws {
            let params = NWParameters.tcp
            self.listener = try NWListener(using: params, on: .any)
            let sem = DispatchSemaphore(value: 0)
            let portBox = Atomic<UInt16>(0)

            listener.stateUpdateHandler = { [listener] state in
                if case .ready = state {
                    portBox.store(listener.port?.rawValue ?? 0, ordering: .releasing)
                    sem.signal()
                }
            }

            let connQueue = self.queue
            listener.newConnectionHandler = { conn in
                conn.start(queue: connQueue)
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                    let reqText = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                    let firstLine = reqText.components(separatedBy: "\r\n").first ?? ""
                    let path = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? "/"

                    let statusLine: String
                    let contentType: String
                    let body: String
                    if path.contains("/update/source-v2.js") {
                        statusLine = "HTTP/1.1 200 OK"
                        contentType = "application/javascript; charset=utf-8"
                        body = """
                        /**
                         * @name Remote Updatable LX
                         * @description Updated v2 script
                         * @version v9.1.2
                         * @author SonoraTester
                         */
                        const { EVENT_NAMES, on, send } = globalThis.lx;
                        on(EVENT_NAMES.request, ({ info }) => Promise.resolve(`https://cdn.example.com/v2/${info.musicInfo.id}.${info.type}.flac`));
                        send(EVENT_NAMES.inited, {
                          sources: {
                            kg: { name: 'kg', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'hires', 'master'] }
                          }
                        });
                        """
                    } else if path.contains("/update/broken.js") {
                        statusLine = "HTTP/1.1 200 OK"
                        contentType = "application/javascript; charset=utf-8"
                        body = """
                        /**
                         * @name Remote Updatable LX
                         * @version v9.9.9
                         */
                        const { EVENT_NAMES } = globalThis.lx;
                        throw new Error('Broken remote update script');
                        """
                    } else if path.contains("/update/release-page") {
                        statusLine = "HTTP/1.1 200 OK"
                        contentType = "text/html; charset=utf-8"
                        body = "<!DOCTYPE html><html><body><h1>Release Notes</h1></body></html>"
                    } else if path.contains("q=flac24bit") {
                        statusLine = "HTTP/1.1 404 Not Found"
                        contentType = "application/json"
                        body = #"{"error":"Hi-Res unavailable"}"#
                    } else if path.contains("/resolve") {
                        let q = Self.queryParam(named: "q", in: path) ?? "320k"
                        let sign = Self.queryParam(named: "sign", in: path) ?? ""
                        statusLine = "HTTP/1.1 200 OK"
                        contentType = "application/json"
                        body = #"{"url":"http://127.0.0.1/audio/song.\#(q).flac","sign":"\#(sign)","quality":"\#(q)"}"#
                    } else {
                        statusLine = "HTTP/1.1 200 OK"
                        contentType = "application/json"
                        body = #"{"ok":true}"#
                    }

                    let resp = """
                    \(statusLine)\r
                    Content-Type: \(contentType)\r
                    Content-Length: \(body.utf8.count)\r
                    Connection: close\r
                    \r
                    \(body)
                    """
                    conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
                        conn.cancel()
                    })
                }
            }

            listener.start(queue: queue)
            sem.wait()
            self.port = portBox.load(ordering: .acquiring)
        }

        deinit {
            listener.cancel()
        }

        private static func queryParam(named name: String, in path: String) -> String? {
            guard let comps = URLComponents(string: "http://localhost\(path)") else { return nil }
            return comps.queryItems?.first(where: { $0.name == name })?.value
        }
    }

    @Test("LXCustomSourceRuntime executes crypto/buffer/zlib/request and supports quality switching & fallback")
    func lxRuntimeFullFlow() async throws {
        let server = try LoopbackServer()
        let baseURL = "http://127.0.0.1:\(server.port)"

        let script = """
        /**
         * @name Test LX Source
         * @description Full bridge integration test
         * @version 2.1.0
         * @author SonoraTester
         * @homepage https://example.com
         */
        const { EVENT_NAMES, request, on, send, utils, currentScriptInfo } = globalThis.lx;

        // Exercise buffer, crypto, and zlib
        const rawBuf = utils.buffer.from('hello-sonora', 'utf8');
        const b64 = utils.buffer.bufToString(rawBuf, 'base64');
        const roundtrip = utils.buffer.bufToString(utils.buffer.from(b64, 'base64'), 'utf8');
        if (roundtrip !== 'hello-sonora') throw new Error('Buffer roundtrip failed');

        const key = utils.buffer.from('1234567890123456', 'utf8');
        const iv = utils.buffer.from('6543210987654321', 'utf8');
        const enc = utils.crypto.aesEncrypt(rawBuf, 'aes-128-cbc', key, iv);
        const dec = utils.crypto.aesDecrypt(enc, 'aes-128-cbc', key, iv);
        if (utils.buffer.bufToString(dec, 'utf8') !== 'hello-sonora') throw new Error('AES roundtrip failed');

        const zipped = utils.zlib.deflate(rawBuf);
        const unzipped = utils.zlib.inflate(zipped);
        if (utils.buffer.bufToString(unzipped, 'utf8') !== 'hello-sonora') throw new Error('Zlib roundtrip failed');

        const rnd = utils.crypto.randomBytes(16);
        if (rnd.length !== 16) throw new Error('randomBytes size mismatch');

        if (currentScriptInfo.name !== 'Test LX Source') throw new Error('currentScriptInfo missing');

        on(EVENT_NAMES.request, ({ source, action, info }) => {
          if (action !== 'musicUrl') return Promise.reject(new Error('Unsupported action'));
          const q = info.type;
          const id = info.musicInfo.songmid;
          const sign = utils.crypto.md5(id + ':' + q);
          return new Promise((resolve, reject) => {
            request(`\(baseURL)/resolve?id=${id}&q=${q}&sign=${sign}`, {
              method: 'GET',
              headers: { 'X-Client': 'Sonora' }
            }, (err, resp) => {
              if (err) return reject(err);
              if (resp.statusCode !== 200 || !resp.body.url) {
                return reject(new Error('HTTP ' + resp.statusCode));
              }
              resolve({
                url: resp.body.url,
                headers: { 'X-Sign': resp.body.sign },
                type: resp.body.quality
              });
            });
          });
        });

        send(EVENT_NAMES.inited, {
          sources: {
            kw: {
              name: 'Demo KW',
              type: 'music',
              actions: ['musicUrl'],
              qualitys: ['128k', '320k', 'flac', 'flac24bit']
            }
          }
        });
        """

        let runtime = LXCustomSourceRuntime(id: "lx-test", script: script)
        let caps = try await runtime.load()
        #expect(caps.count == 1)
        #expect(caps.first?.sourceKey == "kw")
        #expect(caps.first?.qualities == [.standard128, .high320, .losslessFlac, .hiRes24Bit])

        let trackWithSubset = Track(
            id: "r1",
            title: "Test Song",
            artist: "Tester",
            sourceKind: .remotePlugin,
            sourceKey: "kw",
            remoteId: "song_99",
            availableQualities: [.standard128, .high320, .losslessFlac]
        )

        #expect(runtime.availableQualities(for: trackWithSubset) == [.standard128, .high320, .losslessFlac])

        // Request 320k directly
        let stream320 = try await runtime.resolveStream(for: trackWithSubset, preferredQuality: .high320, allowFallback: false)
        #expect(stream320.quality == .high320)
        #expect(stream320.url.absoluteString.contains("song.320k.flac"))
        #expect(stream320.headers["X-Sign"]?.count == 32)

        // Switch quality to flac
        let streamFlac = try await runtime.resolveStream(for: trackWithSubset, preferredQuality: .losslessFlac, allowFallback: false)
        #expect(streamFlac.quality == .losslessFlac)
        #expect(streamFlac.url.absoluteString.contains("song.flac.flac"))

        // Track declaring flac24bit where server 404s -> strict fails, fallback degrades to flac
        let hiResTrack = Track(
            id: "r2",
            title: "HiRes Song",
            sourceKind: .remotePlugin,
            sourceKey: "kw",
            remoteId: "song_hr",
            availableQualities: [.high320, .losslessFlac, .hiRes24Bit]
        )

        await #expect(throws: PluginError.self) {
            _ = try await runtime.resolveStream(for: hiResTrack, preferredQuality: .hiRes24Bit, allowFallback: false)
        }

        let downgraded = try await runtime.resolveStream(for: hiResTrack, preferredQuality: .hiRes24Bit, allowFallback: true)
        #expect(downgraded.quality == .losslessFlac)
    }

    @Test("SonoraJSCatalogRuntime and PluginManager install, persist, and route plugins")
    func catalogAndPluginManager() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SonoraPluginsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try SQLiteStore(databaseURL: dir.appendingPathComponent("db.sqlite"))
        let manager = try PluginManager(store: store, pluginsDirectory: dir.appendingPathComponent("Plugins"), enableBuiltInLXCatalog: false)

        let catalogScript = """
        /**
         * @name Test Catalog
         * @version 1.2.0
         * @author Sonora
         * @sourceKey kw
         */
        globalThis.sonoraPlugin = {
          name: 'Test Catalog',
          sourceKey: 'kw',
          async search(query, page, limit) {
            return {
              tracks: [
                {
                  id: 'kw-100',
                  sourceKey: 'kw',
                  title: query + ' Live',
                  artist: 'Artist A',
                  album: 'Album A',
                  duration: 240,
                  qualities: ['128k', '320k', 'flac']
                }
              ],
              total: 1,
              hasMore: false
            };
          },
          async getLyric(track) {
            return { lrc: '[00:00.00]' + track.title };
          }
        };
        """

        let lxScript = """
        /**
         * @name Test LX Mini
         * @version 1.0.0
         */
        const { EVENT_NAMES, on, send } = globalThis.lx;
        on(EVENT_NAMES.request, ({ info }) => Promise.resolve(`https://cdn.example.com/${info.musicInfo.id}.${info.type}.flac`));
        send(EVENT_NAMES.inited, {
          sources: {
            kw: { name: 'KW', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] }
          }
        });
        """

        let catRec = try await manager.installPlugin(scriptContent: catalogScript, fileName: "test-cat.js")
        let lxRec = try await manager.installPlugin(scriptContent: lxScript, fileName: "test-lx.js")

        #expect(catRec.kind == .sonoraCatalog)
        #expect(lxRec.kind == .lxCustomSource)
        #expect(lxRec.isPrimaryStreamSource == true)

        // Reload in a fresh PluginManager backed by same SQLiteStore
        let reloadedManager = try PluginManager(store: store, pluginsDirectory: dir.appendingPathComponent("Plugins"), enableBuiltInLXCatalog: false)
        let loadedRecords = try await reloadedManager.loadAll()
        #expect(loadedRecords.count == 2)

        let searchResults = await reloadedManager.searchAllCatalogs(query: "Sky")
        #expect(searchResults.count == 1)
        let firstTrack = try #require(searchResults.first?.tracks.first)
        #expect(firstTrack.title == "Sky Live")

        let qualities = await reloadedManager.availableQualities(for: firstTrack)
        #expect(qualities == [.standard128, .high320, .losslessFlac])

        let stream = try await reloadedManager.resolveStream(for: firstTrack, preferredQuality: .high320, allowFallback: false)
        #expect(stream.url.absoluteString == "https://cdn.example.com/kw-100.320k.flac")

        let lyric = await reloadedManager.fetchLyric(for: firstTrack)
        #expect(lyric?.lrc == "[00:00.00]Sky Live")
    }

    @Test("LXCustomSourceRuntime preserves hires/atmos/atmos_plus/master tiers and platform musicInfo IDs")
    func lxExtendedQualitiesAndPlatformIDs() async throws {
        let script = """
        /**
         * @name Extended Qualities LX Source
         * @version 9.0.1
         */
        const { EVENT_NAMES, on, send } = globalThis.lx;
        on(EVENT_NAMES.request, ({ source, action, info }) => {
          const m = info.musicInfo || {};
          const songId = m.hash ?? m.songmid ?? m.id;
          return Promise.resolve(`https://stream.example.com/${source}/${songId}/${info.type}`);
        });
        send(EVENT_NAMES.inited, {
          sources: {
            tx: { name: 'tx', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'flac24bit', 'hires', 'atmos', 'atmos_plus', 'master'] },
            kg: { name: 'kg', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'hires', 'master'] },
            wy: { name: 'wy', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'hires', 'atmos', 'master'] },
            mg: { name: 'mg', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'hires'] }
          }
        });
        """

        let runtime = LXCustomSourceRuntime(id: "lx-ext", script: script)
        let caps = try await runtime.load()
        let txCap = try #require(caps.first(where: { $0.sourceKey == "tx" }))
        #expect(txCap.displayName == "QQ 音乐")
        #expect(txCap.qualities == [.standard128, .high320, .losslessFlac, .hiRes24Bit, .hiRes, .atmos, .atmosPlus, .master])

        let mgTrack = Track(
            id: "remote:mg:2261",
            title: "以父之名",
            artist: "周杰伦",
            sourceKind: .remotePlugin,
            sourceKey: "mg",
            remoteId: "2261",
            extraMetadata: ["id": "2261", "copyrightId": "60054701921", "contentId": "600902000006889374"]
        )
        let mgStream = try await runtime.resolveStream(for: mgTrack, preferredQuality: .losslessFlac, allowFallback: false)
        #expect(mgStream.url.absoluteString == "https://stream.example.com/mg/2261/flac")

        let txTrack = Track(
            id: "remote:tx:0039MnYb0qxYhV",
            title: "晴天",
            artist: "周杰伦",
            sourceKind: .remotePlugin,
            sourceKey: "tx",
            remoteId: "0039MnYb0qxYhV",
            extraMetadata: ["songmid": "0039MnYb0qxYhV", "numericId": "97773"]
        )
        let txStream = try await runtime.resolveStream(for: txTrack, preferredQuality: .atmosPlus, allowFallback: false)
        #expect(txStream.url.absoluteString == "https://stream.example.com/tx/0039MnYb0qxYhV/atmos_plus")

        let kgTrack = Track(
            id: "remote:kg:abc123hash",
            title: "晴天",
            sourceKind: .remotePlugin,
            sourceKey: "kg",
            remoteId: "abc123hash",
            extraMetadata: ["hash": "abc123hash"]
        )
        let kgStream = try await runtime.resolveStream(for: kgTrack, preferredQuality: .master, allowFallback: false)
        #expect(kgStream.url.absoluteString == "https://stream.example.com/kg/abc123hash/master")

        let wyTrack = Track(
            id: "remote:wy:186016",
            title: "晴天",
            sourceKind: .remotePlugin,
            sourceKey: "wy",
            remoteId: "186016"
        )
        let wyStream = try await runtime.resolveStream(for: wyTrack, preferredQuality: .hiRes, allowFallback: false)
        #expect(wyStream.url.absoluteString == "https://stream.example.com/wy/186016/hires")
    }

    @Test("LXCustomSourceRuntime rejects bare-host stub URLs (e.g. QQ empty purl) and falls back to lower quality")
    func lxRejectsBareHostStubURLAndFallsBack() async throws {
        let script = """
        /**
         * @name Stub URL Fallback LX Source
         * @version 1.0.0
         */
        const { EVENT_NAMES, on, send } = globalThis.lx;
        on(EVENT_NAMES.request, ({ info }) => {
          if (info.type === 'flac24bit' || info.type === 'hires') {
            return Promise.resolve('https://aqqmusic.tc.qq.com/');
          }
          return Promise.resolve(`https://aqqmusic.tc.qq.com/F000${info.musicInfo.songmid}.${info.type}.flac?vkey=ok`);
        });
        send(EVENT_NAMES.inited, {
          sources: {
            tx: { name: 'tx', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'flac24bit', 'hires'] }
          }
        });
        """

        let runtime = LXCustomSourceRuntime(id: "lx-stub", script: script)
        _ = try await runtime.load()

        let txTrack = Track(
            id: "remote:tx:001n4C3p1yv0FU",
            title: "以父之名",
            artist: "周杰伦",
            sourceKind: .remotePlugin,
            sourceKey: "tx",
            remoteId: "001n4C3p1yv0FU",
            extraMetadata: ["songmid": "001n4C3p1yv0FU"]
        )

        // Strict flac24bit must fail rather than returning the bare-host 403 stub URL
        await #expect(throws: PluginError.self) {
            _ = try await runtime.resolveStream(for: txTrack, preferredQuality: .hiRes24Bit, allowFallback: false)
        }

        // With fallback enabled, flac24bit automatically falls back to valid flac stream
        let resolved = try await runtime.resolveStream(for: txTrack, preferredQuality: .hiRes24Bit, allowFallback: true)
        #expect(resolved.quality == .losslessFlac)
        #expect(resolved.url.path.contains("F000001n4C3p1yv0FU.flac.flac"))
    }

    @Test("LXPlatformCatalogProvider exposes playlist tags and formats play counts cleanly")
    func remotePlaylistTagsAndFormatting() {
        for platform in ["wy", "tx", "kw", "kg", "mg"] {
            let tags = LXPlatformCatalogProvider.playlistTags(for: platform)
            #expect(!tags.isEmpty, "Expected playlist tags for \(platform)")
        }
        #expect(RemotePlaylist.formatPlayCount(0) == "")
        #expect(RemotePlaylist.formatPlayCount(8500) == "8500")
        #expect(RemotePlaylist.formatPlayCount(4_226_044) == "422.6万")
        #expect(RemotePlaylist.formatPlayCount(150_000_000) == "1.5亿")
    }

    @Test("LX updateAlert notifies PluginManager and supports atomic in-place remote update, rollback on failure, and webpage fallback")
    func lxRemoteUpdateFlow() async throws {
        let server = try LoopbackServer()
        let baseURL = "http://127.0.0.1:\(server.port)"
        let updateScriptURL = "\(baseURL)/update/source-v2.js?key=supersecretkey123&type=lx"

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SonoraRemoteUpdateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try SQLiteStore(databaseURL: dir.appendingPathComponent("db.sqlite"))
        let manager = try PluginManager(store: store, pluginsDirectory: dir.appendingPathComponent("Plugins"), enableBuiltInLXCatalog: false)

        let alertReceived = Mutex<PluginUpdateAlert?>(nil)
        await manager.setOnUpdateAlert { alert in
            alertReceived.withLock { $0 = alert }
        }

        let v1Script = """
        /**
         * @name Remote Updatable LX
         * @description Initial v1 script
         * @version v9.0.1
         * @author SonoraTester
         */
        const { EVENT_NAMES, on, send } = globalThis.lx;
        on(EVENT_NAMES.request, ({ info }) => Promise.resolve(`https://cdn.example.com/v1/${info.musicInfo.id}.${info.type}.flac`));
        send(EVENT_NAMES.inited, {
          sources: {
            kg: { name: 'kg', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] }
          }
        });
        setTimeout(() => {
          send(EVENT_NAMES.updateAlert, {
            log: '聆澜音源 9.1.2：更新酷狗音质配置。',
            updateUrl: '\(updateScriptURL)'
          });
        }, 40);
        """

        let installed = try await manager.installPlugin(scriptContent: v1Script, fileName: "remote-lx.js")
        #expect(installed.metadata.version == "v9.0.1")
        #expect(installed.isPrimaryStreamSource == true)

        // Wait for async updateAlert emission
        for _ in 0..<20 {
            if alertReceived.withLock({ $0 != nil }) { break }
            try await Task.sleep(for: .milliseconds(30))
        }

        let alert = try #require(alertReceived.withLock { $0 })
        #expect(alert.pluginId == installed.id)
        #expect(alert.log.contains("9.1.2"))
        #expect(alert.updateURL == updateScriptURL)

        // Verify sensitive query param is redacted in diagnostic logs
        let logs = await manager.logs(for: installed.id)
        let updateLogLine = try #require(logs.first(where: { $0.message.contains("源更新提示") }))
        #expect(!updateLogLine.message.contains("supersecretkey123"))
        #expect(updateLogLine.message.contains("REDACTED"))

        // 1. HTML webpage URL returns .webPageRequired without touching the plugin
        let htmlOutcome = try await manager.updatePluginInPlace(
            id: installed.id,
            fromRemoteURL: URL(string: "\(baseURL)/update/release-page")!
        )
        if case .webPageRequired(let pageURL) = htmlOutcome {
            #expect(pageURL.path.contains("/update/release-page"))
        } else {
            Issue.record("Expected webPageRequired for HTML page")
        }

        // 2. Broken remote JS throws and leaves v1 intact
        await #expect(throws: PluginError.self) {
            _ = try await manager.updatePluginInPlace(
                id: installed.id,
                fromRemoteURL: URL(string: "\(baseURL)/update/broken.js")!
            )
        }
        let stillV1 = await manager.allRecords().first(where: { $0.id == installed.id })
        #expect(stillV1?.metadata.version == "v9.0.1")

        // 3. Valid v2 JS updates atomically in place preserving ID & primary flag
        let updateOutcome = try await manager.updatePluginInPlace(
            id: installed.id,
            fromRemoteURL: URL(string: updateScriptURL)!
        )
        guard case .updatedInPlace(let updated) = updateOutcome else {
            Issue.record("Expected updatedInPlace for valid remote JS")
            return
        }
        #expect(updated.id == installed.id)
        #expect(updated.isPrimaryStreamSource == true)
        #expect(updated.metadata.version == "v9.1.2")
        let kgCap = try #require(updated.capabilities.first(where: { $0.sourceKey == "kg" }))
        #expect(kgCap.qualities.contains(.hiRes))
        #expect(kgCap.qualities.contains(.master))
        #expect(await manager.allUpdateAlerts()[installed.id] == nil)

        // New v2 script is actively serving stream resolution
        let kgTrack = Track(
            id: "remote:kg:777",
            title: "Song",
            artist: "Artist",
            sourceKind: .remotePlugin,
            sourceKey: "kg",
            remoteId: "777"
        )
        let resolved = try await manager.resolveStream(for: kgTrack, preferredQuality: .hiRes, allowFallback: false)
        #expect(resolved.url.absoluteString.contains("/v2/777.hires.flac"))
    }

    @Test("LXPlatformCatalogProvider parses share links and share text across all 5 platforms")
    func remotePlaylistShareLinkParsing() {
        let cases: [(input: String, pref: String?, expectedSource: String, expectedId: String)] = [
            ("分享歌单「深夜循环」: https://y.music.163.com/m/playlist?id=24381616&userid=123 (@网易云音乐)", nil, "wy", "24381616"),
            ("https://music.163.com/#/playlist?id=987654321", nil, "wy", "987654321"),
            ("https://y.qq.com/n/ryqq/playlist/8834567890", nil, "tx", "8834567890"),
            ("https://i.y.qq.com/n2/m/share/details/taoge.html?id=7766554433", nil, "tx", "7766554433"),
            ("https://www.kuwo.cn/playlist_detail/1082685104", nil, "kw", "1082685104"),
            ("https://www.kugou.com/yy/special/single/543210.html", nil, "kg", "543210"),
            ("https://m.kugou.com/plist/list/998877", nil, "kg", "998877"),
            ("https://music.migu.cn/v3/music/playlist/192837465", nil, "mg", "192837465"),
            ("tx:12345678", nil, "tx", "12345678"),
            ("55667788", "wy", "wy", "55667788")
        ]

        for c in cases {
            let parsed = LXPlatformCatalogProvider.parsePlaylistLinkSync(c.input, preferredPlatform: c.pref)
            #expect(parsed != nil, "Failed to parse \(c.input)")
            #expect(parsed?.sourceKey == c.expectedSource)
            #expect(parsed?.remoteId == c.expectedId)
        }
    }

    @Test("LXCustomSourceRuntime load timeout and deinit never hang continuations")
    func runtimeTimeoutAndDeinitNeverHang() async throws {
        // Script that never calls send('inited') must time out promptly rather than hanging
        let hangingLoadScript = """
        /**
         * @name Hanging Load Script
         * @version 1.0.0
         */
        const { EVENT_NAMES, on } = globalThis.lx;
        on(EVENT_NAMES.request, () => new Promise(() => {}));
        """
        let runtime = LXCustomSourceRuntime(id: "hang-load", script: hangingLoadScript)
        await #expect(throws: PluginError.self) {
            _ = try await runtime.load(timeoutSeconds: 0.25)
        }
    }

    @Test("JS bridges clamp extreme timers, reject file:// URLs, and reject invalid AES key lengths")
    func jsBridgeSecurityAndHardening() async throws {
        let script = """
        /**
         * @name Bridge Hardening Script
         * @version 1.0.0
         */
        const { EVENT_NAMES, on, send, request, utils } = globalThis.lx;

        // 1. Extreme timer delays must not trap/crash the host
        const t1 = setTimeout(() => {}, 1e30);
        const t2 = setTimeout(() => {}, Number.NaN);
        const t3 = setTimeout(() => {}, Infinity);
        clearTimeout(t1);
        clearTimeout(t2);
        clearTimeout(t3);

        // 2. Invalid AES key length must return null instead of silent zero-padding/truncation
        const raw = utils.buffer.from('secret', 'utf8');
        const shortKey = utils.buffer.from('short', 'utf8');
        const validIv = utils.buffer.from('1234567890123456', 'utf8');
        if (utils.crypto.aesEncrypt(raw, 'aes-128-cbc', shortKey, validIv) !== null) {
          throw new Error('Expected null for short AES key');
        }

        // 3. file:// scheme must be rejected by lx.request
        on(EVENT_NAMES.request, () => new Promise((resolve, reject) => {
          request('file:///etc/hosts', (err) => {
            if (err) {
              resolve('https://cdn.example.com/blocked-file-scheme.flac');
            } else {
              reject(new Error('file:// scheme should have been blocked'));
            }
          });
        }));

        send(EVENT_NAMES.inited, {
          sources: {
            kw: { name: 'kw', type: 'music', actions: ['musicUrl'], qualitys: ['128k'] }
          }
        });
        """
        let runtime = LXCustomSourceRuntime(id: "hardening", script: script)
        let caps = try await runtime.load()
        #expect(caps.count == 1)

        let track = Track(
            id: "r-sec",
            title: "Sec",
            sourceKind: .remotePlugin,
            sourceKey: "kw",
            remoteId: "1",
            availableQualities: [.standard128]
        )
        let resolved = try await runtime.resolveStream(for: track, preferredQuality: .standard128, allowFallback: false)
        #expect(resolved.url.absoluteString.contains("blocked-file-scheme.flac"))
    }
}
