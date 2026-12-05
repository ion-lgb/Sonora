import Foundation

public enum EqualizerPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case flat = "平坦 (Flat)"
    case vocal = "人声增强 (Vocal)"
    case bassBoost = "深沉低音 (Bass Boost)"
    case acoustic = "原声木吉他 (Acoustic)"
    case electronic = "电子舞曲 (Electronic)"
    case classical = "古典交响 (Classical)"
    case lateNight = "深夜柔和 (Late Night)"
    case custom = "自定义 (Custom)"

    public var id: String { rawValue }

    public var gains: [Float] {
        switch self {
        case .flat:
            return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .vocal:
            return [-2, -1.5, -0.5, 1.5, 3.5, 4.0, 3.5, 2.0, 1.0, 0]
        case .bassBoost:
            return [6.0, 5.0, 3.5, 2.0, 0.5, 0, 0, 0.5, 1.0, 1.5]
        case .acoustic:
            return [3.0, 2.5, 1.5, 0.5, 1.5, 2.0, 2.5, 3.0, 2.5, 1.5]
        case .electronic:
            return [4.5, 4.0, 2.0, 0, -1.5, 1.0, 2.0, 3.5, 4.5, 4.5]
        case .classical:
            return [3.0, 2.0, 1.0, 0.5, -0.5, -0.5, 0.5, 2.0, 3.0, 3.5]
        case .lateNight:
            return [3.5, 2.5, 1.5, 0.5, 0, -1.0, -1.0, 0.5, 1.5, 2.0]
        case .custom:
            return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        }
    }
}

public struct EqualizerState: Codable, Sendable, Equatable {
    public static let bandFrequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let bandLabels: [String] = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    public static let minGain: Float = -12.0
    public static let maxGain: Float = 12.0

    public var isEnabled: Bool
    public var preampDb: Float
    public var bandGains: [Float]
    public var preset: EqualizerPreset

    public init(
        isEnabled: Bool = false,
        preampDb: Float = 0.0,
        bandGains: [Float] = Array(repeating: 0.0, count: 10),
        preset: EqualizerPreset = .flat
    ) {
        self.isEnabled = isEnabled
        self.preampDb = min(max(preampDb, -12), 12)
        if bandGains.count == 10 {
            self.bandGains = bandGains.map { min(max($0, Self.minGain), Self.maxGain) }
        } else {
            self.bandGains = Array(repeating: 0.0, count: 10)
        }
        self.preset = preset
    }

    public mutating func applyPreset(_ preset: EqualizerPreset) {
        self.preset = preset
        if preset != .custom {
            self.bandGains = preset.gains
        }
    }

    public mutating func setGain(_ gain: Float, at bandIndex: Int) {
        guard bandIndex >= 0, bandIndex < bandGains.count else { return }
        bandGains[bandIndex] = min(max(gain, Self.minGain), Self.maxGain)
        preset = .custom
    }
}
