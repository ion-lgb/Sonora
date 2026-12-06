import Foundation

/// Represents supported playback and source quality tiers, including all LX Music v2 quality identifiers.
public enum AudioQuality: String, Codable, Sendable, CaseIterable, Hashable, Comparable {
    case low32 = "32k"
    case low64 = "64k"
    case standard128 = "128k"
    case medium256 = "256k"
    case high320 = "320k"
    case losslessFlac = "flac"
    case hiRes24Bit = "flac24bit"
    case hiRes = "hires"
    case atmos = "atmos"
    case atmosPlus = "atmos_plus"
    case master = "master"
    case dsd = "dsd"
    case original = "original"

    public var rank: Int {
        switch self {
        case .low32: return 1
        case .low64: return 2
        case .standard128: return 3
        case .medium256: return 4
        case .high320: return 5
        case .losslessFlac: return 6
        case .hiRes24Bit: return 7
        case .hiRes: return 8
        case .atmos: return 9
        case .atmosPlus: return 10
        case .master: return 11
        case .dsd: return 12
        case .original: return 13
        }
    }

    public static func < (lhs: AudioQuality, rhs: AudioQuality) -> Bool {
        lhs.rank < rhs.rank
    }

    /// Exact quality key string sent to LX Music custom source scripts.
    public var lxKey: String {
        switch self {
        case .original:
            return "flac24bit"
        default:
            return rawValue
        }
    }

    public init?(lxKey: String) {
        let normalized = lxKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "32k", "32":
            self = .low32
        case "64k", "64":
            self = .low64
        case "128k", "128", "sq", "standard":
            self = .standard128
        case "256k", "256":
            self = .medium256
        case "320k", "320", "hq", "high":
            self = .high320
        case "flac", "lossless":
            self = .losslessFlac
        case "flac24bit", "flac_24bit", "24bit":
            self = .hiRes24Bit
        case "hires", "hi-res", "hi_res":
            self = .hiRes
        case "atmos", "dolby":
            self = .atmos
        case "atmos_plus", "atmos2", "atmos+":
            self = .atmosPlus
        case "master", "jymaster":
            self = .master
        case "dsd", "dsf", "dff":
            self = .dsd
        case "original", "raw":
            self = .original
        default:
            return nil
        }
    }

    /// Apple Music style concise badge label.
    public var shortBadge: String {
        switch self {
        case .low32: return "32k"
        case .low64: return "64k"
        case .standard128: return "SQ 128k"
        case .medium256: return "256k"
        case .high320: return "HQ 320k"
        case .losslessFlac: return "Lossless"
        case .hiRes24Bit: return "Hi-Res 24bit"
        case .hiRes: return "Hi-Res"
        case .atmos: return "Dolby Atmos"
        case .atmosPlus: return "Atmos+"
        case .master: return "Master"
        case .dsd: return "DSD"
        case .original: return "Original"
        }
    }

    /// Localized user-facing name for quality menus.
    public var displayName: String {
        switch self {
        case .low32: return "流畅音质 (32k)"
        case .low64: return "省流音质 (64k)"
        case .standard128: return "标准音质 (128k)"
        case .medium256: return "高品音质 (256k)"
        case .high320: return "极高音质 (320k)"
        case .losslessFlac: return "无损音质 (FLAC)"
        case .hiRes24Bit: return "Hi-Res 24bit (FLAC)"
        case .hiRes: return "Hi-Res 高解析"
        case .atmos: return "杜比全景声 (Atmos)"
        case .atmosPlus: return "臻品全景声 (Atmos+)"
        case .master: return "超清母带 (Master)"
        case .dsd: return "DSD 母带"
        case .original: return "原始无损"
        }
    }

    public var detailDescription: String {
        switch self {
        case .low32, .low64: return "极省流量低码率音频"
        case .standard128: return "节省流量 · MP3/AAC 128 kbps"
        case .medium256: return "均衡高品 · AAC/MP3 256 kbps"
        case .high320: return "高解析有损 · 320 kbps"
        case .losslessFlac: return "CD 级无损 · 16-bit / 44.1 kHz"
        case .hiRes24Bit: return "高解析无损 · 24-bit / 96 kHz+"
        case .hiRes: return "高解析度无损音频流"
        case .atmos: return "沉浸空间音频 / 全景声"
        case .atmosPlus: return "增强版臻品空间全景声"
        case .master: return "录音室母带级高解析音频"
        case .dsd: return "1-bit Direct Stream Digital"
        case .original: return "本地原生母带直出"
        }
    }

    public var isLossless: Bool {
        switch self {
        case .losslessFlac, .hiRes24Bit, .hiRes, .atmos, .atmosPlus, .master, .dsd, .original:
            return true
        case .low32, .low64, .standard128, .medium256, .high320:
            return false
        }
    }

    public var isHiRes: Bool {
        switch self {
        case .hiRes24Bit, .hiRes, .atmos, .atmosPlus, .master, .dsd:
            return true
        default:
            return false
        }
    }

    /// Standard selectable online tiers for global preference pickers.
    public static let selectableOnlineTiers: [AudioQuality] = [
        .master, .atmosPlus, .atmos, .hiRes, .hiRes24Bit, .losslessFlac, .high320, .standard128
    ]

    /// Computes the ordered list of qualities to attempt when resolving a remote audio stream.
    public static func fallbackSequence(
        from preferred: AudioQuality,
        available: [AudioQuality],
        allowFallback: Bool
    ) -> [AudioQuality] {
        var deduped: [AudioQuality] = []
        var seen = Set<AudioQuality>()
        for q in available where seen.insert(q).inserted {
            deduped.append(q)
        }

        if deduped.isEmpty {
            if allowFallback {
                let standardPool: [AudioQuality] = [.master, .hiRes, .hiRes24Bit, .losslessFlac, .high320, .standard128]
                let lower = standardPool.filter { $0.rank < preferred.rank }.sorted(by: >)
                let higher = standardPool.filter { $0.rank > preferred.rank }.sorted(by: <)
                return [preferred] + lower + higher
            }
            return [preferred]
        }

        if !allowFallback {
            return deduped.contains(preferred) ? [preferred] : []
        }

        var ordered: [AudioQuality] = []
        if deduped.contains(preferred) {
            ordered.append(preferred)
        }
        let lower = deduped.filter { $0.rank < preferred.rank }.sorted(by: >)
        ordered.append(contentsOf: lower)
        // Only fall back upward if neither preferred nor any lower tier exists in `available`
        if ordered.isEmpty {
            let higher = deduped.filter { $0.rank > preferred.rank }.sorted(by: <)
            ordered.append(contentsOf: higher)
        }
        return ordered
    }
}
