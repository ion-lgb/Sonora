import Foundation

public enum TrackSourceKind: String, Codable, Sendable, Hashable {
    case local
    case cue
    case remotePlugin
}

public struct Track: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String
    public var albumArtist: String
    public var genre: String
    public var year: Int?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var duration: TimeInterval
    public var sourceKind: TrackSourceKind
    public var sourceKey: String
    public var remoteId: String?
    public var filePath: String?
    public var cueFilePath: String?
    public var cueStartTime: TimeInterval?
    public var cueEndTime: TimeInterval?
    public var fileModifiedAt: Date?
    public var fileSize: Int64?
    public var artworkPath: String?
    public var artworkURL: String?
    public var embeddedLyrics: String?
    public var codec: String?
    public var sampleRate: Int?
    public var bitDepth: Int?
    public var bitrateKbps: Int?
    public var availableQualities: [AudioQuality]
    public var dateAdded: Date
    public var isFavorite: Bool
    public var extraMetadata: [String: String]

    public init(
        id: String = UUID().uuidString,
        title: String,
        artist: String = "未知艺人",
        album: String = "未知专辑",
        albumArtist: String = "",
        genre: String = "",
        year: Int? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        duration: TimeInterval = 0,
        sourceKind: TrackSourceKind = .local,
        sourceKey: String = "local",
        remoteId: String? = nil,
        filePath: String? = nil,
        cueFilePath: String? = nil,
        cueStartTime: TimeInterval? = nil,
        cueEndTime: TimeInterval? = nil,
        fileModifiedAt: Date? = nil,
        fileSize: Int64? = nil,
        artworkPath: String? = nil,
        artworkURL: String? = nil,
        embeddedLyrics: String? = nil,
        codec: String? = nil,
        sampleRate: Int? = nil,
        bitDepth: Int? = nil,
        bitrateKbps: Int? = nil,
        availableQualities: [AudioQuality] = [],
        dateAdded: Date = Date(),
        isFavorite: Bool = false,
        extraMetadata: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist.isEmpty ? artist : albumArtist
        self.genre = genre
        self.year = year
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.duration = duration
        self.sourceKind = sourceKind
        self.sourceKey = sourceKey
        self.remoteId = remoteId
        self.filePath = filePath
        self.cueFilePath = cueFilePath
        self.cueStartTime = cueStartTime
        self.cueEndTime = cueEndTime
        self.fileModifiedAt = fileModifiedAt
        self.fileSize = fileSize
        self.artworkPath = artworkPath
        self.artworkURL = artworkURL
        self.embeddedLyrics = embeddedLyrics
        self.codec = codec
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.bitrateKbps = bitrateKbps
        self.availableQualities = availableQualities
        self.dateAdded = dateAdded
        self.isFavorite = isFavorite
        self.extraMetadata = extraMetadata
    }

    public var isRemote: Bool {
        sourceKind == .remotePlugin
    }

    public var formatInfo: AudioFormatInfo {
        let lowerCodec = (codec ?? "").lowercased()
        let isDSD = lowerCodec.contains("dsd") || lowerCodec == "dsf" || lowerCodec == "dff"
        let isLossless = isDSD || ["flac", "alac", "wav", "pcm_s16le", "pcm_s24le", "pcm_s32le", "pcm_f32le", "aiff", "ape", "wv", "wavpack"].contains(where: { lowerCodec.contains($0) })
        let sr = sampleRate ?? 0
        let bd = bitDepth ?? 0
        let isHiRes = (bd >= 24) || (sr > 48_000) || isDSD
        return AudioFormatInfo(
            codec: codec ?? "",
            sampleRate: sr,
            bitDepth: bd,
            bitrateKbps: bitrateKbps ?? 0,
            channels: 2,
            isLossless: isLossless,
            isHiRes: isHiRes,
            isDSD: isDSD
        )
    }

    public var primaryQualityBadge: String {
        if isRemote {
            if let highest = availableQualities.max() {
                return highest.shortBadge
            }
            return sourceKey.uppercased()
        }
        return formatInfo.formattedBadge
    }

    public var displayDuration: String {
        Self.formatTime(duration)
    }

    public static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let totalSeconds = Int(seconds.rounded(.down))
        let hours = totalSeconds / 3600
        let mins = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}
