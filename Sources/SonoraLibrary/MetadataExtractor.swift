import Foundation
import SonoraAudioBridge
import SonoraCore
import SonoraData

public struct ProbedAudioFile: Sendable {
    public var filePath: String
    public var title: String
    public var artist: String
    public var album: String
    public var albumArtist: String
    public var genre: String
    public var year: Int?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var duration: TimeInterval
    public var embeddedLyrics: String?
    public var artworkPath: String?
    public var codec: String?
    public var sampleRate: Int?
    public var bitDepth: Int?
    public var bitrateKbps: Int?
    public var fileModifiedAt: Date?
    public var fileSize: Int64?
}

public enum MetadataExtractor {
    public static func probe(fileURL: URL, artworkCache: ArtworkCache?) async throws -> ProbedAudioFile {
        var meta = sonora_metadata_t()
        var errBuf = [CChar](repeating: 0, count: 512)

        let ret = fileURL.path.withCString { pathPtr in
            sonora_probe_metadata(pathPtr, &meta, &errBuf, errBuf.count)
        }
        defer { sonora_metadata_free(&meta) }

        if ret < 0 {
            let msgBytes = errBuf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
            let msg = String(decoding: msgBytes, as: UTF8.self)
            throw NSError(domain: "SonoraMetadata", code: Int(ret), userInfo: [NSLocalizedDescriptionKey: msg])
        }

        let rawTitle = cString(meta.title)
        let rawArtist = cString(meta.artist)
        let rawAlbum = cString(meta.album)
        let rawAlbumArtist = cString(meta.album_artist)
        let rawGenre = cString(meta.genre)
        let rawDate = cString(meta.date)
        let rawLyrics = cString(meta.lyrics)
        let rawCodec = cString(meta.codec_name)

        let fallback = parseFilenameFallback(fileURL: fileURL)
        let title = (rawTitle?.isEmpty == false ? rawTitle! : fallback.title)
        let artist = (rawArtist?.isEmpty == false ? rawArtist! : fallback.artist)
        let album = (rawAlbum?.isEmpty == false ? rawAlbum! : fileURL.deletingLastPathComponent().lastPathComponent)
        let albumArtist = (rawAlbumArtist?.isEmpty == false ? rawAlbumArtist! : artist)

        var artworkPath: String?
        if let ptr = meta.artwork_data, meta.artwork_size > 0 {
            let artData = Data(bytes: ptr, count: meta.artwork_size)
            if let artworkCache {
                artworkPath = try? await artworkCache.store(data: artData)
            }
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let modDate = attrs?[.modificationDate] as? Date
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value

        let year = rawDate.flatMap { Int($0.prefix(4)) }
        let trackNo = meta.track_number > 0 ? Int(meta.track_number) : nil
        let discNo = meta.disc_number > 0 ? Int(meta.disc_number) : nil

        return ProbedAudioFile(
            filePath: fileURL.path,
            title: title,
            artist: artist,
            album: album,
            albumArtist: albumArtist,
            genre: rawGenre ?? "",
            year: year,
            trackNumber: trackNo,
            discNumber: discNo,
            duration: max(0, meta.duration_seconds),
            embeddedLyrics: rawLyrics,
            artworkPath: artworkPath,
            codec: rawCodec,
            sampleRate: meta.sample_rate > 0 ? Int(meta.sample_rate) : nil,
            bitDepth: meta.bit_depth > 0 ? Int(meta.bit_depth) : nil,
            bitrateKbps: meta.bitrate_kbps > 0 ? Int(meta.bitrate_kbps) : nil,
            fileModifiedAt: modDate,
            fileSize: fileSize
        )
    }

    public static func makeTrack(from probed: ProbedAudioFile, folderCoverPath: String? = nil) -> Track {
        let lowerCodec = (probed.codec ?? "").lowercased()
        let isDSD = lowerCodec.contains("dsd")
        let isLossless = isDSD || ["flac", "alac", "wav", "pcm", "aiff", "ape", "wv", "wavpack"].contains { lowerCodec.contains($0) }
        let isHiRes = isDSD || (probed.bitDepth ?? 0) >= 24 || (probed.sampleRate ?? 0) > 48_000

        let qualities: [AudioQuality]
        if isDSD {
            qualities = [.dsd, .original]
        } else if isHiRes && isLossless {
            qualities = [.hiRes24Bit, .original]
        } else if isLossless {
            qualities = [.losslessFlac, .original]
        } else if (probed.bitrateKbps ?? 0) >= 256 {
            qualities = [.high320]
        } else {
            qualities = [.standard128]
        }

        return Track(
            id: "local:\(probed.filePath)",
            title: probed.title,
            artist: probed.artist,
            album: probed.album,
            albumArtist: probed.albumArtist,
            genre: probed.genre,
            year: probed.year,
            trackNumber: probed.trackNumber,
            discNumber: probed.discNumber,
            duration: probed.duration,
            sourceKind: .local,
            sourceKey: "local",
            filePath: probed.filePath,
            fileModifiedAt: probed.fileModifiedAt,
            fileSize: probed.fileSize,
            artworkPath: probed.artworkPath ?? folderCoverPath,
            embeddedLyrics: probed.embeddedLyrics,
            codec: probed.codec,
            sampleRate: probed.sampleRate,
            bitDepth: probed.bitDepth,
            bitrateKbps: probed.bitrateKbps,
            availableQualities: qualities
        )
    }

    private static func cString(_ ptr: UnsafeMutablePointer<CChar>?) -> String? {
        guard let ptr else { return nil }
        let s = String(cString: ptr).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    private static func parseFilenameFallback(fileURL: URL) -> (artist: String, title: String) {
        var stem = fileURL.deletingPathExtension().lastPathComponent
        // Strip leading track numbers like "01. " or "01 - "
        if let regex = try? NSRegularExpression(pattern: "^\\d{1,3}[\\.\\s_-]+") {
            let range = NSRange(stem.startIndex..<stem.endIndex, in: stem)
            stem = regex.stringByReplacingMatches(in: stem, range: range, withTemplate: "")
        }
        let parts = stem.components(separatedBy: " - ")
        if parts.count >= 2 {
            let artist = parts[0].trimmingCharacters(in: .whitespaces)
            let title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
            if !artist.isEmpty && !title.isEmpty {
                return (artist, title)
            }
        }
        return ("未知艺人", stem.isEmpty ? fileURL.lastPathComponent : stem)
    }
}
