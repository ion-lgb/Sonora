import Foundation
import SonoraCore

/// Public online playlist discovery (歌单广场 & 歌单详情) across all 5 standard LX platforms (`wy`, `tx`, `kw`, `kg`, `mg`).
/// Fetches only public playlist metadata and track listings; audio streams are resolved strictly via user-imported LX source plugins.
public extension LXPlatformCatalogProvider {
    static func playlistTags(for platform: String) -> [PlaylistTagOption] {
        switch platform.lowercased() {
        case "wy":
            return [
                PlaylistTagOption(id: "wy-all", name: "推荐热门", value: "全部"),
                PlaylistTagOption(id: "wy-cn", name: "华语", value: "华语"),
                PlaylistTagOption(id: "wy-pop", name: "流行", value: "流行"),
                PlaylistTagOption(id: "wy-west", name: "欧美", value: "欧美"),
                PlaylistTagOption(id: "wy-jp", name: "日语", value: "日语"),
                PlaylistTagOption(id: "wy-rock", name: "摇滚", value: "摇滚"),
                PlaylistTagOption(id: "wy-folk", name: "民谣", value: "民谣"),
                PlaylistTagOption(id: "wy-elec", name: "电子", value: "电子"),
                PlaylistTagOption(id: "wy-light", name: "轻音乐", value: "轻音乐"),
                PlaylistTagOption(id: "wy-ost", name: "影视原声", value: "影视原声"),
                PlaylistTagOption(id: "wy-acg", name: "ACG", value: "ACG")
            ]
        case "tx":
            return [
                PlaylistTagOption(id: "tx-all", name: "推荐热门", value: "10000000"),
                PlaylistTagOption(id: "tx-cn", name: "国语", value: "165"),
                PlaylistTagOption(id: "tx-canton", name: "粤语", value: "166"),
                PlaylistTagOption(id: "tx-west", name: "欧美", value: "167"),
                PlaylistTagOption(id: "tx-pop", name: "流行", value: "6"),
                PlaylistTagOption(id: "tx-light", name: "轻音乐", value: "15"),
                PlaylistTagOption(id: "tx-rock", name: "摇滚", value: "11"),
                PlaylistTagOption(id: "tx-elec", name: "电子", value: "24"),
                PlaylistTagOption(id: "tx-ost", name: "影视原声", value: "133")
            ]
        case "kw":
            return [
                PlaylistTagOption(id: "kw-hot", name: "最热推荐", value: "hot"),
                PlaylistTagOption(id: "kw-new", name: "最新上线", value: "new")
            ]
        case "kg":
            return [
                PlaylistTagOption(id: "kg-hot", name: "热门推荐", value: "3"),
                PlaylistTagOption(id: "kg-new", name: "最新精选", value: "2"),
                PlaylistTagOption(id: "kg-soar", name: "飙升歌单", value: "6")
            ]
        case "mg":
            return [
                PlaylistTagOption(id: "mg-hot", name: "精选推荐", value: "1"),
                PlaylistTagOption(id: "mg-new", name: "最新歌单", value: "2")
            ]
        default:
            return []
        }
    }

