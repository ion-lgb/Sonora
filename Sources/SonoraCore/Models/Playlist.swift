import Foundation

public struct Playlist: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var descriptionText: String
    public var artworkPath: String?
    public var artworkURL: String?
    public var isSystem: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var trackCount: Int
    public var remoteSourceKey: String?
    public var remotePlaylistId: String?
    public var remoteShareURL: String?
    public var autoSync: Bool
    public var lastSyncedAt: Date?

    public var isRemoteSynced: Bool {
        if let src = remoteSourceKey, !src.isEmpty,
           let rid = remotePlaylistId, !rid.isEmpty {
            return true
        }
        return false
    }

    public init(
        id: String = UUID().uuidString,
        name: String,
        descriptionText: String = "",
        artworkPath: String? = nil,
        artworkURL: String? = nil,
        isSystem: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        trackCount: Int = 0,
        remoteSourceKey: String? = nil,
        remotePlaylistId: String? = nil,
        remoteShareURL: String? = nil,
        autoSync: Bool = false,
        lastSyncedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.descriptionText = descriptionText
        self.artworkPath = artworkPath
        self.artworkURL = artworkURL
        self.isSystem = isSystem
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.trackCount = trackCount
        self.remoteSourceKey = remoteSourceKey
        self.remotePlaylistId = remotePlaylistId
        self.remoteShareURL = remoteShareURL
        self.autoSync = autoSync
        self.lastSyncedAt = lastSyncedAt
    }
}

public struct WatchedFolder: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var path: String
    public var bookmarkData: Data?
    public var lastScannedAt: Date?
    public var trackCount: Int

    public init(
        id: String = UUID().uuidString,
        path: String,
        bookmarkData: Data? = nil,
        lastScannedAt: Date? = nil,
        trackCount: Int = 0
    ) {
        self.id = id
        self.path = path
        self.bookmarkData = bookmarkData
        self.lastScannedAt = lastScannedAt
        self.trackCount = trackCount
    }
}

public enum RepeatMode: String, Codable, Sendable, CaseIterable {
    case off
    case all
    case one

    public var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    public var systemImage: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

public enum PlaybackState: String, Codable, Sendable {
    case stopped
    case loading
    case playing
    case paused
    case error
}

public enum SonoraThemeID: String, Codable, Sendable, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    public var subtitle: String {
        switch self {
        case .system: return "自动适配 macOS 深浅外观"
        case .light: return "始终使用浅色外观"
        case .dark: return "始终使用深色外观"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? "system"
        switch raw {
        case "light", "porcelain_daylight":
            self = .light
        case "dark", "obsidian_studio", "dynamic_album_aura":
            self = .dark
        default:
            self = .system
        }
    }
}

public struct QualityPreference: Codable, Sendable, Hashable {
    public var preferredQuality: AudioQuality
    public var allowAutomaticFallback: Bool

    public init(
        preferredQuality: AudioQuality = .losslessFlac,
        allowAutomaticFallback: Bool = true
    ) {
        self.preferredQuality = preferredQuality
        self.allowAutomaticFallback = allowAutomaticFallback
    }
}

public struct PlayHistoryEntry: Identifiable, Codable, Sendable {
    public var id: String
    public var trackId: String
    public var playedAt: Date
    public var track: Track?

    public init(
        id: String = UUID().uuidString,
        trackId: String,
        playedAt: Date = Date(),
        track: Track? = nil
    ) {
        self.id = id
        self.trackId = trackId
        self.playedAt = playedAt
        self.track = track
    }
}

// MARK: - Remote Online Platform Playlists (歌单广场)

public struct PlaylistTagOption: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var value: String

    public init(id: String, name: String, value: String) {
        self.id = id
        self.name = name
        self.value = value
    }
}

public struct RemotePlaylist: Identifiable, Hashable, Sendable {
    public var id: String
    public var remoteId: String
    public var sourceKey: String
    public var title: String
    public var creator: String
    public var descriptionText: String
    public var coverURL: String?
    public var playCountText: String
    public var trackCount: Int?

    public init(
        id: String? = nil,
        remoteId: String,
        sourceKey: String,
        title: String,
        creator: String = "",
        descriptionText: String = "",
        coverURL: String? = nil,
        playCountText: String = "",
        trackCount: Int? = nil
    ) {
        self.id = id ?? "rpl:\(sourceKey):\(remoteId)"
        self.remoteId = remoteId
        self.sourceKey = sourceKey
        self.title = title
        self.creator = creator
        self.descriptionText = descriptionText
        self.coverURL = coverURL
        self.playCountText = playCountText
        self.trackCount = trackCount
    }

    public static func formatPlayCount(_ count: Int64) -> String {
        if count <= 0 { return "" }
        if count >= 100_000_000 {
            return String(format: "%.1f亿", Double(count) / 100_000_000.0)
        }
        if count >= 10_000 {
            return String(format: "%.1f万", Double(count) / 10_000.0)
        }
        return "\(count)"
    }
}

public struct RemotePlaylistPage: Sendable {
    public var playlists: [RemotePlaylist]
    public var page: Int
    public var hasMore: Bool
    public var sourceKey: String

    public init(playlists: [RemotePlaylist], page: Int, hasMore: Bool, sourceKey: String) {
        self.playlists = playlists
        self.page = page
        self.hasMore = hasMore
        self.sourceKey = sourceKey
    }
}

public struct RemotePlaylistDetail: Sendable {
    public var playlist: RemotePlaylist
    public var tracks: [Track]

    public init(playlist: RemotePlaylist, tracks: [Track]) {
        self.playlist = playlist
        self.tracks = tracks
    }
}
