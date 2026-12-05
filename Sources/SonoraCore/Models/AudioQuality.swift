import Foundation

/// Represents supported playback and source quality tiers, including LX Music v2 quality identifiers.
public enum AudioQuality: String, Codable, Sendable, CaseIterable, Hashable, Comparable {
    case standard128 = "128k"
    case high320 = "320k"
    case losslessFlac = "flac"
    case hiRes24Bit = "flac24bit"
    case dsd = "dsd"
    case original = "original"

    public var rank: Int {
        switch self {
        case .standard128: return 1
        case .high320: return 2
        case .losslessFlac: return 3
        case .hiRes24Bit: return 4
        case .dsd: return 5
        case .original: return 6
        }
    }

    public static func < (lhs: AudioQuality, rhs: AudioQuality) -> Bool {
        lhs.rank < rhs.rank
    }

    public var lxKey: String {
        switch self {
        case .standard128: return "128k"
        case .high320: return "320k"
        case .losslessFlac: return "flac"
        case .hiRes24Bit: return "flac24bit"
        case .dsd: return "dsd"
        case .original: return "flac24bit"
        }
    }

    public init?(lxKey: String) {
        let normalized = lxKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "128k", "128", "sq", "standard":
            self = .standard128
        case "320k", "320", "hq", "high":
            self = .high320
        case "flac", "lossless":
            self = .losslessFlac
        case "flac24bit", "flac_24bit", "hires", "hi-res", "24bit", "master":
            self = .hiRes24Bit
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
        case .standard128: return "SQ 128k"
        case .high320: return "HQ 320k"
        case .losslessFlac: return "Lossless"
        case .hiRes24Bit: return "Hi-Res Lossless"
        case .dsd: return "DSD"
        case .original: return "Original"
        }
    }

    /// Localized user-facing name for quality menus.
    public var displayName: String {
        switch self {
        case .standard128: return "标准音质 (128k)"
        case .high320: return "极高音质 (320k)"
        case .losslessFlac: return "无损音质 (FLAC)"
        case .hiRes24Bit: return "Hi-Res 无损 (24bit)"
        case .dsd: return "DSD 母带"
        case .original: return "原始无损"
        }
    }

    public var detailDescription: String {
        switch self {
        case .standard128: return "节省流量 · MP3/AAC 128 kbps"
        case .high320: return "高解析有损 · 320 kbps"
        case .losslessFlac: return "CD 级无损 · 16-bit / 44.1 kHz"
        case .hiRes24Bit: return "高解析无损 · 24-bit / 96 kHz+"
        case .dsd: return "1-bit Direct Stream Digital"
        case .original: return "本地原生母带直出"
        }
    }

    public var isLossless: Bool {
        switch self {
        case .losslessFlac, .hiRes24Bit, .dsd, .original:
            return true
        case .standard128, .high320:
            return false
        }
    }

    public var isHiRes: Bool {
        self == .hiRes24Bit || self == .dsd
    }

    /// Computes the ordered list of qualities to attempt when resolving a remote audio stream.
    public static func fallbackSequence(
        from preferred: AudioQuality,
        available: [AudioQuality],
        allowFallback: Bool
    ) -> [AudioQuality] {
        let deduped = Array(NSOrderedSet(array: available)) as? [AudioQuality] ?? available
        if deduped.isEmpty {
            if allowFallback {
                let standardPool: [AudioQuality] = [.hiRes24Bit, .losslessFlac, .high320, .standard128]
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
        let higher = deduped.filter { $0.rank > preferred.rank }.sorted(by: <)
        ordered.append(contentsOf: lower)
        ordered.append(contentsOf: higher)
        return ordered
    }
}
