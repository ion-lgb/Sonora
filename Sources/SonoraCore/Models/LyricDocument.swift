import Foundation

public struct LyricWord: Identifiable, Hashable, Codable, Sendable {
    public var id: String { "\(startTime)-\(text)" }
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    public var text: String

    public init(startTime: TimeInterval, endTime: TimeInterval, text: String) {
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
    }
}

public struct LyricLine: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var startTime: TimeInterval
    public var endTime: TimeInterval?
    public var text: String
    public var translation: String?
    public var romaji: String?
    public var words: [LyricWord]

    public init(
        id: String = UUID().uuidString,
        startTime: TimeInterval,
        endTime: TimeInterval? = nil,
        text: String,
        translation: String? = nil,
        romaji: String? = nil,
        words: [LyricWord] = []
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
        self.translation = translation
        self.romaji = romaji
        self.words = words
    }
}

public struct LyricPayload: Codable, Sendable, Hashable {
    public var lrc: String
    public var tlyric: String?
    public var rlyric: String?
    public var sourceLabel: String

    public init(
        lrc: String,
        tlyric: String? = nil,
        rlyric: String? = nil,
        sourceLabel: String = ""
    ) {
        self.lrc = lrc
        self.tlyric = tlyric
        self.rlyric = rlyric
        self.sourceLabel = sourceLabel
    }
}

public struct LyricDocument: Codable, Sendable, Hashable {
    public var lines: [LyricLine]
    public var offsetMs: Int
    public var sourceLabel: String
    public var isSynced: Bool

    public init(
        lines: [LyricLine] = [],
        offsetMs: Int = 0,
        sourceLabel: String = "",
        isSynced: Bool = true
    ) {
        self.lines = lines
        self.offsetMs = offsetMs
        self.sourceLabel = sourceLabel
        self.isSynced = isSynced
    }

    public var isEmpty: Bool {
        lines.isEmpty
    }

    /// Binary search for the active lyric line index at a given playback timestamp.
    public func activeLineIndex(at time: TimeInterval) -> Int? {
        guard isSynced, !lines.isEmpty else { return nil }
        let adjusted = time - (Double(offsetMs) / 1000.0)
        if adjusted < lines[0].startTime {
            return nil
        }

        var low = 0
        var high = lines.count - 1
        var result = 0

        while low <= high {
            let mid = low + (high - low) / 2
            if lines[mid].startTime <= adjusted {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }

    /// Computes normalized 0...1 progress within the currently active line.
    public func lineProgress(at time: TimeInterval, lineIndex: Int) -> Double {
        guard isSynced, lineIndex >= 0, lineIndex < lines.count else { return 0 }
        let adjusted = time - (Double(offsetMs) / 1000.0)
        let line = lines[lineIndex]
        let nextStart: TimeInterval
        if let endTime = line.endTime, endTime > line.startTime {
            nextStart = endTime
        } else if lineIndex + 1 < lines.count {
            nextStart = lines[lineIndex + 1].startTime
        } else {
            nextStart = line.startTime + 4.0
        }
        let span = max(0.2, nextStart - line.startTime)
        return min(1.0, max(0.0, (adjusted - line.startTime) / span))
    }
}