    func fetchPlaylists(
        platform: String,
        tagValue: String? = nil,
        page: Int = 1,
        limit: Int = 24
    ) async -> RemotePlaylistPage {
        let key = platform.lowercased()
        let resolvedTag = tagValue ?? Self.playlistTags(for: key).first?.value ?? ""
        switch key {
        case "wy":
            return await fetchNetEasePlaylists(category: resolvedTag.isEmpty ? "全部" : resolvedTag, page: page, limit: limit)
        case "tx":
            let tagId = Int(resolvedTag) ?? 10000000
            return await fetchQQPlaylists(tagId: tagId, page: page, limit: limit)
        case "kw":
            return await fetchKuwoPlaylists(order: resolvedTag == "new" ? "new" : "hot", page: page, limit: limit)
        case "kg":
            let sort = Int(resolvedTag) ?? 3
            return await fetchKugouPlaylists(sort: sort, page: page, limit: limit)
        case "mg":
            let typeVal = resolvedTag == "2" ? 2 : 1
            return await fetchMiguPlaylists(type: typeVal, page: page, limit: limit)
        default:
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: key)
        }
    }

    func fetchPlaylistDetail(playlist: RemotePlaylist, limit: Int = 10_000) async -> RemotePlaylistDetail {
        switch playlist.sourceKey.lowercased() {
        case "wy":
            return await fetchNetEasePlaylistDetail(playlist: playlist, limit: limit)
        case "tx":
            return await fetchQQPlaylistDetail(playlist: playlist, limit: limit)
        case "kw":
            return await fetchKuwoPlaylistDetail(playlist: playlist, limit: limit)
        case "kg":
            return await fetchKugouPlaylistDetail(playlist: playlist, limit: limit)
        case "mg":
            return await fetchMiguPlaylistDetail(playlist: playlist, limit: limit)
        default:
            return RemotePlaylistDetail(playlist: playlist, tracks: [])
        }
    }

    /// Parses a share link (or raw share text containing a URL, or `platform:id` / pure ID with optional `preferredPlatform`),
    /// follows short-link redirects if needed, and fetches the full remote playlist detail + tracks.
    func resolveAndFetchPlaylist(
        fromShareInput input: String,
        preferredPlatform: String? = nil,
        limit: Int = 10_000
    ) async -> (detail: RemotePlaylistDetail, resolvedShareURL: String?)? {
        guard let parsed = await resolveShareLink(input: input, preferredPlatform: preferredPlatform) else {
            return nil
        }
        let seed = RemotePlaylist(
            remoteId: parsed.remoteId,
            sourceKey: parsed.sourceKey,
            title: ""
        )
        let detail = await fetchPlaylistDetail(playlist: seed, limit: limit)
        guard !detail.tracks.isEmpty || !detail.playlist.title.isEmpty else {
            return nil
        }
        var finalDetail = detail
        if finalDetail.playlist.title.isEmpty {
            finalDetail.playlist.title = "\(LXPlatformInfo.displayName(for: parsed.sourceKey))歌单 \(parsed.remoteId)"
        }
        return (finalDetail, parsed.canonicalURL)
    }

    /// Resolves platform (`wy`/`tx`/`kw`/`kg`/`mg`) and playlist ID from any share link or text,
    /// transparently following short-link HTTP redirects when necessary.
    func resolveShareLink(
        input: String,
        preferredPlatform: String? = nil
    ) async -> (sourceKey: String, remoteId: String, canonicalURL: String?)? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Direct synchronous parse first (covers canonical URLs, `platform:id`, and pure numeric IDs)
        if let direct = Self.parsePlaylistLinkSync(trimmed, preferredPlatform: preferredPlatform) {
            return direct
        }

        // 2. If input contains an HTTP(S) URL (e.g. short links like 163cn.tv, c6.y.qq.com, t1.kugou.com, c.migu.cn),
        //    follow redirects and inspect both final URL and lightweight HTML body fallback.
        guard let rawURLStr = Self.extractFirstHTTPURL(from: trimmed),
              let url = URL(string: rawURLStr) else {
            return nil
        }

        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        if let (data, response) = try? await URLSession.shared.data(for: req) {
            let finalURLStr = response.url?.absoluteString ?? rawURLStr
            if let fromFinal = Self.parsePlaylistLinkSync(finalURLStr, preferredPlatform: preferredPlatform) {
                return (fromFinal.sourceKey, fromFinal.remoteId, finalURLStr)
            }
            if let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
               let fromHTML = Self.parsePlaylistLinkFromHTML(html, finalURL: finalURLStr, preferredPlatform: preferredPlatform) {
                return (fromHTML.sourceKey, fromHTML.remoteId, finalURLStr)
            }
        }

        return nil
    }

    /// Pure synchronous parser for share links / share text / `platform:id` / pure numeric IDs across all 5 platforms.
    static func parsePlaylistLinkSync(
        _ input: String,
        preferredPlatform: String? = nil
    ) -> (sourceKey: String, remoteId: String, canonicalURL: String?)? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Shorthand: `wy:123456`, `tx:123456`, `kw:123456`, `kg:123456`, `mg:123456`
        if let shorthand = firstRegexGroups(in: trimmed, pattern: #"^(wy|tx|kw|kg|mg)\s*[:：]\s*(\d{4,20})$"#, caseInsensitive: true) {
            return (shorthand[0].lowercased(), shorthand[1], nil)
        }

        // Pure numeric ID when user explicitly chose a platform
        if let pref = preferredPlatform?.lowercased(),
           LXPlatformInfo.searchablePlatformKeys.contains(pref),
           trimmed.range(of: #"^\d{4,20}$"#, options: .regularExpression) != nil {
            return (pref, trimmed, nil)
        }

        let targetURL = extractFirstHTTPURL(from: trimmed) ?? trimmed
        let lower = targetURL.lowercased()

        // 1. NetEase Cloud Music (wy)
        if lower.contains("163.com") || lower.contains("music.163") {
            if let id = extractQueryParam(named: "id", from: targetURL)
                ?? firstRegexCapture(in: targetURL, pattern: #"/playlist/(\d+)"#)
                ?? firstRegexCapture(in: targetURL, pattern: #"playlist\?[^#]*\bid=(\d+)"#) {
                return ("wy", id, targetURL)
            }
        }

        // 2. QQ Music (tx)
        if lower.contains("qq.com") {
            if let id = firstRegexCapture(in: targetURL, pattern: #"/playlist/(\d+)"#)
                ?? extractQueryParam(named: "disstid", from: targetURL)
                ?? extractQueryParam(named: "tid", from: targetURL)
                ?? extractQueryParam(named: "id", from: targetURL) {
                return ("tx", id, targetURL)
            }
        }

        // 3. Kuwo Music (kw)
        if lower.contains("kuwo.cn") {
            if let id = firstRegexCapture(in: targetURL, pattern: #"/playlist_detail/(\d+)"#)
                ?? firstRegexCapture(in: targetURL, pattern: #"/playlist/(\d+)"#)
                ?? extractQueryParam(named: "pid", from: targetURL)
                ?? extractQueryParam(named: "id", from: targetURL) {
                return ("kw", id, targetURL)
            }
        }

        // 4. Kugou Music (kg)
        if lower.contains("kugou.com") {
            if let id = firstRegexCapture(in: targetURL, pattern: #"/special/single/(\d+)"#)
                ?? firstRegexCapture(in: targetURL, pattern: #"/plist/list/(\d+)"#)
                ?? extractQueryParam(named: "specialid", from: targetURL)
                ?? extractQueryParam(named: "id", from: targetURL) {
                return ("kg", id, targetURL)
            }
        }

        // 5. Migu Music (mg)
        if lower.contains("migu.cn") {
            if let id = firstRegexCapture(in: targetURL, pattern: #"/playlist/(\d+)"#)
                ?? extractQueryParam(named: "musicListId", from: targetURL)
                ?? extractQueryParam(named: "id", from: targetURL) {
                return ("mg", id, targetURL)
            }
        }

        return nil
    }

    private static func parsePlaylistLinkFromHTML(
        _ html: String,
        finalURL: String,
        preferredPlatform: String?
    ) -> (sourceKey: String, remoteId: String)? {
        let lowerURL = finalURL.lowercased()
        if lowerURL.contains("163") || html.contains("music.163.com") {
            if let id = firstRegexCapture(in: html, pattern: #"playlist\?id=(\d{5,20})"#)
                ?? firstRegexCapture(in: html, pattern: #"/playlist/(\d{5,20})"#) {
                return ("wy", id)
            }
        }
        if lowerURL.contains("qq.com") || html.contains("y.qq.com") {
            if let id = firstRegexCapture(in: html, pattern: #"(?:disstid|taoge\.html\?id=|/playlist/)(\d{5,20})"#)
                ?? firstRegexCapture(in: html, pattern: #""disstid"\s*:\s*"?(\d{5,20})"?"#) {
                return ("tx", id)
            }
        }
        if lowerURL.contains("kuwo") || html.contains("kuwo.cn") {
            if let id = firstRegexCapture(in: html, pattern: #"(?:playlist_detail/|playlist/|pid=)(\d{5,20})"#) {
                return ("kw", id)
            }
        }
        if lowerURL.contains("kugou") || html.contains("kugou.com") {
            if let id = firstRegexCapture(in: html, pattern: #"(?:specialid=|/special/single/|/plist/list/)(\d{4,20})"#)
                ?? firstRegexCapture(in: html, pattern: #""specialid"\s*:\s*"?(\d{4,20})"?"#) {
                return ("kg", id)
            }
        }
        if lowerURL.contains("migu") || html.contains("migu.cn") {
            if let id = firstRegexCapture(in: html, pattern: #"(?:musicListId=|/playlist/)(\d{5,20})"#) {
                return ("mg", id)
            }
        }
        if let pref = preferredPlatform?.lowercased(),
           LXPlatformInfo.searchablePlatformKeys.contains(pref),
           let id = firstRegexCapture(in: html, pattern: #"(?:playlist|disstid|specialid|musicListId)[=/":\s]+(\d{5,20})"#) {
            return (pref, id)
        }
        return nil
    }

    private static func extractFirstHTTPURL(from text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"https?://[^\s\u4e00-\u9fa5"'<>]+"#, options: .caseInsensitive) else {
            return nil
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: nsRange),
              let range = Range(match.range, in: text) else {
            return nil
        }
        var found = String(text[range])
        while let last = found.last, ".,;:!?)]}）】》」".contains(last) {
            found.removeLast()
        }
        return found
    }

    private static func extractQueryParam(named name: String, from rawURL: String) -> String? {
        let normalized = rawURL.replacingOccurrences(of: "/#/", with: "/")
        if let comps = URLComponents(string: normalized),
           let value = comps.queryItems?.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.value,
           value.range(of: #"^\d{4,20}$"#, options: .regularExpression) != nil {
            return value
        }
        return firstRegexCapture(in: rawURL, pattern: "(?:[?&])\(name)=(\\d{4,20})", caseInsensitive: true)
    }

    private static func firstRegexCapture(in text: String, pattern: String, caseInsensitive: Bool = false) -> String? {
        firstRegexGroups(in: text, pattern: pattern, caseInsensitive: caseInsensitive)?.first
    }

    private static func firstRegexGroups(in text: String, pattern: String, caseInsensitive: Bool = false) -> [String]? {
        let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: opts) else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: nsRange), match.numberOfRanges > 1 else {
            return nil
        }
        var groups: [String] = []
        for idx in 1..<match.numberOfRanges {
            if let r = Range(match.range(at: idx), in: text) {
                groups.append(String(text[r]))
            }
        }
        return groups.isEmpty ? nil : groups
    }

    // MARK: - NetEase Cloud Music (wy)

    private func fetchNetEasePlaylists(category: String, page: Int, limit: Int) async -> RemotePlaylistPage {
        var comps = URLComponents(string: "https://music.163.com/api/playlist/list")
        comps?.queryItems = [
            URLQueryItem(name: "cat", value: category),
            URLQueryItem(name: "order", value: "hot"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(max(0, (page - 1) * limit)))
        ]
        guard let url = comps?.url else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "wy")
        }
        var req = URLRequest(url: url)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")

        guard let json = await fetchJSONDictionary(req),
              let rawList = json["playlists"] as? [[String: Any]] else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "wy")
        }

        let hasMore = (json["more"] as? Bool) ?? (rawList.count >= limit)
        let playlists: [RemotePlaylist] = rawList.compactMap { item in
            guard let idVal = item["id"] else { return nil }
            let rid = "\(idVal)"
            let title = decodeHTMLEntities((item["name"] as? String) ?? "")
            guard !title.isEmpty else { return nil }
            let creator = ((item["creator"] as? [String: Any])?["nickname"] as? String) ?? "网易云音乐"
            let desc = decodeHTMLEntities((item["description"] as? String) ?? "")
            var cover = upgradeToHTTPS((item["coverImgUrl"] as? String) ?? "")
            if !cover.isEmpty && !cover.contains("?") {
                cover += "?param=400y400"
            }
            let playCount = (item["playCount"] as? Int64) ?? Int64(item["playCount"] as? Int ?? 0)
            let trackCount = item["trackCount"] as? Int

            return RemotePlaylist(
                remoteId: rid,
                sourceKey: "wy",
                title: title,
                creator: creator,
                descriptionText: desc,
                coverURL: cover.isEmpty ? nil : cover,
                playCountText: RemotePlaylist.formatPlayCount(playCount),
                trackCount: trackCount
            )
        }

        return RemotePlaylistPage(playlists: playlists, page: page, hasMore: hasMore, sourceKey: "wy")
    }

    private func fetchNetEasePlaylistDetail(playlist: RemotePlaylist, limit: Int) async -> RemotePlaylistDetail {
        guard let url = URL(string: "https://music.163.com/api/v6/playlist/detail?id=\(playlist.remoteId)&n=\(limit)") else {
            return RemotePlaylistDetail(playlist: playlist, tracks: [])
        }
        var req = URLRequest(url: url)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")

        guard let json = await fetchJSONDictionary(req),
              let pl = json["playlist"] as? [String: Any] else {
            return RemotePlaylistDetail(playlist: playlist, tracks: [])
        }

        var updated = playlist
        if let name = pl["name"] as? String, !name.isEmpty {
            updated.title = decodeHTMLEntities(name)
        }
        if let creatorName = (pl["creator"] as? [String: Any])?["nickname"] as? String, !creatorName.isEmpty {
            updated.creator = decodeHTMLEntities(creatorName)
        }
        if let coverRaw = pl["coverImgUrl"] as? String, !coverRaw.isEmpty {
            var cover = upgradeToHTTPS(coverRaw)
            if !cover.contains("?") { cover += "?param=400y400" }
            updated.coverURL = cover
        }
        if let desc = pl["description"] as? String, !desc.isEmpty {
            updated.descriptionText = decodeHTMLEntities(desc)
        }
        if let count = pl["trackCount"] as? Int {
            updated.trackCount = count
        }

        let trackIds: [Int64] = ((pl["trackIds"] as? [[String: Any]]) ?? [])
            .prefix(limit)
            .compactMap { item in
                if let n = item["id"] as? Int64 { return n }
                if let n = item["id"] as? Int { return Int64(n) }
                return nil
            }

        let songItems: [[String: Any]]
        if trackIds.count > ((pl["tracks"] as? [[String: Any]])?.count ?? 0) {
            var batched: [[String: Any]] = []
            let chunkSize = 200
            var offset = 0
            while offset < trackIds.count {
                let end = min(offset + chunkSize, trackIds.count)
                let slice = Array(trackIds[offset..<end])
                if let chunkSongs = await fetchNetEaseSongsByIds(slice) {
                    batched.append(contentsOf: chunkSongs)
                }
                offset = end
            }
            songItems = batched.isEmpty ? ((pl["tracks"] as? [[String: Any]]) ?? []) : batched
        } else {
            songItems = (pl["tracks"] as? [[String: Any]]) ?? []
        }

        let tracks = songItems.compactMap { parseNetEaseTrack($0) }
        return RemotePlaylistDetail(playlist: updated, tracks: tracks)
    }

    private func fetchNetEaseSongsByIds(_ ids: [Int64]) async -> [[String: Any]]? {
        guard !ids.isEmpty, let url = URL(string: "https://music.163.com/api/v3/song/detail") else { return nil }
        let cArray = ids.map { ["id": $0] }
        guard let cJSONData = try? JSONSerialization.data(withJSONObject: cArray),
              let cJSON = String(data: cJSONData, encoding: .utf8) else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var comps = URLComponents()
        comps.queryItems = [URLQueryItem(name: "c", value: cJSON)]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        guard let json = await fetchJSONDictionary(req),
              let songs = json["songs"] as? [[String: Any]] else { return nil }
        return songs
    }

    private func parseNetEaseTrack(_ item: [String: Any]) -> Track? {
        guard let idNum = item["id"] else { return nil }
        let songId = "\(idNum)"
        let title = decodeHTMLEntities((item["name"] as? String) ?? "")
        guard !title.isEmpty else { return nil }
        let artists = (item["ar"] as? [[String: Any]] ?? [])
            .compactMap { $0["name"] as? String }
            .joined(separator: " / ")
        let albumDict = item["al"] as? [String: Any]
        let albumName = decodeHTMLEntities((albumDict?["name"] as? String) ?? "未知专辑")
        var picURL = upgradeToHTTPS((albumDict?["picUrl"] as? String) ?? "")
        if !picURL.isEmpty && !picURL.contains("?") {
            picURL += "?param=400y400"
        }
        let dtMs = (item["dt"] as? Double) ?? Double(item["dt"] as? Int ?? 0)
        return Track(
            id: "remote:wy:\(songId)",
            title: title,
            artist: artists.isEmpty ? "未知艺人" : artists,
            album: albumName.isEmpty ? "未知专辑" : albumName,
            duration: dtMs / 1000.0,
            sourceKind: .remotePlugin,
            sourceKey: "wy",
            remoteId: songId,
            artworkURL: picURL.isEmpty ? nil : picURL,
            availableQualities: []
        )
    }

    // MARK: - QQ Music (tx)

    private func fetchQQPlaylists(tagId: Int, page: Int, limit: Int) async -> RemotePlaylistPage {
        guard let url = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg") else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "tx")
        }
        let sin = max(0, (page - 1) * limit)
        let payload: [String: Any] = [
            "comm": ["cv": 1602, "ct": 20],
            "playlist": [
                "method": "get_playlist_by_tag",
                "module": "playlist.PlayListPlazaServer",
                "param": [
                    "id": tagId,
                    "sin": sin,
                    "size": limit,
                    "order": 5,
                    "cur_page": page
                ]
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "tx")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        guard let json = await fetchJSONDictionary(req),
              let pl = json["playlist"] as? [String: Any],
              let data = pl["data"] as? [String: Any],
              let list = data["v_playlist"] as? [[String: Any]] else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "tx")
        }

        let total = (data["total"] as? Int) ?? 0
        let playlists: [RemotePlaylist] = list.compactMap { item in
            guard let tidVal = item["tid"] else { return nil }
            let tid = "\(tidVal)"
            let title = decodeHTMLEntities((item["title"] as? String) ?? "")
            guard !title.isEmpty else { return nil }
            let creator = ((item["creator_info"] as? [String: Any])?["nick"] as? String) ?? "QQ 音乐"
            let rawCover = (item["cover_url_big"] as? String)
                ?? (item["cover_url_medium"] as? String)
                ?? (item["cover_url_small"] as? String)
                ?? ""
            let cover = upgradeToHTTPS(rawCover)
            let accessNum = (item["access_num"] as? Int64) ?? Int64(item["access_num"] as? Int ?? 0)
            let songCount = (item["song_ids"] as? [Any])?.count

            return RemotePlaylist(
                remoteId: tid,
                sourceKey: "tx",
                title: title,
                creator: creator,
                descriptionText: decodeHTMLEntities((item["desc"] as? String) ?? ""),
                coverURL: cover.isEmpty ? nil : cover,
                playCountText: RemotePlaylist.formatPlayCount(accessNum),
                trackCount: songCount
            )
        }

        let hasMore = total > 0 ? (sin + playlists.count < total) : (playlists.count >= limit)
        return RemotePlaylistPage(playlists: playlists, page: page, hasMore: hasMore, sourceKey: "tx")
    }

    private func fetchQQPlaylistDetail(playlist: RemotePlaylist, limit: Int) async -> RemotePlaylistDetail {
        // 1. Primary endpoint: c.y.qq.com cdinfo
        if let url = URL(string: "https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&disstid=\(playlist.remoteId)&format=json") {
            var req = URLRequest(url: url)
            req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")

            if let json = await fetchJSONDictionary(req),
               let cdlist = json["cdlist"] as? [[String: Any]],
               let cd = cdlist.first,
               let songs = cd["songlist"] as? [[String: Any]],
               !songs.isEmpty {
                var updated = playlist
                if let dissname = cd["dissname"] as? String, !dissname.isEmpty {
                    updated.title = decodeHTMLEntities(dissname)
                }
                if let logo = cd["logo"] as? String, !logo.isEmpty {
                    updated.coverURL = upgradeToHTTPS(logo)
                }
                if let nick = (cd["nickname"] as? String ?? cd["nick"] as? String), !nick.isEmpty {
                    updated.creator = decodeHTMLEntities(nick)
                }
                if let desc = cd["desc"] as? String, !desc.isEmpty {
                    updated.descriptionText = stripHTMLTags(decodeHTMLEntities(desc))
                }
                updated.trackCount = songs.count

                let tracks: [Track] = songs.prefix(limit).compactMap { item in
                    guard let mid = item["songmid"] as? String, !mid.isEmpty else { return nil }
                    let title = decodeHTMLEntities((item["songname"] as? String) ?? "")
                    guard !title.isEmpty else { return nil }
                    let singers = (item["singer"] as? [[String: Any]] ?? [])
                        .compactMap { $0["name"] as? String }
                        .joined(separator: " / ")
                    let album = decodeHTMLEntities((item["albumname"] as? String) ?? "QQ 音乐")
                    let albumMid = (item["albummid"] as? String) ?? ""
                    let coverURL = albumMid.isEmpty ? nil : "https://y.gtimg.cn/music/photo_new/T002R500x500M000\(albumMid).jpg"
                    let interval = Double(item["interval"] as? Int ?? 0)
                    let numericId = item["songid"].map { "\($0)" } ?? ""

                    return Track(
                        id: "remote:tx:\(mid)",
                        title: title,
                        artist: singers.isEmpty ? "未知艺人" : singers,
                        album: album.isEmpty ? "QQ 音乐" : album,
                        duration: interval,
                        sourceKind: .remotePlugin,
                        sourceKey: "tx",
                        remoteId: mid,
                        artworkURL: coverURL,
                        availableQualities: [],
                        extraMetadata: ["songmid": mid, "numericId": numericId]
                    )
                }
                return RemotePlaylistDetail(playlist: updated, tracks: tracks)
            }
        }

        // 2. Fallback endpoint: u.y.qq.com musicu aiDissInfo (paginated for large playlists)
        if let tidInt = Int64(playlist.remoteId),
           let url = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg") {
            let pageSize = 300
            var begin = 0
            var allTracks: [Track] = []
            var updated = playlist

            for _ in 0..<40 {
                let remaining = limit - allTracks.count
                if remaining <= 0 { break }
                let requestNum = min(pageSize, remaining)
                let payload: [String: Any] = [
                    "req_0": [
                        "module": "music.srfDissInfo.aiDissInfo",
                        "method": "uniform_get_Dissinfo",
                        "param": [
                            "disstid": tidInt,
                            "userinfo": begin == 0 ? 1 : 0,
                            "tag": begin == 0 ? 1 : 0,
                            "song_begin": begin,
                            "song_num": requestNum
                        ]
                    ]
                ]
                guard let body = try? JSONSerialization.data(withJSONObject: payload) else { break }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.httpBody = body
                req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
                req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")

                guard let json = await fetchJSONDictionary(req),
                      let req0 = json["req_0"] as? [String: Any],
                      let data = req0["data"] as? [String: Any],
                      let songs = data["songlist"] as? [[String: Any]],
                      !songs.isEmpty else {
                    break
                }

                if begin == 0, let dirinfo = data["dirinfo"] as? [String: Any] {
                    if let title = dirinfo["title"] as? String, !title.isEmpty {
                        updated.title = decodeHTMLEntities(title)
                    }
                    if let picurl = dirinfo["picurl"] as? String, !picurl.isEmpty {
                        updated.coverURL = upgradeToHTTPS(picurl)
                    }
                    if let nick = (dirinfo["creator"] as? [String: Any])?["nick"] as? String, !nick.isEmpty {
                        updated.creator = decodeHTMLEntities(nick)
                    }
                    if let desc = dirinfo["desc"] as? String, !desc.isEmpty {
                        updated.descriptionText = stripHTMLTags(decodeHTMLEntities(desc))
                    }
                }

                let pageTracks: [Track] = songs.compactMap { item in
                    guard let mid = item["mid"] as? String, !mid.isEmpty else { return nil }
                    let title = decodeHTMLEntities((item["name"] as? String) ?? "")
                    guard !title.isEmpty else { return nil }
                    let singers = (item["singer"] as? [[String: Any]] ?? [])
                        .compactMap { $0["name"] as? String }
                        .joined(separator: " / ")
                    let albumDict = item["album"] as? [String: Any]
                    let album = decodeHTMLEntities((albumDict?["name"] as? String) ?? "QQ 音乐")
                    let albumMid = (albumDict?["mid"] as? String) ?? ""
                    let coverURL = albumMid.isEmpty ? nil : "https://y.gtimg.cn/music/photo_new/T002R500x500M000\(albumMid).jpg"
                    let interval = Double(item["interval"] as? Int ?? 0)
                    let numericId = item["id"].map { "\($0)" } ?? ""

                    return Track(
                        id: "remote:tx:\(mid)",
                        title: title,
                        artist: singers.isEmpty ? "未知艺人" : singers,
                        album: album.isEmpty ? "QQ 音乐" : album,
                        duration: interval,
                        sourceKind: .remotePlugin,
                        sourceKey: "tx",
                        remoteId: mid,
                        artworkURL: coverURL,
                        availableQualities: [],
                        extraMetadata: ["songmid": mid, "numericId": numericId]
                    )
                }
                allTracks.append(contentsOf: pageTracks)

                let totalSongs = (data["total_song_num"] as? Int) ?? 0
                begin += songs.count
                if songs.count < requestNum || (totalSongs > 0 && begin >= totalSongs) {
                    break
                }
            }

            if !allTracks.isEmpty {
                updated.trackCount = allTracks.count
                return RemotePlaylistDetail(playlist: updated, tracks: allTracks)
            }
        }

        return RemotePlaylistDetail(playlist: playlist, tracks: [])
    }

    // MARK: - Kuwo Music (kw)

    private func fetchKuwoPlaylists(order: String, page: Int, limit: Int) async -> RemotePlaylistPage {
        var comps = URLComponents(string: "https://wapi.kuwo.cn/api/pc/classify/playlist/getRcmPlayList")
        comps?.queryItems = [
            URLQueryItem(name: "loginUid", value: "0"),
            URLQueryItem(name: "loginSid", value: "0"),
            URLQueryItem(name: "appUid", value: "76039576"),
            URLQueryItem(name: "pn", value: String(max(1, page))),
            URLQueryItem(name: "rn", value: String(limit)),
            URLQueryItem(name: "order", value: order)
        ]
        guard let url = comps?.url else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "kw")
        }
        var req = URLRequest(url: url)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer")

        guard let json = await fetchJSONDictionary(req),
              let data = json["data"] as? [String: Any],
              let list = data["data"] as? [[String: Any]] else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "kw")
        }

        let total = (data["total"] as? Int) ?? 0
        let playlists: [RemotePlaylist] = list.compactMap { item in
            guard let idVal = item["id"] else { return nil }
            let pid = "\(idVal)"
            let title = decodeHTMLEntities((item["name"] as? String) ?? "")
            guard !title.isEmpty else { return nil }
            let creator = decodeHTMLEntities((item["uname"] as? String) ?? "酷我音乐")
            let desc = decodeHTMLEntities((item["desc"] as? String) ?? "")
            let img = upgradeToHTTPS((item["img"] as? String) ?? "")
            let listenCnt = (item["listencnt"] as? Int64) ?? Int64(item["listencnt"] as? Int ?? 0)
            let totalSongs = item["total"] as? Int

            return RemotePlaylist(
                remoteId: pid,
                sourceKey: "kw",
                title: title,
                creator: creator.isEmpty ? "酷我音乐" : creator,
                descriptionText: desc,
                coverURL: img.isEmpty ? nil : img,
                playCountText: RemotePlaylist.formatPlayCount(listenCnt),
                trackCount: totalSongs
            )
        }

        let hasMore = total > 0 ? (page * limit < total) : (playlists.count >= limit)
        return RemotePlaylistPage(playlists: playlists, page: page, hasMore: hasMore, sourceKey: "kw")
    }

    private func fetchKuwoPlaylistDetail(playlist: RemotePlaylist, limit: Int) async -> RemotePlaylistDetail {
        let pageSize = 300
        var updated = playlist
        var allTracks: [Track] = []
        var seenIds = Set<String>()

        for page in 0..<40 {
            let remaining = limit - allTracks.count
            if remaining <= 0 { break }
            let rn = min(pageSize, remaining)

            var comps = URLComponents(string: "https://nplserver.kuwo.cn/pl.svc")
            comps?.queryItems = [
                URLQueryItem(name: "op", value: "getlistinfo"),
                URLQueryItem(name: "pid", value: playlist.remoteId),
                URLQueryItem(name: "pn", value: String(page)),
                URLQueryItem(name: "rn", value: String(rn)),
                URLQueryItem(name: "encode", value: "utf8"),
                URLQueryItem(name: "keyset", value: "pl2012"),
                URLQueryItem(name: "identity", value: "kuwo"),
                URLQueryItem(name: "pcmp4", value: "1"),
                URLQueryItem(name: "vipver", value: "MUSIC_9.0.5.0_W1"),
                URLQueryItem(name: "newver", value: "1")
            ]
            guard let url = comps?.url else { break }
            var req = URLRequest(url: url)
            req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer")

            guard let json = await fetchJSONDictionary(req),
                  let list = json["musiclist"] as? [[String: Any]],
                  !list.isEmpty else {
                break
            }

            if page == 0 {
                if let title = json["title"] as? String, !title.isEmpty {
                    updated.title = decodeHTMLEntities(title)
                }
                if let pic = (json["pic"] as? String ?? json["pic200"] as? String), !pic.isEmpty {
                    updated.coverURL = upgradeToHTTPS(pic)
                }
                if let uname = json["uname"] as? String, !uname.isEmpty {
                    updated.creator = decodeHTMLEntities(uname)
                }
                if let info = json["info"] as? String, !info.isEmpty {
                    updated.descriptionText = decodeHTMLEntities(info)
                }
            }

            for item in list {
                guard let rawId = item["id"] else { continue }
                let rid = "\(rawId)".replacingOccurrences(of: "MUSIC_", with: "")
                guard !rid.isEmpty, seenIds.insert(rid).inserted else { continue }
                let title = decodeHTMLEntities((item["name"] as? String) ?? "")
                guard !title.isEmpty else { continue }
                let artist = decodeHTMLEntities((item["artist"] as? String) ?? "未知艺人")
                    .replacingOccurrences(of: "&", with: " / ")
                let album = decodeHTMLEntities((item["album"] as? String) ?? "未知专辑")
                let dur = Double((item["duration"] as? String) ?? "") ?? Double(item["duration"] as? Int ?? 0)
                let rawPic = ((item["albumpic"] as? String)?.isEmpty == false ? (item["albumpic"] as? String) : nil)
                    ?? ((item["musicPic"] as? String)?.isEmpty == false ? (item["musicPic"] as? String) : nil)
                    ?? ((item["artistPic"] as? String)?.isEmpty == false ? (item["artistPic"] as? String) : nil)
                let normalizedPic = rawPic.map {
                    upgradeToHTTPS($0.replacingOccurrences(of: "http://img1.kwcdn.kuwo.cn/", with: "https://img2.kuwo.cn/"))
                }

                allTracks.append(
                    Track(
                        id: "remote:kw:\(rid)",
                        title: title,
                        artist: artist.isEmpty ? "未知艺人" : artist,
                        album: album.isEmpty ? "未知专辑" : album,
                        duration: dur,
                        sourceKind: .remotePlugin,
                        sourceKey: "kw",
                        remoteId: rid,
                        artworkURL: normalizedPic,
                        availableQualities: [],
                        extraMetadata: ["songmid": rid]
                    )
                )
            }

            let totalCount = Int((json["total"] as? String) ?? "") ?? (json["total"] as? Int ?? 0)
            if list.count < rn || (totalCount > 0 && allTracks.count >= totalCount) {
                break
            }
        }

        updated.trackCount = allTracks.count
        return RemotePlaylistDetail(playlist: updated, tracks: allTracks)
    }

    // MARK: - Kugou Music (kg)

    private func fetchKugouPlaylists(sort: Int, page: Int, limit: Int) async -> RemotePlaylistPage {
        var comps = URLComponents(string: "http://mobilecdn.kugou.com/api/v3/category/special")
        comps?.queryItems = [
            URLQueryItem(name: "plat", value: "0"),
            URLQueryItem(name: "withsong", value: "0"),
            URLQueryItem(name: "sort", value: String(sort)),
            URLQueryItem(name: "categoryid", value: "0"),
            URLQueryItem(name: "page", value: String(max(1, page))),
            URLQueryItem(name: "pagesize", value: String(limit))
        ]
        guard let url = comps?.url else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "kg")
        }
        var req = URLRequest(url: url)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")

        guard let json = await fetchJSONDictionary(req),
              let data = json["data"] as? [String: Any],
              let info = data["info"] as? [[String: Any]] else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "kg")
        }

        let total = (data["total"] as? Int) ?? 0
        let playlists: [RemotePlaylist] = info.compactMap { item in
            guard let sidVal = item["specialid"] else { return nil }
            let sid = "\(sidVal)"
            let title = decodeHTMLEntities((item["specialname"] as? String) ?? "")
            guard !title.isEmpty else { return nil }
            let creator = decodeHTMLEntities((item["username"] as? String) ?? (item["nickname"] as? String) ?? "酷狗音乐")
            let desc = decodeHTMLEntities((item["intro"] as? String) ?? "")
            let rawImg = (item["imgurl"] as? String) ?? ""
            let cover = rawImg.isEmpty ? nil : normalizeKugouImageURL(rawImg)
            let playCount = (item["playcount"] as? Int64) ?? Int64(item["playcount"] as? Int ?? 0)
            let songCount = item["songcount"] as? Int

            return RemotePlaylist(
                remoteId: sid,
                sourceKey: "kg",
                title: title,
                creator: creator.isEmpty ? "酷狗音乐" : creator,
                descriptionText: desc,
                coverURL: cover,
                playCountText: RemotePlaylist.formatPlayCount(playCount),
                trackCount: songCount
            )
        }

        let hasMore = total > 0 ? (page * limit < total) : (playlists.count >= limit)
        return RemotePlaylistPage(playlists: playlists, page: page, hasMore: hasMore, sourceKey: "kg")
    }

    private func fetchKugouPlaylistDetail(playlist: RemotePlaylist, limit: Int) async -> RemotePlaylistDetail {
        let pageSize = 300
        var allTracks: [Track] = []
        var seenHashes = Set<String>()

        for page in 1...40 {
            let remaining = limit - allTracks.count
            if remaining <= 0 { break }
            let reqSize = min(pageSize, remaining)

            var comps = URLComponents(string: "http://mobilecdn.kugou.com/api/v3/special/song")
            comps?.queryItems = [
                URLQueryItem(name: "plat", value: "0"),
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "pagesize", value: String(reqSize)),
                URLQueryItem(name: "version", value: "9108"),
                URLQueryItem(name: "specialid", value: playlist.remoteId)
            ]
            guard let url = comps?.url else { break }
            var req = URLRequest(url: url)
            req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")

            guard let json = await fetchJSONDictionary(req),
                  let data = json["data"] as? [String: Any],
                  let list = data["info"] as? [[String: Any]],
                  !list.isEmpty else {
                break
            }

            for item in list {
                guard let hash = item["hash"] as? String, !hash.isEmpty, seenHashes.insert(hash).inserted else { continue }
                let filename = decodeHTMLEntities((item["filename"] as? String) ?? "")
                guard !filename.isEmpty else { continue }

                let (artist, title): (String, String) = {
                    if let sepRange = filename.range(of: " - ") {
                        let a = String(filename[..<sepRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                        let t = String(filename[sepRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                        return (a.isEmpty ? "未知艺人" : a, t.isEmpty ? filename : t)
                    }
                    return ("未知艺人", filename)
                }()

                let album = decodeHTMLEntities((item["remark"] as? String) ?? "酷狗音乐")
                let duration = Double(item["duration"] as? Int ?? 0)

                var coverURL: String?
                if let trans = item["trans_param"] as? [String: Any],
                   let unionCover = trans["union_cover"] as? String,
                   !unionCover.isEmpty {
                    coverURL = normalizeKugouImageURL(unionCover)
                }

                var extra: [String: String] = ["hash": hash]
                if let albumId = item["album_id"] as? String, !albumId.isEmpty {
                    extra["albumId"] = albumId
                }
                if let sqHash = item["sqhash"] as? String, !sqHash.isEmpty {
                    extra["sqhash"] = sqHash
                }

                allTracks.append(
                    Track(
                        id: "remote:kg:\(hash)",
                        title: title,
                        artist: artist,
                        album: album.isEmpty ? "酷狗音乐" : album,
                        duration: duration,
                        sourceKind: .remotePlugin,
                        sourceKey: "kg",
                        remoteId: hash,
                        artworkURL: coverURL,
                        availableQualities: [],
                        extraMetadata: extra
                    )
                )
            }

            let totalCount = (data["total"] as? Int) ?? 0
            if list.count < reqSize || (totalCount > 0 && allTracks.count >= totalCount) {
                break
            }
        }

        var updated = playlist
        if updated.title.isEmpty || updated.coverURL == nil {
            if let infoURL = URL(string: "http://mobilecdn.kugou.com/api/v3/special/info?specialid=\(playlist.remoteId)") {
                var infoReq = URLRequest(url: infoURL)
                infoReq.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
                if let infoJSON = await fetchJSONDictionary(infoReq),
                   let infoData = infoJSON["data"] as? [String: Any] {
                    if let sname = infoData["specialname"] as? String, !sname.isEmpty {
                        updated.title = decodeHTMLEntities(sname)
                    }
                    if let rawImg = infoData["imgurl"] as? String, !rawImg.isEmpty {
                        updated.coverURL = normalizeKugouImageURL(rawImg)
                    }
                    if let nick = (infoData["nickname"] as? String ?? infoData["username"] as? String), !nick.isEmpty {
                        updated.creator = decodeHTMLEntities(nick)
                    }
                    if let intro = infoData["intro"] as? String, !intro.isEmpty {
                        updated.descriptionText = decodeHTMLEntities(intro)
                    }
                }
            }
        }
        updated.trackCount = allTracks.count
        return RemotePlaylistDetail(playlist: updated, tracks: allTracks)
    }

    // MARK: - Migu Music (mg)

    private func fetchMiguPlaylists(type: Int, page: Int, limit: Int) async -> RemotePlaylistPage {
        var comps = URLComponents(string: "https://app.c.nf.migu.cn/MIGUM2.0/v2.0/content/getMusicData.do")
        comps?.queryItems = [
            URLQueryItem(name: "count", value: String(limit)),
            URLQueryItem(name: "start", value: String(max(1, page))),
            URLQueryItem(name: "templateVersion", value: "5"),
            URLQueryItem(name: "type", value: String(type))
        ]
        guard let url = comps?.url else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "mg")
        }
        var req = URLRequest(url: url)
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://music.migu.cn/", forHTTPHeaderField: "Referer")

        guard let json = await fetchJSONDictionary(req),
              let data = json["data"] as? [String: Any],
              let contentList = data["contentItemList"] as? [[String: Any]],
              let itemList = contentList.first?["itemList"] as? [[String: Any]] else {
            return RemotePlaylistPage(playlists: [], page: page, hasMore: false, sourceKey: "mg")
        }

        let playlists: [RemotePlaylist] = itemList.compactMap { item in
            let actionURL = (item["actionUrl"] as? String) ?? ""
            guard let pid = extractMiguPlaylistId(from: actionURL) else { return nil }
            let title = decodeHTMLEntities((item["title"] as? String) ?? "")
            guard !title.isEmpty else { return nil }
            let creator = decodeHTMLEntities((item["subTitle"] as? String) ?? "咪咕音乐")
            let img = upgradeToHTTPS((item["imageUrl"] as? String) ?? "")
            let playCountText = ((item["barList"] as? [[String: Any]])?.first?["title"] as? String) ?? ""

            return RemotePlaylist(
                remoteId: pid,
                sourceKey: "mg",
                title: title,
                creator: creator.isEmpty ? "咪咕音乐" : creator,
                descriptionText: "",
                coverURL: img.isEmpty ? nil : img,
                playCountText: playCountText
            )
        }

        let hasMore = (data["nextPageUrl"] as? String)?.isEmpty == false && !playlists.isEmpty
        return RemotePlaylistPage(playlists: playlists, page: page, hasMore: hasMore, sourceKey: "mg")
    }

    private func fetchMiguPlaylistDetail(playlist: RemotePlaylist, limit: Int) async -> RemotePlaylistDetail {
        let pageSize = 200
        var allTracks: [Track] = []
        var seenIds = Set<String>()

        for page in 1...50 {
            let remaining = limit - allTracks.count
            if remaining <= 0 { break }
            let reqSize = min(pageSize, remaining)

            var comps = URLComponents(string: "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/user/queryMusicListSongs.do")
            comps?.queryItems = [
                URLQueryItem(name: "musicListId", value: playlist.remoteId),
                URLQueryItem(name: "pageNo", value: String(page)),
                URLQueryItem(name: "pageSize", value: String(reqSize))
            ]
            guard let url = comps?.url else { break }
            var req = URLRequest(url: url)
            req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://music.migu.cn/", forHTTPHeaderField: "Referer")

            guard let json = await fetchJSONDictionary(req),
                  let list = json["list"] as? [[String: Any]],
                  !list.isEmpty else {
                break
            }

            var addedThisPage = 0
            for item in list {
                let songId = (item["songId"] as? String) ?? ""
                let contentId = (item["contentId"] as? String) ?? ""
                let copyrightId = (item["copyrightId"] as? String) ?? ""
                let primaryId = !songId.isEmpty ? songId : (!contentId.isEmpty ? contentId : copyrightId)
                guard !primaryId.isEmpty, seenIds.insert(primaryId).inserted else { continue }

                let title = decodeHTMLEntities((item["songName"] as? String) ?? "")
                guard !title.isEmpty else { continue }
                let artist = decodeHTMLEntities((item["singer"] as? String) ?? "未知艺人")
                let album = decodeHTMLEntities((item["album"] as? String) ?? "咪咕音乐")
                let rawImg = ((item["albumImgs"] as? [[String: Any]])?.first?["img"] as? String) ?? ""
                let coverURL = rawImg.isEmpty ? nil : upgradeToHTTPS(rawImg)

                var extra: [String: String] = ["id": primaryId]
                if !copyrightId.isEmpty { extra["copyrightId"] = copyrightId }
                if !contentId.isEmpty { extra["contentId"] = contentId }
                if let lrc = item["lrcUrl"] as? String, !lrc.isEmpty {
                    extra["lyricUrl"] = upgradeToHTTPS(lrc)
                }

                allTracks.append(
                    Track(
                        id: "remote:mg:\(primaryId)",
                        title: title,
                        artist: artist.isEmpty ? "未知艺人" : artist,
                        album: album.isEmpty ? "咪咕音乐" : album,
                        duration: 0,
                        sourceKind: .remotePlugin,
                        sourceKey: "mg",
                        remoteId: primaryId,
                        artworkURL: coverURL,
                        availableQualities: [],
                        extraMetadata: extra
                    )
                )
                addedThisPage += 1
            }

            let totalCount = (json["totalCount"] as? Int) ?? Int((json["totalCount"] as? String) ?? "") ?? 0
            if addedThisPage == 0 || list.count < reqSize || (totalCount > 0 && allTracks.count >= totalCount) {
                break
            }
        }

        var updated = playlist
        if updated.title.isEmpty || updated.coverURL == nil {
            if let infoURL = URL(string: "https://app.c.nf.migu.cn/MIGUM2.0/v1.0/user/queryMusicListDetail.do?musicListId=\(playlist.remoteId)") {
                var infoReq = URLRequest(url: infoURL)
                infoReq.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
                infoReq.setValue("https://music.migu.cn/", forHTTPHeaderField: "Referer")
                if let infoJSON = await fetchJSONDictionary(infoReq) {
                    let infoObj = (infoJSON["musicList"] as? [String: Any]) ?? infoJSON
                    if let mName = infoObj["musicListName"] as? String, !mName.isEmpty {
                        updated.title = decodeHTMLEntities(mName)
                    }
                    if let img = (infoObj["imgUrl"] as? String ?? infoObj["image"] as? String), !img.isEmpty {
                        updated.coverURL = upgradeToHTTPS(img)
                    }
                    if let creator = infoObj["userName"] as? String, !creator.isEmpty {
                        updated.creator = decodeHTMLEntities(creator)
                    }
                    if let summary = infoObj["summary"] as? String, !summary.isEmpty {
                        updated.descriptionText = decodeHTMLEntities(summary)
                    }
                }
            }
        }
        updated.trackCount = allTracks.count
        return RemotePlaylistDetail(playlist: updated, tracks: allTracks)
    }

    // MARK: - Utilities

    private func extractMiguPlaylistId(from actionURL: String) -> String? {
        guard let range = actionURL.range(of: #"id=(\d+)"#, options: .regularExpression) else { return nil }
        return String(actionURL[range].dropFirst(3))
    }

    private func stripHTMLTags(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
