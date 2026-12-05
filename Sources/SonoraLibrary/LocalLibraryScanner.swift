import Foundation
import SonoraCore
import SonoraData

public struct ScanProgress: Sendable {
    public var folderPath: String
    public var scannedCount: Int
    public var totalCount: Int
    public var currentFileName: String

    public init(folderPath: String, scannedCount: Int, totalCount: Int, currentFileName: String) {
        self.folderPath = folderPath
        self.scannedCount = scannedCount
        self.totalCount = totalCount
        self.currentFileName = currentFileName
    }
}

public actor LocalLibraryScanner {
    public static let supportedAudioExtensions: Set<String> = Set(CueSheetParser.audioExtensions)
    private static let folderCoverCandidates = [
        "cover.jpg", "cover.jpeg", "cover.png",
        "folder.jpg", "folder.jpeg", "folder.png",
        "front.jpg", "front.png", "album.jpg"
    ]

    private let store: SQLiteStore
    private let artworkCache: ArtworkCache

    public init(store: SQLiteStore, artworkCache: ArtworkCache) {
        self.store = store
        self.artworkCache = artworkCache
    }

    /// Incrementally scans a folder, parsing CUE sheets and standalone audio files, updating SQLiteStore.
    @discardableResult
    public func scanFolder(
        url folderURL: URL,
        bookmarkData: Data? = nil,
        onProgress: (@Sendable (ScanProgress) -> Void)? = nil
    ) async throws -> [Track] {
        let fm = FileManager.default
        let standardizedRoot = folderURL.standardizedFileURL

        guard let enumerator = fm.enumerator(
            at: standardizedRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        var cueFiles: [URL] = []
        var audioFiles: [URL] = []

        while let item = enumerator.nextObject() as? URL {
            let ext = item.pathExtension.lowercased()
            if ext == "cue" {
                cueFiles.append(item)
            } else if Self.supportedAudioExtensions.contains(ext) {
                audioFiles.append(item)
            }
        }

        let existingTracks = try await store.fetchAllTracks(sourceKinds: [.local, .cue])
        let existingById = Dictionary(uniqueKeysWithValues: existingTracks.map { ($0.id, $0) })

        let totalWork = cueFiles.count + audioFiles.count
        var processed = 0
        var claimedAudioPaths = Set<String>()
        var discoveredTracks: [Track] = []
        var folderCoverCache: [String: String] = [:]

        // 1. Parse CUE sheets first so backing album images aren't duplicated
        for cueURL in cueFiles {
            processed += 1
            onProgress?(ScanProgress(
                folderPath: standardizedRoot.path,
                scannedCount: processed,
                totalCount: max(totalWork, 1),
                currentFileName: cueURL.lastPathComponent
            ))

            guard let parsed = try? CueSheetParser.parse(cueFileURL: cueURL),
                  let audioPath = parsed.audioFilePath,
                  !parsed.entries.isEmpty else {
                continue
            }

            let backingURL = URL(fileURLWithPath: audioPath)
            guard let probed = try? await MetadataExtractor.probe(fileURL: backingURL, artworkCache: artworkCache) else {
                continue
            }

            claimedAudioPaths.insert(backingURL.standardizedFileURL.path)
            let coverPath = probed.artworkPath ?? Self.resolveFolderCover(
                for: cueURL.deletingLastPathComponent(),
                cache: &folderCoverCache
            )

            for entry in parsed.entries {
                let end = entry.endTime ?? (probed.duration > entry.startTime ? probed.duration : entry.startTime)
                let trackDuration = max(0, end - entry.startTime)
                let trackId = "cue:\(cueURL.standardizedFileURL.path)#\(entry.trackNumber)"
                let existing = existingById[trackId]

                let track = Track(
                    id: trackId,
                    title: entry.title,
                    artist: entry.performer,
                    album: parsed.albumTitle,
                    albumArtist: parsed.albumPerformer,
                    genre: parsed.genre.isEmpty ? probed.genre : parsed.genre,
                    year: parsed.year ?? probed.year,
                    trackNumber: entry.trackNumber,
                    discNumber: probed.discNumber,
                    duration: trackDuration,
                    sourceKind: .cue,
                    sourceKey: "local",
                    filePath: backingURL.standardizedFileURL.path,
                    cueFilePath: cueURL.standardizedFileURL.path,
                    cueStartTime: entry.startTime,
                    cueEndTime: end,
                    fileModifiedAt: probed.fileModifiedAt,
                    fileSize: probed.fileSize,
                    artworkPath: coverPath,
                    embeddedLyrics: probed.embeddedLyrics,
                    codec: probed.codec,
                    sampleRate: probed.sampleRate,
                    bitDepth: probed.bitDepth,
                    bitrateKbps: probed.bitrateKbps,
                    availableQualities: MetadataExtractor.makeTrack(from: probed).availableQualities,
                    dateAdded: existing?.dateAdded ?? Date(),
                    isFavorite: existing?.isFavorite ?? false
                )
                discoveredTracks.append(track)
            }
        }

        // 2. Scan standalone audio files not claimed by a parsed CUE sheet
        for audioURL in audioFiles {
            processed += 1
            let stdPath = audioURL.standardizedFileURL.path
            onProgress?(ScanProgress(
                folderPath: standardizedRoot.path,
                scannedCount: processed,
                totalCount: max(totalWork, 1),
                currentFileName: audioURL.lastPathComponent
            ))

            if claimedAudioPaths.contains(stdPath) {
                continue
            }

            let trackId = "local:\(stdPath)"
            let attrs = try? fm.attributesOfItem(atPath: stdPath)
            let modDate = attrs?[.modificationDate] as? Date
            let fileSize = (attrs?[.size] as? NSNumber)?.int64Value

            // Incremental check: skip re-probing unmodified files
            if let existing = existingById[trackId],
               let exMod = existing.fileModifiedAt,
               let curMod = modDate,
               abs(exMod.timeIntervalSince(curMod)) < 1.0,
               existing.fileSize == fileSize {
                discoveredTracks.append(existing)
                continue
            }

            if let probed = try? await MetadataExtractor.probe(fileURL: audioURL.standardizedFileURL, artworkCache: artworkCache) {
                let folderCover = Self.resolveFolderCover(
                    for: audioURL.deletingLastPathComponent(),
                    cache: &folderCoverCache
                )
                var track = MetadataExtractor.makeTrack(from: probed, folderCoverPath: folderCover)
                if let existing = existingById[track.id] {
                    track.dateAdded = existing.dateAdded
                    track.isFavorite = existing.isFavorite
                }
                discoveredTracks.append(track)
            }
        }

        // 3. Remove tracks in this folder that no longer exist on disk
        let prefix = standardizedRoot.path.hasSuffix("/") ? standardizedRoot.path : standardizedRoot.path + "/"
        let discoveredIds = Set(discoveredTracks.map(\.id))
        let staleIds = existingTracks.compactMap { track -> String? in
            let pathMatches = (track.filePath?.hasPrefix(prefix) == true) || (track.cueFilePath?.hasPrefix(prefix) == true)
            if pathMatches && !discoveredIds.contains(track.id) {
                return track.id
            }
            return nil
        }

        if !staleIds.isEmpty {
            try await store.deleteTracks(withIds: staleIds)
        }
        if !discoveredTracks.isEmpty {
            try await store.upsertTracks(discoveredTracks)
        }

        let existingFolder = try await store.fetchWatchedFolders().first(where: { $0.path == standardizedRoot.path })
        let updatedFolder = WatchedFolder(
            id: existingFolder?.id ?? UUID().uuidString,
            path: standardizedRoot.path,
            bookmarkData: bookmarkData ?? existingFolder?.bookmarkData,
            lastScannedAt: Date(),
            trackCount: discoveredTracks.count
        )
        try await store.saveWatchedFolder(updatedFolder)

        return discoveredTracks
    }

    private static func resolveFolderCover(for dirURL: URL, cache: inout [String: String]) -> String? {
        let key = dirURL.path
        if let cached = cache[key] {
            return cached
        }
        let fm = FileManager.default
        for name in Self.folderCoverCandidates {
            let candidate = dirURL.appendingPathComponent(name)
            if fm.fileExists(atPath: candidate.path) {
                cache[key] = candidate.path
                return candidate.path
            }
            let capitalized = dirURL.appendingPathComponent(name.capitalized)
            if fm.fileExists(atPath: capitalized.path) {
                cache[key] = capitalized.path
                return capitalized.path
            }
        }
        return nil
    }
}
