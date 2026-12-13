import Foundation
import SonoraCore

public enum LrcParser {
    private static let lineTimePattern = try? NSRegularExpression(pattern: "\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?(?:-[0-9]+)?\\]")
    private static let wordTimePattern = try? NSRegularExpression(pattern: "<(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?>")
    private static let offsetPattern = try? NSRegularExpression(pattern: "\\[offset:\\s*([+-]?\\d+)\\s*\\]", options: .caseInsensitive)

    public static func parse(payload: LyricPayload) -> LyricDocument {
        parse(
            lrc: payload.lrc,
            tlyric: payload.tlyric,
            rlyric: payload.rlyric,
            sourceLabel: payload.sourceLabel
        )
    }

    public static func parse(
        lrc: String,
        tlyric: String? = nil,
        rlyric: String? = nil,
        sourceLabel: String = ""
    ) -> LyricDocument {
        let (mainLines, offsetMs) = parseSingleLrc(lrc)
        if mainLines.isEmpty {
            let plainLines = lrc
                .replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !isMetadataTag($0) }
                .enumerated()
                .map { idx, line in
                    LyricLine(id: "plain-\(idx)", startTime: TimeInterval(idx), text: line)
                }
            return LyricDocument(lines: plainLines, offsetMs: offsetMs, sourceLabel: sourceLabel, isSynced: false)
        }

        var merged = mainLines
        if let tlyric, !tlyric.isEmpty {
            let (transLines, _) = parseSingleLrc(tlyric)
            attachSecondary(transLines, into: &merged, isTranslation: true)
        }
        if let rlyric, !rlyric.isEmpty {
            let (romajiLines, _) = parseSingleLrc(rlyric)
            attachSecondary(romajiLines, into: &merged, isTranslation: false)
        }

        // Fill endTime on each line from next line startTime
        for idx in merged.indices {
            if merged[idx].endTime == nil && idx + 1 < merged.count {
                merged[idx].endTime = merged[idx + 1].startTime
            }
        }

        return LyricDocument(lines: merged, offsetMs: offsetMs, sourceLabel: sourceLabel, isSynced: true)
    }

    public static func decodeFileText(at url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if data.starts(with: [0xEF, 0xBB, 0xBF]),
           let s = String(data: data.dropFirst(3), encoding: .utf8) {
            return s
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gbEncoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gb = String(data: data, encoding: gbEncoding) {
            return gb
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Helpers

    private static func parseSingleLrc(_ raw: String) -> ([LyricLine], Int) {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")

        var offsetMs = 0
        var parsed: [LyricLine] = []

        for rawLine in rawLines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)

            if let offsetMatch = offsetPattern?.firstMatch(in: line, range: fullRange),
               offsetMatch.numberOfRanges >= 2 {
                let numStr = nsLine.substring(with: offsetMatch.range(at: 1))
                offsetMs = Int(numStr) ?? offsetMs
                continue
            }

            let matches = lineTimePattern?.matches(in: line, range: fullRange) ?? []
            guard let lastMatch = matches.last else { continue }

            let lastEnd = lastMatch.range.upperBound
            let rawTextPart = nsLine.substring(from: lastEnd).trimmingCharacters(in: .whitespaces)

            let timestamps = matches.compactMap { parseTimestampMatch($0, in: nsLine) }
            let words = parseWordTimestamps(in: rawTextPart)
            let cleanText = (wordTimePattern?
                .stringByReplacingMatches(in: rawTextPart, range: NSRange(location: 0, length: (rawTextPart as NSString).length), withTemplate: "")
                ?? rawTextPart)
                .trimmingCharacters(in: .whitespaces)

            if cleanText.isEmpty && timestamps.count > 1 {
                continue
            }

            for (idx, ts) in timestamps.enumerated() {
                let shiftedWords: [LyricWord]
                if idx == 0 && !words.isEmpty {
                    shiftedWords = words
                } else {
                    shiftedWords = []
                }
                parsed.append(
                    LyricLine(
                        id: "\(ts)-\(parsed.count)",
                        startTime: ts,
                        endTime: shiftedWords.last?.endTime,
                        text: cleanText,
                        words: shiftedWords
                    )
                )
            }
        }

        parsed.sort { $0.startTime < $1.startTime }
        // Remove trailing empty lines unless interspersed instrumental markers are desired
        return (parsed, offsetMs)
    }

    private static func parseWordTimestamps(in text: String) -> [LyricWord] {
        let ns = text as NSString
        let matches = wordTimePattern?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []
        guard !matches.isEmpty else { return [] }

        var words: [LyricWord] = []
        for (i, match) in matches.enumerated() {
            guard let start = parseTimestampMatch(match, in: ns) else { continue }
            let contentStart = match.range.upperBound
            let contentEnd = (i + 1 < matches.count) ? matches[i + 1].range.location : ns.length
            let wordText = ns.substring(with: NSRange(location: contentStart, length: max(0, contentEnd - contentStart)))
            let nextStart = (i + 1 < matches.count)
                ? (parseTimestampMatch(matches[i + 1], in: ns) ?? (start + 0.4))
                : (start + 0.5)
            if !wordText.isEmpty {
                words.append(LyricWord(startTime: start, endTime: max(start, nextStart), text: wordText))
            }
        }
        return words
    }

    private static func parseTimestampMatch(_ match: NSTextCheckingResult, in ns: NSString) -> TimeInterval? {
        guard match.numberOfRanges >= 3 else { return nil }
        guard let mins = Double(ns.substring(with: match.range(at: 1))),
              let secs = Double(ns.substring(with: match.range(at: 2))) else {
            return nil
        }
        var frac = 0.0
        if match.numberOfRanges >= 4 && match.range(at: 3).location != NSNotFound {
            let fracStr = ns.substring(with: match.range(at: 3))
            if let rawVal = Double(fracStr) {
                frac = fracStr.count == 3 ? (rawVal / 1000.0) : (rawVal / pow(10.0, Double(fracStr.count)))
            }
        }
        return mins * 60.0 + secs + frac
    }

    private static func attachSecondary(_ secondary: [LyricLine], into primary: inout [LyricLine], isTranslation: Bool) {
        let tolerance: TimeInterval = 0.08
        for sec in secondary {
            let clean = sec.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.isEmpty { continue }

            // Find nearest primary line within tolerance
            var bestIndex: Int?
            var bestDiff = Double.greatestFiniteMagnitude
            for idx in primary.indices {
                let diff = abs(primary[idx].startTime - sec.startTime)
                if diff <= tolerance && diff < bestDiff {
                    bestDiff = diff
                    bestIndex = idx
                }
            }

            if let idx = bestIndex {
                if isTranslation {
                    primary[idx].translation = clean
                } else {
                    primary[idx].romaji = clean
                }
            }
        }
    }

    private static func isMetadataTag(_ line: String) -> Bool {
        let lower = line.lowercased()
        let tags = ["[ti:", "[ar:", "[al:", "[by:", "[offset:", "[re:", "[ve:"]
        return tags.contains { lower.hasPrefix($0) }
    }
}
