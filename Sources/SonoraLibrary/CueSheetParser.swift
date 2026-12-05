import Foundation
import SonoraCore

public struct ParsedCueSheet: Sendable, Hashable {
    public struct CueTrackEntry: Sendable, Hashable {
        public var trackNumber: Int
        public var title: String
        public var performer: String
        public var startTime: TimeInterval
        public var endTime: TimeInterval?
    }

    public var cueFilePath: String
    public var albumTitle: String
    public var albumPerformer: String
    public var genre: String
    public var year: Int?
    public var audioFilePath: String?
    public var entries: [CueTrackEntry]
}

public enum CueSheetParser {
    public static let audioExtensions: [String] = [
        "flac", "ape", "wv", "wav", "aiff", "aif", "m4a", "alac", "mp3", "ogg", "opus", "dsf", "dff", "aac"
    ]

    /// Decodes raw CUE bytes using UTF-8 BOM, strict UTF-8, GB18030, Shift-JIS, or ISO-Latin-1.
    public static func decodeText(from data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            if let str = String(data: data.dropFirst(3), encoding: .utf8) {
                return str
            }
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
        if let sjis = String(data: data, encoding: .shiftJIS) {
            return sjis
        }
        return String(decoding: data, as: UTF8.self)
    }

    public static func parse(cueFileURL: URL) throws -> ParsedCueSheet {
        let data = try Data(contentsOf: cueFileURL)
        let content = decodeText(from: data)
        return parse(content: content, cueFileURL: cueFileURL)
    }

    public static func parse(content: String, cueFileURL: URL) -> ParsedCueSheet {
        let lines = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var albumTitle = cueFileURL.deletingPathExtension().lastPathComponent
        var albumPerformer = ""
        var genre = ""
        var year: Int?
        var referencedFileName: String?

        struct RawTrack {
            var number: Int
            var title: String?
            var performer: String?
            var index01: TimeInterval?
            var index00: TimeInterval?
        }

        var rawTracks: [RawTrack] = []
        var currentTrackIdx: Int?

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            let upper = line.uppercased()
            if upper.hasPrefix("REM ") {
                let rest = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                let restUpper = rest.uppercased()
                if restUpper.hasPrefix("GENRE ") {
                    genre = unquote(String(rest.dropFirst(6)))
                } else if restUpper.hasPrefix("DATE ") {
                    let dateStr = unquote(String(rest.dropFirst(5)))
                    if let parsedYear = Int(dateStr.prefix(4)) {
                        year = parsedYear
                    }
                }
                continue
            }

            if upper.hasPrefix("FILE ") {
                if let extracted = extractFileName(from: line) {
                    if referencedFileName == nil {
                        referencedFileName = extracted
                    }
                }
                continue
            }

            if upper.hasPrefix("TRACK ") {
                let parts = line.split(whereSeparator: { $0.isWhitespace })
                if parts.count >= 2, let num = Int(parts[1]) {
                    rawTracks.append(RawTrack(number: num))
                    currentTrackIdx = rawTracks.count - 1
                }
                continue
            }

            if upper.hasPrefix("TITLE ") {
                let val = unquote(String(line.dropFirst(6)))
                if let idx = currentTrackIdx {
                    rawTracks[idx].title = val
                } else {
                    albumTitle = val
                }
                continue
            }

            if upper.hasPrefix("PERFORMER ") {
                let val = unquote(String(line.dropFirst(10)))
                if let idx = currentTrackIdx {
                    rawTracks[idx].performer = val
                } else {
                    albumPerformer = val
                }
                continue
            }

            if upper.hasPrefix("INDEX ") {
                guard let idx = currentTrackIdx else { continue }
                let parts = line.split(whereSeparator: { $0.isWhitespace })
                if parts.count >= 3, let time = parseCueTimestamp(String(parts[2])) {
                    if parts[1] == "01" {
                        rawTracks[idx].index01 = time
                    } else if parts[1] == "00" {
                        rawTracks[idx].index00 = time
                    }
                }
            }
        }

