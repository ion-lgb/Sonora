import Foundation
import SonoraCore

/// Resolves and synchronizes lyrics across embedded metadata, sidecar `.lrc` files, and remote plugin providers.
public final class LyricsCoordinator: @unchecked Sendable {
    public typealias RemoteLyricFetcher = @Sendable (Track) async -> LyricPayload?

    private let remoteFetcher: RemoteLyricFetcher?

    public init(remoteFetcher: RemoteLyricFetcher? = nil) {
        self.remoteFetcher = remoteFetcher
    }

    /// Loads lyrics in priority order:
    /// 1. Embedded track tags
    /// 2. Sidecar `.lrc` file beside audio/cue file
    /// 3. Active remote plugin lyric provider
    public func loadLyrics(for track: Track) async -> LyricDocument {
        // 1. Embedded metadata lyrics
        if let embedded = track.embeddedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines),
           !embedded.isEmpty {
            let doc = LrcParser.parse(lrc: embedded, sourceLabel: "内嵌歌词")
            if !doc.isEmpty {
                return doc
            }
        }

        // 2. Sidecar .lrc file
        if let sidecarPayload = findSidecarLrc(for: track) {
            let doc = LrcParser.parse(payload: sidecarPayload)
            if !doc.isEmpty {
                return doc
            }
        }

        // 3. Remote plugin lyric
        if let remoteFetcher, let payload = await remoteFetcher(track) {
            let doc = LrcParser.parse(payload: payload)
            if !doc.isEmpty {
                return doc
            }
        }

        return LyricDocument()
    }

    private func findSidecarLrc(for track: Track) -> LyricPayload? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let cuePath = track.cueFilePath {
            let cueURL = URL(fileURLWithPath: cuePath)
            let dir = cueURL.deletingLastPathComponent()
            candidates.append(dir.appendingPathComponent("\(track.title).lrc"))
            candidates.append(dir.appendingPathComponent("\(track.artist) - \(track.title).lrc"))
        }

        if let filePath = track.filePath {
            let fileURL = URL(fileURLWithPath: filePath)
            candidates.append(fileURL.deletingPathExtension().appendingPathExtension("lrc"))
            let dir = fileURL.deletingLastPathComponent()
            candidates.append(dir.appendingPathComponent("\(track.artist) - \(track.title).lrc"))
        }

        for url in candidates where fm.fileExists(atPath: url.path) {
            if let text = try? LrcParser.decodeFileText(at: url), !text.isEmpty {
                return LyricPayload(lrc: text, sourceLabel: "本地 LRC")
            }
        }
        return nil
    }
}
