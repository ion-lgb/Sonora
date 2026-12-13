import Foundation

public enum PluginKind: String, Codable, Sendable, Hashable {
    case lxCustomSource = "lx_custom_source"
    case sonoraCatalog = "sonora_catalog"
}

public struct PluginMetadata: Codable, Sendable, Hashable {
    public var name: String
    public var description: String
    public var version: String
    public var author: String
    public var homepage: String
    public var sourceKey: String?

    public init(
        name: String = "未命名插件",
        description: String = "",
        version: String = "1.0.0",
        author: String = "",
        homepage: String = "",
        sourceKey: String? = nil
    ) {
        self.name = name
        self.description = description
        self.version = version
        self.author = author
        self.homepage = homepage
        self.sourceKey = sourceKey
    }
}

public struct SourcePlatformCapability: Codable, Sendable, Hashable, Identifiable {
    public var id: String { sourceKey }
    public var sourceKey: String
    public var displayName: String
    public var type: String
    public var actions: [String]
    public var qualities: [AudioQuality]

    public init(
        sourceKey: String,
        displayName: String,
        type: String = "music",
        actions: [String] = ["musicUrl"],
        qualities: [AudioQuality] = []
    ) {
        self.sourceKey = sourceKey
        self.displayName = displayName
        self.type = type
        self.actions = actions
        self.qualities = qualities
    }
}

public struct InstalledPluginRecord: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var kind: PluginKind
    public var metadata: PluginMetadata
    public var filePath: String
    public var isEnabled: Bool
    public var isPrimaryStreamSource: Bool
    public var capabilities: [SourcePlatformCapability]
    public var installedAt: Date
    public var lastError: String?

    public init(
        id: String = UUID().uuidString,
        kind: PluginKind,
        metadata: PluginMetadata,
        filePath: String,
        isEnabled: Bool = true,
        isPrimaryStreamSource: Bool = false,
        capabilities: [SourcePlatformCapability] = [],
        installedAt: Date = Date(),
        lastError: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.metadata = metadata
        self.filePath = filePath
        self.isEnabled = isEnabled
        self.isPrimaryStreamSource = isPrimaryStreamSource
        self.capabilities = capabilities
        self.installedAt = installedAt
        self.lastError = lastError
    }
}

public struct PluginUpdateAlert: Identifiable, Codable, Sendable, Hashable {
    public var id: String { pluginId }
    public var pluginId: String
    public var log: String
    public var updateURL: String?
    public var receivedAt: Date

    public init(
        pluginId: String,
        log: String,
        updateURL: String? = nil,
        receivedAt: Date = Date()
    ) {
        self.pluginId = pluginId
        self.log = log
        self.updateURL = updateURL
        self.receivedAt = receivedAt
    }
}

public enum PluginRemoteUpdateOutcome: Sendable {
    case updatedInPlace(InstalledPluginRecord)
    case webPageRequired(URL)
}

public struct PluginDiagnosticLog: Identifiable, Codable, Sendable, Hashable {
    public enum Level: String, Codable, Sendable {
        case info
        case warning
        case error
    }

    public var id: String
    public var pluginId: String
    public var timestamp: Date
    public var level: Level
    public var message: String

    public init(
        id: String = UUID().uuidString,
        pluginId: String,
        timestamp: Date = Date(),
        level: Level,
        message: String
    ) {
        self.id = id
        self.pluginId = pluginId
        self.timestamp = timestamp
        self.level = level
        self.message = message
    }
}

public struct CatalogCapabilities: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let search = CatalogCapabilities(rawValue: 1 << 0)
    public static let playlists = CatalogCapabilities(rawValue: 1 << 1)
    public static let lyrics = CatalogCapabilities(rawValue: 1 << 2)
    public static let artwork = CatalogCapabilities(rawValue: 1 << 3)
}

public struct SearchResultPage: Sendable, Codable, Hashable {
    public var tracks: [Track]
    public var page: Int
    public var totalCount: Int
    public var hasMore: Bool
    public var sourceName: String

    public init(
        tracks: [Track],
        page: Int,
        totalCount: Int,
        hasMore: Bool,
        sourceName: String
    ) {
        self.tracks = tracks
        self.page = page
        self.totalCount = totalCount
        self.hasMore = hasMore
        self.sourceName = sourceName
    }
}

public struct PlaylistDetail: Sendable, Codable, Hashable {
    public var id: String
    public var name: String
    public var descriptionText: String
    public var artworkURL: String?
    public var tracks: [Track]
    public var sourceName: String

    public init(
        id: String,
        name: String,
        descriptionText: String = "",
        artworkURL: String? = nil,
        tracks: [Track],
        sourceName: String
    ) {
        self.id = id
        self.name = name
        self.descriptionText = descriptionText
        self.artworkURL = artworkURL
        self.tracks = tracks
        self.sourceName = sourceName
    }
}

public enum PluginError: LocalizedError, Sendable {
    case invalidScript(String)
    case initializationTimeout(String)
    case unsupportedSource(String)
    case unsupportedQuality(requested: AudioQuality, available: [AudioQuality])
    case scriptExecutionFailed(String)
    case invalidStreamURL(String)
    case noActiveStreamSource
    case remoteUpdateFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidScript(let reason):
            return "插件脚本无效：\(reason)"
        case .initializationTimeout(let name):
            return "插件初始化超时：\(name)"
        case .unsupportedSource(let key):
            return "当前激活的音源插件不支持平台：\(key)"
        case .unsupportedQuality(let requested, let available):
            let availText = available.map(\.shortBadge).joined(separator: ", ")
            return "该音源不支持音质 \(requested.displayName)（可用：\(availText.isEmpty ? "无" : availText)）"
        case .scriptExecutionFailed(let reason):
            return "插件执行失败：\(reason)"
        case .invalidStreamURL(let url):
            return "插件返回了无效音频地址：\(url)"
        case .noActiveStreamSource:
            return "未启用任何可用于解析在线歌曲的音源插件，请在插件中心导入并启用 LX 自定义源脚本。"
        case .remoteUpdateFailed(let reason):
            return "远程更新音源失败：\(reason)"
        }
    }
}
