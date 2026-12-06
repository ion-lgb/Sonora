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
    static let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

    let session: URLSession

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

    /// Resolves lyrics from the track's own platform first, then falls back to cross-platform synced lyrics
    /// by title + artist if the origin platform has no lyrics for that specific version.
    public func fetchLyric(for track: Track) async -> LyricPayload? {
        guard track.isRemote else { return nil }
        let platform = track.sourceKey.lowercased()
        let primary: LyricPayload?
        switch platform {
        case "wy":
            primary = await fetchNetEaseLyric(songId: track.remoteId ?? track.id)
        case "tx":
            primary = await fetchQQLyric(songMid: track.extraMetadata["songmid"] ?? track.remoteId ?? track.id)
        case "kw":
            primary = await fetchKuwoLyric(rid: track.remoteId ?? track.id)
        case "kg":
            primary = await fetchKugouLyric(
                title: track.title,
                artist: track.artist,
                hash: track.extraMetadata["hash"] ?? track.remoteId ?? track.id,
                durationSeconds: track.duration
            )
        case "mg":
            if let lyricURL = track.extraMetadata["lyricUrl"] {
                primary = await fetchDirectLyric(urlString: lyricURL, sourceLabel: "咪咕音乐")
            } else {
                primary = nil
            }
        default:
            primary = nil
        }

        if let primary, !primary.lrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return primary
        }

        // Cross-platform lyric fallback for versions/covers missing lyrics on their origin platform
        return await fetchCrossPlatformFallbackLyric(for: track, excluding: platform)
    }

    /// Resolves a cover image URL on demand when a search result lacks artwork or its initial URL fails.
    public func fetchCoverURL(for track: Track) async -> String? {
        guard track.isRemote else { return nil }
        switch track.sourceKey.lowercased() {
        case "kw":
            let rid = track.remoteId ?? track.extraMetadata["songmid"] ?? ""
            guard !rid.isEmpty else { return nil }
            return await fetchKuwoCoverURL(rid: rid)
        case "kg":
            let hash = track.extraMetadata["hash"] ?? track.remoteId ?? ""
            guard !hash.isEmpty else { return nil }
            return await fetchKugouCoverURL(hash: hash)
        case "tx":
            let mid = track.extraMetadata["songmid"] ?? track.remoteId ?? ""
            guard !mid.isEmpty else { return nil }
            return await fetchQQSongDetail(songMid: mid)?.coverURL
        default:
            return nil
        }
    }

    // MARK: - NetEase Cloud Music (wy)

    private func searchNetEase(query: String, page: Int, limit: Int) async -> SearchResultPage? {
        guard let url = URL(string: "https://music.163.com/api/cloudsearch/pc") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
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
            var picURL = upgradeToHTTPS((albumDict?["picUrl"] as? String) ?? "")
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
        let candidateURLs = [
            "https://music.163.com/api/song/lyric?os=pc&id=\(songId)&lv=-1&kv=-1&tv=-1",
            "https://interface.music.163.com/api/song/lyric?id=\(songId)&lv=1&tv=1&rv=1"
        ]

        for urlString in candidateURLs {
            guard let url = URL(string: urlString) else { continue }
            var req = URLRequest(url: url)
            req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")

            guard let json = await fetchJSONDictionary(req) else { continue }
            let primaryLrc = ((json["lrc"] as? [String: Any])?["lyric"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackKLrc = ((json["klyric"] as? [String: Any])?["lyric"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let lrc = !primaryLrc.isEmpty ? primaryLrc : fallbackKLrc
            guard !lrc.isEmpty else { continue }

            let tlyric = (json["tlyric"] as? [String: Any])?["lyric"] as? String
            let rlyric = (json["romalrc"] as? [String: Any])?["lyric"] as? String
            return LyricPayload(
                lrc: lrc,
                tlyric: (tlyric?.isEmpty == false) ? tlyric : nil,
                rlyric: (rlyric?.isEmpty == false) ? rlyric : nil,
                sourceLabel: "网易云音乐"
            )
        }
        return nil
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
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")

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

            let picURL = buildKuwoCoverURL(from: item)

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

    private func buildKuwoCoverURL(from item: [String: Any]) -> String? {
        if let short = (item["web_albumpic_short"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !short.isEmpty {
            if short.hasPrefix("http://") || short.hasPrefix("https://") {
                return upgradeToHTTPS(short)
            }
            let upgraded = replaceKuwoSizePrefix(short, targetSize: "500")
            return "https://img2.kuwo.cn/star/albumcover/\(upgraded)"
        }
        if let artistShort = (item["web_artistpic_short"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !artistShort.isEmpty {
            if artistShort.hasPrefix("http://") || artistShort.hasPrefix("https://") {
                return upgradeToHTTPS(artistShort)
            }
            let upgraded = replaceKuwoSizePrefix(artistShort, targetSize: "500")
            return "https://img1.kuwo.cn/star/starheads/\(upgraded)"
        }
        if let mvPic = (item["hts_MVPIC"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !mvPic.isEmpty {
            return upgradeToHTTPS(mvPic)
        }
        return nil
    }

    private func replaceKuwoSizePrefix(_ path: String, targetSize: String) -> String {
        for prefix in ["120/", "70/", "150/", "240/", "300/"] {
            if path.hasPrefix(prefix) {
                return "\(targetSize)/" + path.dropFirst(prefix.count)
            }
        }
        return path
    }

    private func fetchKuwoCoverURL(rid: String) async -> String? {
        guard let url = URL(string: "https://artistpicserver.kuwo.cn/pic.web?corp=kuwo&type=rid_pic&pictype=500&size=500&rid=\(rid)") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard raw.hasPrefix("http://") || raw.hasPrefix("https://") else { return nil }
            // img1.kwcdn.kuwo.cn fails TLS on macOS, whereas img2.kuwo.cn serves the identical path over valid HTTPS
            let normalized = raw
                .replacingOccurrences(of: "http://img1.kwcdn.kuwo.cn/", with: "https://img2.kuwo.cn/")
                .replacingOccurrences(of: "https://img1.kwcdn.kuwo.cn/", with: "https://img2.kuwo.cn/")
            return upgradeToHTTPS(normalized)
        } catch {
            return nil
        }
    }

    private func fetchKuwoLyric(rid: String) async -> LyricPayload? {
        guard let url = URL(string: "https://www.kuwo.cn/openapi/v1/www/lyric/getlyric?musicId=\(rid)") else { return nil }
        var req = URLRequest(url: url)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer")

        guard let json = await fetchJSONDictionary(req),
              let data = json["data"] as? [String: Any],
              let lrcList = data["lrclist"] as? [[String: Any]],
              !lrcList.isEmpty else {
            return nil
        }

        let formatted = lrcList.compactMap { item -> String? in
            guard let rawLine = item["lineLyric"] as? String else { return nil }
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return nil }
            let sec: Double
            if let timeStr = item["time"] as? String, let parsed = Double(timeStr) {
                sec = parsed
            } else if let num = item["time"] as? Double {
                sec = num
            } else {
                return nil
            }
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
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")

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

            let picURL = extractKugouCoverURL(from: item)

            return Track(
                id: "remote:kg:\(hash)",
                title: title,
                artist: artist,
                album: album.isEmpty ? "未知专辑" : album,
                duration: duration,
                sourceKind: .remotePlugin,
                sourceKey: "kg",
                remoteId: hash,
                artworkURL: picURL,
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

    private func extractKugouCoverURL(from item: [String: Any]) -> String? {
        if let transParam = item["trans_param"] as? [String: Any],
           let unionCover = transParam["union_cover"] as? String,
           !unionCover.isEmpty {
            return normalizeKugouImageURL(unionCover)
        }
        if let sizable = item["album_sizable_cover"] as? String, !sizable.isEmpty {
            return normalizeKugouImageURL(sizable)
        }
        if let img = item["img"] as? String, !img.isEmpty {
            return normalizeKugouImageURL(img)
        }
        return nil
    }

    func normalizeKugouImageURL(_ raw: String) -> String {
        let sized = raw.replacingOccurrences(of: "{size}", with: "400")
        return upgradeToHTTPS(sized)
    }

    private func fetchKugouCoverURL(hash: String) async -> String? {
        guard let url = URL(string: "http://m.kugou.com/app/i/getSongInfo.php?cmd=playInfo&hash=\(hash)") else {
            return nil
        }
        var req = URLRequest(url: url)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        guard let json = await fetchJSONDictionary(req) else { return nil }
        for key in ["album_img", "imgUrl"] {
            if let raw = json[key] as? String, !raw.isEmpty {
                return normalizeKugouImageURL(raw)
            }
        }
        if let authors = json["authors"] as? [[String: Any]],
           let avatar = authors.first?["avatar"] as? String,
           !avatar.isEmpty {
            return normalizeKugouImageURL(avatar)
        }
        return nil
    }

    private func fetchKugouLyric(
        title: String,
        artist: String,
        hash: String,
        durationSeconds: TimeInterval,
        sourceLabel: String = "酷狗音乐"
    ) async -> LyricPayload? {
        var comps = URLComponents(string: "https://lyrics.kugou.com/search")
        let keyword = artist.isEmpty ? title : "\(artist) - \(title)"
        let durationMs = max(0, Int(durationSeconds * 1000))
        var items = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "hash", value: hash)
        ]
        if durationMs > 0 {
            items.append(URLQueryItem(name: "duration", value: String(durationMs)))
        }
        comps?.queryItems = items
        guard let searchURL = comps?.url else { return nil }

        var searchReq = URLRequest(url: searchURL)
        searchReq.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        guard let searchJSON = await fetchJSONDictionary(searchReq),
              let candidates = searchJSON["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let id = first["id"] as? String,
              let accesskey = first["accesskey"] as? String,
              !id.isEmpty, !accesskey.isEmpty else {
            return nil
        }

        var dlComps = URLComponents(string: "https://lyrics.kugou.com/download")
        dlComps?.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "accesskey", value: accesskey),
            URLQueryItem(name: "fmt", value: "lrc"),
            URLQueryItem(name: "charset", value: "utf8")
        ]
        guard let dlURL = dlComps?.url else { return nil }

        var dlReq = URLRequest(url: dlURL)
        dlReq.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        guard let dlJSON = await fetchJSONDictionary(dlReq),
              let contentB64 = dlJSON["content"] as? String,
              let decodedData = Data(base64Encoded: contentB64, options: .ignoreUnknownCharacters) else {
            return nil
        }

        var text = String(decoding: decodedData, as: UTF8.self)
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return LyricPayload(lrc: cleaned, sourceLabel: sourceLabel)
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
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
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
            let rawImg = ((item["imgItems"] as? [[String: Any]])?.last?["img"] as? String)
                ?? ((item["imgItems"] as? [[String: Any]])?.first?["img"] as? String)
            let imgURL = rawImg.map { upgradeToHTTPS($0) }

            var extra: [String: String] = ["id": primaryId]
            if !copyrightId.isEmpty { extra["copyrightId"] = copyrightId }
            if !contentId.isEmpty { extra["contentId"] = contentId }
            if let lyricUrl = item["lyricUrl"] as? String, !lyricUrl.isEmpty {
                extra["lyricUrl"] = upgradeToHTTPS(lyricUrl)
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

    private struct QQSongDetail: Sendable {
        let albumName: String
        let duration: TimeInterval
        let coverURL: String?
    }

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
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")

        guard let json = await fetchJSONDictionary(req),
              let data = json["data"] as? [String: Any],
              let songBox = data["song"] as? [String: Any],
              let items = songBox["itemlist"] as? [[String: Any]] else {
            return nil
        }

        let baseTracks: [Track] = items.prefix(limit).compactMap { item in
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

        // Concurrently enrich QQ tracks with real album title, duration, and high-res cover URL
        let enriched = await withTaskGroup(of: (Int, QQSongDetail?).self) { group -> [Track] in
            for (idx, track) in baseTracks.enumerated() {
                guard let mid = track.remoteId else { continue }
                group.addTask {
                    let detail = await self.fetchQQSongDetail(songMid: mid)
                    return (idx, detail)
                }
            }
            var updated = baseTracks
            for await (idx, detail) in group {
                if let detail {
                    if !detail.albumName.isEmpty {
                        updated[idx].album = detail.albumName
                    }
                    if detail.duration > 0 {
                        updated[idx].duration = detail.duration
                    }
                    updated[idx].artworkURL = detail.coverURL
                }
            }
            return updated
        }

        return SearchResultPage(
            tracks: enriched,
            page: 1,
            totalCount: enriched.count,
            hasMore: false,
            sourceName: LXPlatformInfo.displayName(for: "tx")
        )
    }

    private func fetchQQSongDetail(songMid: String) async -> QQSongDetail? {
        guard let url = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg") else { return nil }
        let payload: [String: Any] = [
            "songinfo": [
                "method": "get_song_detail_yqq",
                "module": "music.pf_song_detail_svr",
                "param": ["song_mid": songMid]
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        guard let json = await fetchJSONDictionary(req),
              let songInfo = json["songinfo"] as? [String: Any],
              let data = songInfo["data"] as? [String: Any],
              let trackInfo = data["track_info"] as? [String: Any] else {
            return nil
        }

        let albumDict = trackInfo["album"] as? [String: Any]
        let albumName = decodeHTMLEntities((albumDict?["name"] as? String) ?? "")
        let albumMid = (albumDict?["mid"] as? String) ?? ""
        let interval = Double(trackInfo["interval"] as? Int ?? 0)
        let coverURL = albumMid.isEmpty
            ? nil
            : "https://y.gtimg.cn/music/photo_new/T002R500x500M000\(albumMid).jpg"

        return QQSongDetail(albumName: albumName, duration: interval, coverURL: coverURL)
    }

    private func fetchQQLyric(songMid: String) async -> LyricPayload? {
        guard let url = URL(string: "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(songMid)&format=json&nobase64=1") else { return nil }
        var req = URLRequest(url: url)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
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

    // MARK: - Cross-Platform Synced Lyric Fallback

    private func fetchCrossPlatformFallbackLyric(for track: Track, excluding originPlatform: String) async -> LyricPayload? {
        let cleanTitle = stripBracketSuffixes(track.title)
        guard !cleanTitle.isEmpty else { return nil }
        let queries = [
            "\(cleanTitle) \(track.artist)".trimmingCharacters(in: .whitespacesAndNewlines),
            cleanTitle
        ]

        for query in queries {
            // 1. Try Kuwo lyric match
            if originPlatform != "kw",
               let page = await searchKuwo(query: query, page: 1, limit: 3) {
                for candidate in page.tracks {
                    if let rid = candidate.remoteId,
                       let payload = await fetchKuwoLyric(rid: rid),
                       !payload.lrc.isEmpty {
                        return LyricPayload(
                            lrc: payload.lrc,
                            tlyric: payload.tlyric,
                            rlyric: payload.rlyric,
                            sourceLabel: "酷我歌词匹配"
                        )
                    }
                }
            }

            // 2. Try Kugou lyric match
            if originPlatform != "kg",
               let page = await searchKugou(query: query, page: 1, limit: 3) {
                for candidate in page.tracks {
                    if let hash = candidate.remoteId,
                       let payload = await fetchKugouLyric(
                        title: candidate.title,
                        artist: candidate.artist,
                        hash: hash,
                        durationSeconds: candidate.duration,
                        sourceLabel: "酷狗歌词匹配"
                       ),
                       !payload.lrc.isEmpty {
                        return payload
                    }
                }
            }
        }
        return nil
    }

    private func fetchDirectLyric(urlString: String, sourceLabel: String) async -> LyricPayload? {
        guard let url = URL(string: upgradeToHTTPS(urlString)) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        do {
            let (data, _) = try await session.data(for: req)
            let text = String(decoding: data, as: UTF8.self)
            guard !text.isEmpty else { return nil }
            return LyricPayload(lrc: text, sourceLabel: sourceLabel)
        } catch {
            return nil
        }
    }

    // MARK: - Helpers

    func fetchJSONDictionary(_ request: URLRequest) async -> [String: Any]? {
        for attempt in 0..<2 {
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    if attempt == 0 && (http.statusCode >= 500 || http.statusCode == 429) {
                        try? await Task.sleep(for: .milliseconds(300))
                        continue
                    }
                    return nil
                }
                return try JSONSerialization.jsonObject(with: data) as? [String: Any]
            } catch {
                if attempt == 0 {
                    try? await Task.sleep(for: .milliseconds(300))
                    continue
                }
                return nil
            }
        }
        return nil
    }

    func upgradeToHTTPS(_ raw: String) -> String {
        if raw.hasPrefix("http://") {
            return "https://" + raw.dropFirst(7)
        }
        return raw
    }

    private func stripBracketSuffixes(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: #"\s*[\(（\[【].*$"#, options: .regularExpression) {
            let stripped = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                return stripped
            }
        }
        return trimmed
    }

    func decodeHTMLEntities(_ text: String) -> String {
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
