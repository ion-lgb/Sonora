import Foundation
import Testing
@testable import SonoraCore
@testable import SonoraLyrics

@Suite("SonoraLyrics Tests")
struct SonoraLyricsTests {
    @Test("LrcParser handles multi-timestamps, offset, word-sync, and translation merge")
    func parseLrcComprehensive() {
        let mainLrc = """
        [ti:晴天]
        [offset:500]
        [00:01.00][00:20.00]故事的小黄花
        [00:05.50]<00:05.50>从<00:06.00>出生<00:06.60>那年<00:07.20>就飘着
        """

        let transLrc = """
        [00:01.03]The little yellow flower in the story
        [00:05.52]Floating since the year I was born
        [00:20.00]The little yellow flower in the story
        """

        let doc = LrcParser.parse(lrc: mainLrc, tlyric: transLrc, sourceLabel: "Test")
        #expect(doc.isSynced == true)
        #expect(doc.offsetMs == 500)
        #expect(doc.lines.count == 3)

        #expect(doc.lines[0].startTime == 1.0)
        #expect(doc.lines[0].text == "故事的小黄花")
        #expect(doc.lines[0].translation == "The little yellow flower in the story")

        #expect(doc.lines[1].text == "从出生那年就飘着")
        #expect(doc.lines[1].words.count == 4)
        #expect(doc.lines[1].words[1].text == "出生")
        #expect(doc.lines[1].translation == "Floating since the year I was born")

        #expect(doc.lines[2].startTime == 20.0)
        #expect(doc.lines[2].translation == "The little yellow flower in the story")

        // With offset +500ms, at playback t=1.6s (adjusted = 1.1s), line 0 is active
        #expect(doc.activeLineIndex(at: 1.3) == nil)
        #expect(doc.activeLineIndex(at: 1.6) == 0)
        #expect(doc.activeLineIndex(at: 6.2) == 1)
        #expect(doc.activeLineIndex(at: 21.0) == 2)
    }

    @Test("LyricsCoordinator respects embedded -> sidecar -> remote priority")
    func coordinatorPriority() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SonoraLyricsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let audioURL = dir.appendingPathComponent("song.flac")
        let sidecarURL = dir.appendingPathComponent("song.lrc")
        try Data().write(to: audioURL)
        try "[00:01.00]Sidecar Line".write(to: sidecarURL, atomically: true, encoding: .utf8)

        let coordinator = LyricsCoordinator { _ in
            LyricPayload(lrc: "[00:01.00]Remote Line", sourceLabel: "Remote")
        }

        // 1. Embedded wins over sidecar & remote
        let withEmbedded = Track(title: "Song", filePath: audioURL.path, embeddedLyrics: "[00:01.00]Embedded Line")
        let doc1 = await coordinator.loadLyrics(for: withEmbedded)
        #expect(doc1.lines.first?.text == "Embedded Line")

        // 2. Sidecar wins over remote when no embedded lyrics
        let withSidecar = Track(title: "Song", filePath: audioURL.path)
        let doc2 = await coordinator.loadLyrics(for: withSidecar)
        #expect(doc2.lines.first?.text == "Sidecar Line")

        // 3. Remote used when neither embedded nor sidecar exists
        let remoteTrack = Track(title: "RemoteSong", sourceKind: .remotePlugin, sourceKey: "demo")
        let doc3 = await coordinator.loadLyrics(for: remoteTrack)
        #expect(doc3.lines.first?.text == "Remote Line")
    }
}
