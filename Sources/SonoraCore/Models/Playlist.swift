import Foundation

public struct Playlist: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var descriptionText: String
    public var artworkPath: String?
    public var isSystem: Bool
    public var createdAt: Date
    public var updatedAt: Date
    public var trackCount: Int

    public init(
        id: String = UUID().uuidString,
        name: String,
        descriptionText: String = "",
        artworkPath: String? = nil,
        isSystem: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        trackCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.descriptionText = descriptionText
        self.artworkPath = artworkPath
        self.isSystem = isSystem
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.trackCount = trackCount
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
    case appleMusicNative = "apple_music_native"
    case obsidianStudio = "obsidian_studio"
    case porcelainDaylight = "porcelain_daylight"
    case dynamicAlbumAura = "dynamic_album_aura"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appleMusicNative: return "Apple Music 原生"
        case .obsidianStudio: return "Obsidian 黑曜石录音室"
        case .porcelainDaylight: return "Porcelain 瓷白日光"
        case .dynamicAlbumAura: return "专辑流光氛围"
        }
    }

    public var subtitle: String {
        switch self {
        case .appleMusicNative: return "经典玫瑰红与原生毛玻璃，跟随系统明暗"
        case .obsidianStudio: return "深炭黑专业混音台质感与高对比度仪表"
        case .porcelainDaylight: return "温暖通透纸感浅色界面"
        case .dynamicAlbumAura: return "根据当前专辑封面实时渲染主题光影"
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
