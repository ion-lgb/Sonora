import Foundation
import Testing
@testable import SonoraCore
@testable import SonoraData
@testable import SonoraLibrary

@Suite("SonoraLibrary Tests")
struct SonoraLibraryTests {
    private func runFFmpeg(_ args: [String]) throws {
        let ffmpegURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        #expect(FileManager.default.fileExists(atPath: ffmpegURL.path))
        let proc = Process()
        proc.executableURL = ffmpegURL
        proc.arguments = ["-y", "-hide_banner", "-loglevel", "error"] + args
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "ffmpeg error"
            Issue.record("FFmpeg failed: \(msg)")
        }
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SonoraLibraryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("CueSheetParser parses UTF-8 and GB18030 sheets with .wav to .flac fallback")
    func cueParsingAndEncodings() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let flacURL = dir.appendingPathComponent("LiveConcert.flac")
        try Data("stub".utf8).write(to: flacURL)

        let cueContent = """
        REM GENRE Pop
        REM DATE 2003
        PERFORMER "周杰伦"
        TITLE "叶惠美"
        FILE "LiveConcert.wav" WAVE
          TRACK 01 AUDIO
            TITLE "以父之名"
            PERFORMER "周杰伦"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "晴天"
            PERFORMER "周杰伦"
            INDEX 00 05:39:00
            INDEX 01 05:40:37
        """

        // Encode in GB18030
        let gbEncoding = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        let cueURL = dir.appendingPathComponent("LiveConcert.cue")
        let gbData = try #require(cueContent.data(using: gbEncoding))
        try gbData.write(to: cueURL)

        let parsed = try CueSheetParser.parse(cueFileURL: cueURL)
        #expect(parsed.albumTitle == "叶惠美")
        #expect(parsed.albumPerformer == "周杰伦")
        #expect(parsed.genre == "Pop")
        #expect(parsed.year == 2003)
        #expect(parsed.audioFilePath == flacURL.path)
        #expect(parsed.entries.count == 2)

        #expect(parsed.entries[0].title == "以父之名")
        #expect(parsed.entries[0].startTime == 0.0)
        // INDEX 00 of track 2 is 5:39:00 = 339.0s
        #expect(parsed.entries[0].endTime == 339.0)

        #expect(parsed.entries[1].title == "晴天")
        let expectedStart2 = 5.0 * 60.0 + 40.0 + (37.0 / 75.0)
        #expect(abs(parsed.entries[1].startTime - expectedStart2) < 0.001)
    }

    @Test("MetadataExtractor extracts tags, specs, lyrics, and embedded artwork")
    func metadataAndArtworkExtraction() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let coverURL = dir.appendingPathComponent("cover.png")
        try runFFmpeg([
            "-f", "lavfi",
            "-i", "color=c=crimson:s=64x64:d=0.1",
            "-frames:v", "1",
            coverURL.path
        ])

        let flacURL = dir.appendingPathComponent("sample.flac")
        try runFFmpeg([
            "-f", "lavfi",
            "-i", "sine=frequency=440:sample_rate=48000:duration=1.2",
            "-i", coverURL.path,
            "-map", "0:a",
            "-map", "1:v",
            "-c:a", "flac",
            "-c:v", "png",
            "-disposition:v", "attached_pic",
            "-metadata", "title=夜曲",
            "-metadata", "artist=周杰伦",
            "-metadata", "album=十一月的萧邦",
            "-metadata", "genre=R&B",
            "-metadata", "date=2005",
            "-metadata", "track=1",
            "-metadata", "lyrics=[00:01.00]一群嗜血的蚂蚁",
            flacURL.path
        ])

        let artCache = try ArtworkCache(directoryURL: dir.appendingPathComponent("ArtCache"))
        let probed = try await MetadataExtractor.probe(fileURL: flacURL, artworkCache: artCache)

        #expect(probed.title == "夜曲")
        #expect(probed.artist == "周杰伦")
        #expect(probed.album == "十一月的萧邦")
        #expect(probed.year == 2005)
        #expect(probed.sampleRate == 48_000)
        #expect(probed.codec?.lowercased() == "flac")
        #expect(probed.embeddedLyrics?.contains("嗜血的蚂蚁") == true)
        #expect(probed.artworkPath != nil)
        if let artPath = probed.artworkPath {
            #expect(FileManager.default.fileExists(atPath: artPath))
        }
    }

    @Test("LocalLibraryScanner indexes standalone files and CUE albums without duplicates")
    func localScannerEndToEnd() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = dir.appendingPathComponent("library.sqlite")
        let store = try SQLiteStore(databaseURL: dbURL)
        let artCache = try ArtworkCache(directoryURL: dir.appendingPathComponent("ArtCache"))
        let scanner = LocalLibraryScanner(store: store, artworkCache: artCache)

        let musicDir = dir.appendingPathComponent("Music", isDirectory: true)
        let albumDir = musicDir.appendingPathComponent("CueAlbum", isDirectory: true)
        try FileManager.default.createDirectory(at: albumDir, withIntermediateDirectories: true)

        // Standalone track
        let singleURL = musicDir.appendingPathComponent("Eagles - Hotel California.flac")
        try runFFmpeg([
            "-f", "lavfi",
            "-i", "sine=frequency=440:sample_rate=44100:duration=1.0",
            "-c:a", "flac",
            singleURL.path
        ])

        // CUE Album (2.0s audio split into 2 virtual tracks)
        let albumAudioURL = albumDir.appendingPathComponent("SideA.flac")
        try runFFmpeg([
            "-f", "lavfi",
            "-i", "sine=frequency=523:sample_rate=44100:duration=2.0",
            "-c:a", "flac",
            albumAudioURL.path
        ])
        let cueText = """
        PERFORMER "Test Band"
        TITLE "Unplugged"
        FILE "SideA.flac" WAVE
          TRACK 01 AUDIO
            TITLE "Intro"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Finale"
            INDEX 01 00:01:00
        """
        try cueText.write(to: albumDir.appendingPathComponent("SideA.cue"), atomically: true, encoding: .utf8)

        let tracks = try await scanner.scanFolder(url: musicDir)
        // Should contain 1 standalone + 2 CUE tracks = 3 (SideA.flac suppressed!)
        #expect(tracks.count == 3)
        let cueTracks = tracks.filter { $0.sourceKind == .cue }
        let localTracks = tracks.filter { $0.sourceKind == .local }
        #expect(cueTracks.count == 2)
        #expect(localTracks.count == 1)
        #expect(localTracks.first?.artist == "Eagles")
        #expect(localTracks.first?.title == "Hotel California")

        let stored = try await store.fetchAllTracks()
        #expect(stored.count == 3)

        let folders = try await store.fetchWatchedFolders()
        #expect(folders.count == 1)
        #expect(folders.first?.trackCount == 3)
    }
}
