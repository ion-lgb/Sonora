import Foundation
import SonoraCore

public enum LXPlatformInfo {
    public static let searchablePlatformKeys: [String] = ["wy", "kw", "kg", "tx", "mg"]

    public static func displayName(for sourceKey: String) -> String {
        switch sourceKey.lowercased() {
        case "wy": return "网易云音乐"
        case "tx": return "QQ 音乐"
        case "kw": return "酷我音乐"
        case "kg": return "酷狗音乐"
        case "mg": return "咪咕音乐"
        case "qs", "sd": return "汽水音乐"
        default: return sourceKey.uppercased()
        }
    }
}

/// Built-in public catalog metadata & lyric provider for standard LX Music platform keys (`wy`, `kw`, `kg`, `tx`, `mg`).
/// Only retrieves public track metadata (title, artist, album, cover, public ID, lyrics).
/// Audio stream URLs are resolved strictly by the user's imported LX custom source `.js` script.
public final class LXPlatformCatalogProvider: Sendable {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        self.session = URLSession(configuration: config)
    }

    public func search(
        query: String,
        platforms: [String],
        page: Int = 1,
        limit: Int = 25
    ) async -> [SearchResultPage] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let targetPlatforms = platforms
            .map { $0.lowercased() }
            .filter { LXPlatformInfo.searchablePlatformKeys.contains($0) }

        guard !targetPlatforms.isEmpty else { return [] }

        return await withTaskGroup(of: SearchResultPage?.self) { group in
            for platform in targetPlatforms {
                group.addTask {
                    await self.searchPlatform(platform, query: trimmed, page: page, limit: limit)
                }
            }

            var pages: [SearchResultPage] = []
            for await pageResult in group {
                if let pageResult, !pageResult.tracks.isEmpty {
                    pages.append(pageResult)
                }
            }
            // Keep consistent platform display order
            let order = Dictionary(uniqueKeysWithValues: targetPlatforms.enumerated().map { ($0.element, $0.offset) })
            return pages.sorted { lhs, rhs in
                let lk = lhs.tracks.first?.sourceKey ?? ""
                let rk = rhs.tracks.first?.sourceKey ?? ""
                return (order[lk] ?? 99) < (order[rk] ?? 99)
            }
        }
    }

    public func searchPlatform(_ platform: String, query: String, page: Int, limit: Int) async -> SearchResultPage? {
        switch platform.lowercased() {
        case "wy": return await searchNetEase(query: query, page: page, limit: limit)
        case "kw": return await searchKuwo(query: query, page: page, limit: limit)
        case "kg": return await searchKugou(query: query, page: page, limit: limit)
        case "mg": return await searchMigu(query: query, page: page, limit: limit)
        case "tx": return await searchQQ(query: query, limit: limit)
        default: return nil
        }
    }

    public func fetchLyric(for track: Track) async -> LyricPayload? {
        guard track.isRemote else { return nil }
        switch track.sourceKey.lowercased() {
        case "wy": return await fetchNetEaseLyric(songId: track.remoteId ?? track.id)
        case "tx": return await fetchQQLyric(songMid: track.extraMetadata["songmid"] ?? track.remoteId ?? track.id)
        case "kw": return await fetchKuwoLyric(rid: track.remoteId ?? track.id)
        case "mg":
            if let lyricURL = track.extraMetadata["lyricUrl"] {
                return await fetchDirectLyric(urlString: lyricURL, sourceLabel: "咪咕音乐")
            }
            return nil
        default:
            return nil
        }
    }

    // MARK: - NetEase Cloud Music (wy)

    private func searchNetEase(query: String, page: Int, limit: Int) async -> SearchResultPage? {
        guard let url = URL(string: "https://music.163.com/api/cloudsearch/pc") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(max(0, (page - 1) * limit)))
        ]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        guard let json = await fetchJSONDictionary(req),
              let result = json["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]] else {
            return nil
        }

        let total = result["songCount"] as? Int ?? songs.count
        let tracks: [Track] = songs.compactMap { item in
            guard let idNum = item["id"] else { return nil }
            let songId = "\(idNum)"
            let title = decodeHTMLEntities((item["name"] as? String) ?? "")
            guard !title.isEmpty else { return nil }

            let artists = (item["ar"] as? [[String: Any]] ?? [])
                .compactMap { $0["name"] as? String }
                .joined(separator: " / ")
            let albumDict = item["al"] as? [String: Any]
            let albumName = (albumDict?["name"] as? String) ?? "未知专辑"
            var picURL = (albumDict?["picUrl"] as? String) ?? ""
            if picURL.hasPrefix("http://") {
                picURL = "https://" + picURL.dropFirst(7)
            }
            if !picURL.isEmpty && !picURL.contains("?") {
                picURL += "?param=400y400"
            }
            let dtMs = (item["dt"] as? Double) ?? Double(item["dt"] as? Int ?? 0)

            return Track(
                id: "remote:wy:\(songId)",
                title: title,
                artist: artists.isEmpty ? "未知艺人" : artists,
                album: albumName,
                duration: dtMs / 1000.0,
                sourceKind: .remotePlugin,
                sourceKey: "wy",
                remoteId: songId,
                artworkURL: picURL.isEmpty ? nil : picURL,
                availableQualities: []
            )
        }

        return SearchResultPage(
            tracks: tracks,
            page: page,
            totalCount: total,
            hasMore: page * limit < total,
            sourceName: LXPlatformInfo.displayName(for: "wy")
        )
    }

    private func fetchNetEaseLyric(songId: String) async -> LyricPayload? {
        guard let url = URL(string: "https://music.163.com/api/song/lyric?id=\(songId)&lv=1&kv=1&tv=-1") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com", forHTTPHeaderField: "Referer")

        guard let json = await fetchJSONDictionary(req) else { return nil }
        let lrc = (json["lrc"] as? [String: Any])?["lyric"] as? String ?? ""
        guard !lrc.isEmpty else { return nil }
        let tlyric = (json["tlyric"] as? [String: Any])?["lyric"] as? String
        let rlyric = (json["romalrc"] as? [String: Any])?["lyric"] as? String
        return LyricPayload(lrc: lrc, tlyric: tlyric, rlyric: rlyric, sourceLabel: "网易云音乐")
    }

    // MARK: - Kuwo Music (kw)

    private func searchKuwo(query: String, page: Int, limit: Int) async -> SearchResultPage? {
        var comps = URLComponents(string: "https://search.kuwo.cn/r.s")
        comps?.queryItems = [
            URLQueryItem(name: "client", value: "kt"),
            URLQueryItem(name: "all", value: query),
            URLQueryItem(name: "pn", value: String(max(0, page - 1))),
            URLQueryItem(name: "rn", value: String(limit)),
            URLQueryItem(name: "uid", value: "794762570"),
            URLQueryItem(name: "ver", value: "kwplayer_ar_9.2.2.1"),
            URLQueryItem(name: "vipver", value: "1"),
            URLQueryItem(name: "show_copyright_off", value: "1"),
            URLQueryItem(name: "newver", value: "1"),
            URLQueryItem(name: "ft", value: "music"),
            URLQueryItem(name: "cluster", value: "0"),
            URLQueryItem(name: "strategy", value: "2012"),
            URLQueryItem(name: "encoding", value: "utf8"),
            URLQueryItem(name: "rformat", value: "json"),
            URLQueryItem(name: "vermerge", value: "1"),
            URLQueryItem(name: "mobi", value: "1"),
            URLQueryItem(name: "issubtitle", value: "1")
        ]
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        guard let json = await fetchJSONDictionary(req),
              let abslist = json["abslist"] as? [[String: Any]] else {
            return nil
        }

        let total = Int((json["TOTAL"] as? String) ?? "") ?? abslist.count
        let tracks: [Track] = abslist.compactMap { item in
            let rawRid = (item["MUSICRID"] as? String) ?? ""
            let rid = rawRid.replacingOccurrences(of: "MUSIC_", with: "")
            guard !rid.isEmpty else { return nil }

            let title = decodeHTMLEntities((item["SONGNAME"] as? String) ?? "")
            guard !title.isEmpty else { return nil }

            let artist = decodeHTMLEntities((item["ARTIST"] as? String) ?? "未知艺人")
                .replacingOccurrences(of: "&", with: " / ")
            let album = decodeHTMLEntities((item["ALBUM"] as? String) ?? "未知专辑")
            let dur = Double((item["DURATION"] as? String) ?? "") ?? Double(item["DURATION"] as? Int ?? 0)

            var picURL: String?
            if let short = item["web_albumpic_short"] as? String, !short.isEmpty {
                let upgraded = short.hasPrefix("120/") ? "500/" + short.dropFirst(4) : short
                picURL = "https://img2.kuwo.cn/star/albumcover/\(upgraded)"
            }

            return Track(
                id: "remote:kw:\(rid)",
                title: title,
                artist: artist,
                album: album.isEmpty ? "未知专辑" : album,
                duration: dur,
                sourceKind: .remotePlugin,
                sourceKey: "kw",
                remoteId: rid,
                artworkURL: picURL,
                availableQualities: [],
                extraMetadata: ["songmid": rid]
            )
        }

        return SearchResultPage(
            tracks: tracks,
            page: page,
            totalCount: total,
            hasMore: page * limit < total,
            sourceName: LXPlatformInfo.displayName(for: "kw")
        )
    }

    private func fetchKuwoLyric(rid: String) async -> LyricPayload? {
        guard let url = URL(string: "https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId=\(rid)") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        guard let json = await fetchJSONDictionary(req),
              let data = json["data"] as? [String: Any],
              let lrcList = data["lrclist"] as? [[String: Any]],
              !lrcList.isEmpty else {
            return nil
        }

        let formatted = lrcList.compactMap { item -> String? in
            guard let line = item["lineLyric"] as? String,
                  let timeStr = item["time"] as? String,
                  let sec = Double(timeStr) else { return nil }
            let mins = Int(sec) / 60
            let rem = sec - Double(mins * 60)
            return String(format: "[%02d:%05.2f]%@", mins, rem, line)
        }.joined(separator: "\n")

        guard !formatted.isEmpty else { return nil }
        return LyricPayload(lrc: formatted, sourceLabel: "酷我音乐")
    }

    // MARK: - Kugou Music (kg)

    private func searchKugou(query: String, page: Int, limit: Int) async -> SearchResultPage? {
        var comps = URLComponents(string: "http://mobilecdn.kugou.com/api/v3/search/song")
        comps?.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "keyword", value: query),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "pagesize", value: String(limit)),
            URLQueryItem(name: "showtype", value: "1")
        ]
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        guard let json = await fetchJSONDictionary(req),
              let data = json["data"] as? [String: Any],
              let list = data["info"] as? [[String: Any]] else {
            return nil
        }

        let total = data["total"] as? Int ?? list.count
        let tracks: [Track] = list.compactMap { item in
            guard let hash = (item["hash"] as? String), !hash.isEmpty else { return nil }
            let title = decodeHTMLEntities((item["songname"] as? String) ?? "")
            guard !title.isEmpty else { return nil }
            let artist = decodeHTMLEntities((item["singername"] as? String) ?? "未知艺人")
            let album = decodeHTMLEntities((item["album_name"] as? String) ?? "未知专辑")
            let duration = Double(item["duration"] as? Int ?? 0)

            var extra: [String: String] = ["hash": hash]
            if let albumId = item["album_id"] as? String, !albumId.isEmpty {
                extra["albumId"] = albumId
            }
            if let sqHash = item["sqhash"] as? String, !sqHash.isEmpty {
                extra["sqhash"] = sqHash
            }

            return Track(
                id: "remote:kg:\(hash)",
                title: title,
                artist: artist,
                album: album.isEmpty ? "未知专辑" : album,
                duration: duration,
                sourceKind: .remotePlugin,
                sourceKey: "kg",
                remoteId: hash,
                availableQualities: [],
                extraMetadata: extra
            )
        }

        return SearchResultPage(
            tracks: tracks,
            page: page,
            totalCount: total,
            hasMore: page * limit < total,
            sourceName: LXPlatformInfo.displayName(for: "kg")
        )
    }

    // MARK: - Migu Music (mg)

    private func searchMigu(query: String, page: Int, limit: Int) async -> SearchResultPage? {
        var comps = URLComponents(string: "https://pd.musicapp.migu.cn/MIGUM3.0/v1.0/content/search_all.do")
        comps?.queryItems = [
            URLQueryItem(name: "text", value: query),
            URLQueryItem(name: "pageNo", value: String(page)),
            URLQueryItem(name: "pageSize", value: String(limit)),
            URLQueryItem(name: "searchSwitch", value: #"{"song":1}"#)
        ]
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.migu.cn/", forHTTPHeaderField: "Referer")

        guard let json = await fetchJSONDictionary(req),
              let songData = json["songResultData"] as? [String: Any],
              let results = songData["result"] as? [[String: Any]] else {
            return nil
        }

        let total = Int((songData["totalCount"] as? String) ?? "") ?? results.count
        let tracks: [Track] = results.compactMap { item in
            let id = (item["id"] as? String) ?? ""
            let contentId = (item["contentId"] as? String) ?? ""
            let copyrightId = (item["copyrightId"] as? String) ?? ""
            let primaryId = !id.isEmpty ? id : (!contentId.isEmpty ? contentId : copyrightId)
            guard !primaryId.isEmpty else { return nil }

            let title = decodeHTMLEntities((item["name"] as? String) ?? "")
            guard !title.isEmpty else { return nil }

            let singers = (item["singers"] as? [[String: Any]] ?? [])
                .compactMap { $0["name"] as? String }
                .joined(separator: " / ")
            let album = ((item["albums"] as? [[String: Any]])?.first?["name"] as? String) ?? "未知专辑"
            let imgURL = ((item["imgItems"] as? [[String: Any]])?.last?["img"] as? String)
                ?? ((item["imgItems"] as? [[String: Any]])?.first?["img"] as? String)

            var extra: [String: String] = ["id": primaryId]
            if !copyrightId.isEmpty { extra["copyrightId"] = copyrightId }
            if !contentId.isEmpty { extra["contentId"] = contentId }
            if let lyricUrl = item["lyricUrl"] as? String, !lyricUrl.isEmpty {
                extra["lyricUrl"] = lyricUrl
            }

            return Track(
                id: "remote:mg:\(primaryId)",
                title: title,
                artist: singers.isEmpty ? "未知艺人" : singers,
                album: album.isEmpty ? "未知专辑" : album,
                duration: 0,
                sourceKind: .remotePlugin,
                sourceKey: "mg",
                remoteId: primaryId,
                artworkURL: imgURL,
                availableQualities: [],
                extraMetadata: extra
            )
        }

        return SearchResultPage(
            tracks: tracks,
            page: page,
            totalCount: total,
            hasMore: page * limit < total,
            sourceName: LXPlatformInfo.displayName(for: "mg")
        )
    }

    // MARK: - QQ Music (tx)

    private func searchQQ(query: String, limit: Int) async -> SearchResultPage? {
        var comps = URLComponents(string: "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg")
        comps?.queryItems = [
            URLQueryItem(name: "is_xml", value: "0"),
            URLQueryItem(name: "key", value: query),
            URLQueryItem(name: "g_tk", value: "5381"),
            URLQueryItem(name: "loginUin", value: "0"),
            URLQueryItem(name: "hostUin", value: "0"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "inCharset", value: "utf8"),
            URLQueryItem(name: "outCharset", value: "utf-8")
        ]
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")

        guard let json = await fetchJSONDictionary(req),
              let data = json["data"] as? [String: Any],
              let songBox = data["song"] as? [String: Any],
              let items = songBox["itemlist"] as? [[String: Any]] else {
            return nil
        }

        let tracks: [Track] = items.prefix(limit).compactMap { item in
            guard let mid = item["mid"] as? String, !mid.isEmpty else { return nil }
            let title = decodeHTMLEntities((item["name"] as? String) ?? "")
            guard !title.isEmpty else { return nil }
            let singer = decodeHTMLEntities((item["singer"] as? String) ?? "未知艺人")
            let numericId = (item["id"] as? String) ?? ""

            return Track(
                id: "remote:tx:\(mid)",
                title: title,
                artist: singer,
                album: "QQ 音乐",
                duration: 0,
                sourceKind: .remotePlugin,
                sourceKey: "tx",
                remoteId: mid,
                availableQualities: [],
                extraMetadata: ["songmid": mid, "numericId": numericId]
            )
        }

        return SearchResultPage(
            tracks: tracks,
            page: 1,
            totalCount: tracks.count,
            hasMore: false,
            sourceName: LXPlatformInfo.displayName(for: "tx")
        )
    }

    private func fetchQQLyric(songMid: String) async -> LyricPayload? {
        guard let url = URL(string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(songMid)&format=json&nobase64=1") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")

        guard let json = await fetchJSONDictionary(req),
              let rawLrc = json["lyric"] as? String,
              !rawLrc.isEmpty else {
            return nil
        }
        let lrc = decodeHTMLEntities(rawLrc)
        let trans = (json["trans"] as? String).map { decodeHTMLEntities($0) }
        return LyricPayload(lrc: lrc, tlyric: trans?.isEmpty == false ? trans : nil, sourceLabel: "QQ 音乐")
    }

    private func fetchDirectLyric(urlString: String, sourceLabel: String) async -> LyricPayload? {
        guard let url = URL(string: urlString) else { return nil }
        do {
            let (data, _) = try await session.data(from: url)
            let text = String(decoding: data, as: UTF8.self)
            guard !text.isEmpty else { return nil }
            return LyricPayload(lrc: text, sourceLabel: sourceLabel)
        } catch {
            return nil
        }
    }

    // MARK: - Helpers

    private func fetchJSONDictionary(_ request: URLRequest) async -> [String: Any]? {
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        } catch {
            return nil
        }
    }

    private func decodeHTMLEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
