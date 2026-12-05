import Foundation

/// Live or probed telemetry describing the decoded audio stream format.
public struct AudioFormatInfo: Codable, Sendable, Hashable {
    public var codec: String
    public var sampleRate: Int
    public var bitDepth: Int
    public var bitrateKbps: Int
    public var channels: Int
    public var isLossless: Bool
    public var isHiRes: Bool
    public var isDSD: Bool

    public init(
        codec: String = "",
        sampleRate: Int = 0,
        bitDepth: Int = 0,
        bitrateKbps: Int = 0,
        channels: Int = 2,
        isLossless: Bool = false,
        isHiRes: Bool = false,
        isDSD: Bool = false
    ) {
        self.codec = codec
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.bitrateKbps = bitrateKbps
        self.channels = channels
        self.isLossless = isLossless
        self.isHiRes = isHiRes
        self.isDSD = isDSD
    }

    public var formattedSampleRate: String {
        guard sampleRate > 0 else { return "" }
        let khz = Double(sampleRate) / 1000.0
        if khz.truncatingRemainder(dividingBy: 1.0) == 0 {
            return "\(Int(khz)) kHz"
        }
        return String(format: "%.1f kHz", khz)
    }

    /// Apple Music inspired concise badge label for the LCD Now Playing capsule.
    public var formattedBadge: String {
        if isDSD {
            if sampleRate >= 5_644_800 { return "DSD128" }
            if sampleRate >= 2_822_400 { return "DSD64" }
            return "DSD"
        }
        if isHiRes || bitDepth >= 24 || sampleRate > 48_000 {
            return "Hi-Res Lossless"
        }
        if isLossless {
            return "Lossless"
        }
        if bitrateKbps >= 256 {
            return "HQ \(bitrateKbps)k"
        }
        if bitrateKbps > 0 {
            return "\(codec.uppercased()) \(bitrateKbps)k"
        }
        return codec.isEmpty ? "Audio" : codec.uppercased()
    }

    /// Detailed telemetry string shown inside the quality popover.
    public var detailedLabel: String {
        var parts: [String] = []
        if !codec.isEmpty {
            parts.append(codec.uppercased())
        }
        if sampleRate > 0 {
            if bitDepth > 0 {
                parts.append("\(bitDepth)-bit/\(formattedSampleRate)")
            } else {
                parts.append(formattedSampleRate)
            }
        }
        if bitrateKbps > 0 && !isLossless && !isDSD {
            parts.append("\(bitrateKbps) kbps")
        }
        return parts.joined(separator: " · ")
    }
}

/// Concrete playable stream descriptor returned by an AudioStreamResolver.
public struct ResolvedAudioStream: Sendable, Hashable {
    public var url: URL
    public var headers: [String: String]
    public var quality: AudioQuality
    public var formatHint: String?
    public var rangeStart: TimeInterval?
    public var rangeEnd: TimeInterval?
    public var sourcePluginId: String?

    public init(
        url: URL,
        headers: [String: String] = [:],
        quality: AudioQuality,
        formatHint: String? = nil,
        rangeStart: TimeInterval? = nil,
        rangeEnd: TimeInterval? = nil,
        sourcePluginId: String? = nil
    ) {
        self.url = url
        self.headers = headers
        self.quality = quality
        self.formatHint = formatHint
        self.rangeStart = rangeStart
        self.rangeEnd = rangeEnd
        self.sourcePluginId = sourcePluginId
    }
}