        var entries: [ParsedCueSheet.CueTrackEntry] = []
        for (i, rt) in rawTracks.enumerated() {
            guard let start = rt.index01 ?? rt.index00 else { continue }
            var end: TimeInterval?
            if i + 1 < rawTracks.count {
                let nextTrack = rawTracks[i + 1]
                end = nextTrack.index00 ?? nextTrack.index01
            }
            entries.append(
                ParsedCueSheet.CueTrackEntry(
                    trackNumber: rt.number,
                    title: rt.title?.isEmpty == false ? rt.title! : "Track \(rt.number)",
                    performer: rt.performer?.isEmpty == false ? rt.performer! : (albumPerformer.isEmpty ? "未知艺人" : albumPerformer),
                    startTime: start,
                    endTime: end
                )
            )
        }

        let resolvedAudioPath = resolveAudioFilePath(
            referencedFileName: referencedFileName,
            relativeTo: cueFileURL
        )

        return ParsedCueSheet(
            cueFilePath: cueFileURL.path,
            albumTitle: albumTitle,
            albumPerformer: albumPerformer.isEmpty ? "未知艺人" : albumPerformer,
            genre: genre,
            year: year,
            audioFilePath: resolvedAudioPath,
            entries: entries
        )
    }

    /// Converts MM:SS:FF (75 frames per second) into TimeInterval seconds.
    public static func parseCueTimestamp(_ str: String) -> TimeInterval? {
        let parts = str.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        guard parts.count == 3,
              let mins = Double(parts[0]),
              let secs = Double(parts[1]),
              let frames = Double(parts[2]) else {
            return nil
        }
        return mins * 60.0 + secs + (frames / 75.0)
    }

    private static func unquote(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("\"") && s.hasSuffix("\"") && s.count >= 2 {
            s = String(s.dropFirst().dropLast())
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractFileName(from line: String) -> String? {
        if let firstQuote = line.firstIndex(of: "\""),
           let lastQuote = line.lastIndex(of: "\""),
           firstQuote < lastQuote {
            return String(line[line.index(after: firstQuote)..<lastQuote])
        }
        let parts = line.split(whereSeparator: { $0.isWhitespace })
        if parts.count >= 2 {
            return String(parts[1])
        }
        return nil
    }

    private static func resolveAudioFilePath(referencedFileName: String?, relativeTo cueURL: URL) -> String? {
        let dir = cueURL.deletingLastPathComponent()
        let fm = FileManager.default

        if let referencedFileName {
            let normalizedName = referencedFileName.replacingOccurrences(of: "\\", with: "/")
            let baseName = URL(fileURLWithPath: normalizedName).lastPathComponent
            let directCandidate = dir.appendingPathComponent(baseName)
            if fm.fileExists(atPath: directCandidate.path) {
                return directCandidate.path
            }

            // Common CUE mismatch: CUE says "Album.wav" while disk has "Album.flac" or "Album.ape"
            let stem = URL(fileURLWithPath: baseName).deletingPathExtension().lastPathComponent
            for ext in audioExtensions {
                let alt = dir.appendingPathComponent("\(stem).\(ext)")
                if fm.fileExists(atPath: alt.path) {
                    return alt.path
                }
                let upperAlt = dir.appendingPathComponent("\(stem).\(ext.uppercased())")
                if fm.fileExists(atPath: upperAlt.path) {
                    return upperAlt.path
                }
            }
        }

        // Final fallback: match cue file stem (e.g. Album.cue -> Album.flac / Album.ape)
        let cueStem = cueURL.deletingPathExtension().lastPathComponent
        for ext in audioExtensions {
            let alt = dir.appendingPathComponent("\(cueStem).\(ext)")
            if fm.fileExists(atPath: alt.path) {
                return alt.path
            }
        }
        return nil
    }
}
