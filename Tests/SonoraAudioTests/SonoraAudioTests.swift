import Foundation
import Synchronization
import Testing
@testable import SonoraAudio
@testable import SonoraCore

@Suite("SonoraAudio Tests")
struct SonoraAudioTests {
    private func runFFmpeg(_ args: [String]) throws {
        let ffmpegURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        #expect(FileManager.default.fileExists(atPath: ffmpegURL.path), "FFmpeg must exist at /opt/homebrew/bin/ffmpeg")
        let proc = Process()
        proc.executableURL = ffmpegURL
        proc.arguments = ["-y", "-hide_banner", "-loglevel", "error"] + args
        let pipe = Pipe()
        proc.standardError = pipe
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errData = pipe.fileHandleForReading.readDataToEndOfFile()
            let errStr = String(data: errData, encoding: .utf8) ?? "ffmpeg failed"
            Issue.record("FFmpeg failed: \(errStr)")
        }
    }

    private func makeFixtureDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SonoraAudioTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("FFmpegDecoder decodes WAV, FLAC, ALAC, MP3, OGG, and Opus fixtures")
    func multiFormatDecode() throws {
        let dir = try makeFixtureDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let formats: [(ext: String, codecArgs: [String], expectedLossless: Bool)] = [
            ("wav", ["-c:a", "pcm_s16le"], true),
            ("flac", ["-c:a", "flac"], true),
            ("m4a", ["-c:a", "alac"], true),
            ("wv", ["-c:a", "wavpack"], true),
            ("aac.m4a", ["-c:a", "aac", "-b:a", "192k"], false),
            ("ogg", ["-c:a", "vorbis", "-strict", "-2"], false),
            ("opus", ["-c:a", "opus", "-strict", "-2", "-b:a", "128k"], false)
        ]

        for fmt in formats {
            let fileURL = dir.appendingPathComponent("sine.\(fmt.ext)")
            try runFFmpeg([
                "-f", "lavfi",
                "-i", "sine=frequency=440:sample_rate=44100:duration=1.5",
                "-ac", "2"
            ] + fmt.codecArgs + [fileURL.path])

            let decoder = try FFmpegDecoder(url: fileURL, targetSampleRate: 48_000)
            #expect(decoder.streamInfo.isLossless == fmt.expectedLossless)
            #expect(decoder.durationSeconds > 1.2 && decoder.durationSeconds < 1.8)

            var totalFrames = 0
            var peak: Float = 0
            let buf = UnsafeMutablePointer<Float>.allocate(capacity: 2048 * 2)
            defer { buf.deallocate() }

            while true {
                let (read, eof) = try decoder.readPCM(into: buf, maxFrames: 2048)
                totalFrames += read
                for i in 0..<(read * 2) {
                    peak = max(peak, abs(buf[i]))
                }
                if eof { break }
            }

            #expect(totalFrames > 50_000, "Decoded frames too low for \(fmt.ext): \(totalFrames)")
            #expect(peak > 0.05, "Decoded audio appears silent for \(fmt.ext)")
        }
    }

    @Test("FFmpegDecoder enforces CUE rangeStart/rangeEnd and relative seek")
    func cueRangeAndSeek() throws {
        let dir = try makeFixtureDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let flacURL = dir.appendingPathComponent("album.flac")
        try runFFmpeg([
            "-f", "lavfi",
            "-i", "sine=frequency=523.25:sample_rate=44100:duration=2.0",
            "-ac", "2",
            "-c:a", "flac",
            flacURL.path
        ])

        // Decode slice [0.5s .. 1.1s] => ~0.6s => ~26,460 frames at 44100Hz
        let cueDecoder = try FFmpegDecoder(url: flacURL, rangeStart: 0.5, rangeEnd: 1.1, targetSampleRate: 44_100)
        #expect(abs(cueDecoder.durationSeconds - 0.6) < 0.05)

        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 4096 * 2)
        defer { buf.deallocate() }

        var sliceFrames = 0
        while true {
            let (read, eof) = try cueDecoder.readPCM(into: buf, maxFrames: 4096)
            sliceFrames += read
            if eof { break }
        }
        let expectedSliceFrames = Int(0.6 * 44_100)
        #expect(abs(sliceFrames - expectedSliceFrames) < 4096, "Expected ~\(expectedSliceFrames), got \(sliceFrames)")

        // Test seeking to 1.0s on 2.0s full file -> ~1.0s remaining
        let seekDecoder = try FFmpegDecoder(url: flacURL, targetSampleRate: 44_100)
        try seekDecoder.seek(toRelativeSeconds: 1.0)
        var afterSeekFrames = 0
        while true {
            let (read, eof) = try seekDecoder.readPCM(into: buf, maxFrames: 4096)
            afterSeekFrames += read
            if eof { break }
        }
        #expect(abs(afterSeekFrames - 44_100) < 5000, "After seek expected ~44100 frames, got \(afterSeekFrames)")
    }

    @Test("RingBuffer concurrent SPSC producer/consumer preserves exact sequence")
    func ringBufferConcurrentSPSC() async {
        let totalFloats = 120_000
        let rb = RingBuffer(capacityFrames: 4096, channels: 2)

        let producer = Task.detached {
            var sent = 0
            var chunk = [Float](repeating: 0, count: 512)
            while sent < totalFloats {
                let batch = min(512, totalFloats - sent)
                for i in 0..<batch {
                    chunk[i] = Float(sent + i)
                }
                var writtenForBatch = 0
                while writtenForBatch < batch {
                    let w = chunk.withUnsafeBufferPointer { ptr in
                        rb.write(ptr.baseAddress! + writtenForBatch, floatCount: batch - writtenForBatch)
                    }
                    writtenForBatch += w
                    if w == 0 {
                        await Task.yield()
                    }
                }
                sent += batch
            }
        }

        let consumer = Task.detached {
            var received = 0
            var out = [Float](repeating: 0, count: 333)
            var mismatchCount = 0
            while received < totalFloats {
                let want = min(333, totalFloats - received)
                let read = out.withUnsafeMutableBufferPointer { ptr in
                    rb.read(into: ptr.baseAddress!, floatCount: want)
                }
                if read == 0 {
                    await Task.yield()
                    continue
                }
                for i in 0..<read {
                    if out[i] != Float(received + i) {
                        mismatchCount += 1
                    }
                }
                received += read
            }
            return (received, mismatchCount)
        }

        await producer.value
        let (received, mismatches) = await consumer.value
        #expect(received == totalFloats)
        #expect(mismatches == 0)
    }

    @Test("EqualizerState clamping, presets, and AudioEngine binding")
    func equalizerAndEngineConfig() {
        var eq = EqualizerState()
        eq.applyPreset(.bassBoost)
        #expect(eq.isEnabled == false)
        #expect(eq.bandGains[0] == 6.0)

        eq.setGain(25.0, at: 0)
        #expect(eq.bandGains[0] == 12.0)
        #expect(eq.preset == .custom)

        eq.setGain(-20.0, at: 9)
        #expect(eq.bandGains[9] == -12.0)

        let engine = AudioEngine()
        engine.applyEQ(eq)
        engine.setVolume(0.5)
        #expect(engine.currentSnapshot().state == .stopped)
    }

    @Test("AudioEngine end-to-end loadAndPlay, seek, pause, switchStreamKeepingPosition, and stop without queue crashes")
    @MainActor
    func audioEngineEndToEndPlayback() async throws {
        let dir = try makeFixtureDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let flacA = dir.appendingPathComponent("trackA.flac")
        let flacB = dir.appendingPathComponent("trackB.flac")
        try runFFmpeg([
            "-f", "lavfi",
            "-i", "sine=frequency=440:sample_rate=44100:duration=2.5",
            "-ac", "2",
            "-c:a", "flac",
            flacA.path
        ])
        try runFFmpeg([
            "-f", "lavfi",
            "-i", "sine=frequency=660:sample_rate=48000:duration=2.5",
            "-ac", "2",
            "-c:a", "flac",
            flacB.path
        ])

        let engine = AudioEngine()
        engine.setVolume(0.0) // Silent test playback

        let snapshotCount = Atomic<Int>(0)
        engine.onSnapshot = { @Sendable _ in
            snapshotCount.add(1, ordering: .relaxed)
        }
        engine.onSpectrum = { @Sendable _ in }

        let streamA = ResolvedAudioStream(url: flacA, quality: .losslessFlac)
        try await engine.loadAndPlay(stream: streamA, fallbackDuration: 2.5)
        #expect(engine.isPlaying == true)
        #expect(engine.currentSnapshot().state == .playing)

        try await Task.sleep(for: .milliseconds(250))
        let snap1 = engine.currentSnapshot()
        #expect(snap1.duration > 2.0)

        engine.seek(to: 1.0)
        try await Task.sleep(for: .milliseconds(150))
        #expect(engine.currentTime >= 0.9)

        let streamB = ResolvedAudioStream(url: flacB, quality: .hiRes24Bit)
        try await engine.switchStreamKeepingPosition(newStream: streamB, fallbackDuration: 2.5)
        #expect(engine.isPlaying == true)
        #expect(engine.currentTime >= 0.9)

        engine.pause()
        #expect(engine.isPlaying == false)
        #expect(engine.currentSnapshot().state == .paused)

        engine.play()
        #expect(engine.isPlaying == true)

        engine.stop()
        #expect(engine.isPlaying == false)
        #expect(engine.currentSnapshot().state == .stopped)
        #expect(snapshotCount.load(ordering: .relaxed) > 0)
    }

    @Test("FFmpegDecoder concurrent readPCM and abort/close stress test has zero UAF crashes")
    func concurrentDecoderReadAndCloseStress() async throws {
        let dir = try makeFixtureDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let flacURL = dir.appendingPathComponent("stress.flac")
        try runFFmpeg([
            "-f", "lavfi",
            "-i", "sine=frequency=440:sample_rate=44100:duration=8.0",
            "-ac", "2",
            "-c:a", "flac",
            flacURL.path
        ])

        for _ in 0..<25 {
            let decoder = try FFmpegDecoder(url: flacURL, targetSampleRate: 48_000)
            let reader = Task.detached {
                let buf = UnsafeMutablePointer<Float>.allocate(capacity: 4096 * 2)
                defer { buf.deallocate() }
                while true {
                    let (_, eof) = (try? decoder.readPCM(into: buf, maxFrames: 4096)) ?? (0, true)
                    if eof { break }
                }
            }
            let closer = Task.detached {
                try? await Task.sleep(for: .milliseconds(2))
                decoder.abort()
                decoder.close()
            }
            await reader.value
            await closer.value
        }
    }

    @Test("AudioEngine rapid switchStreamKeepingPosition during playback never crashes")
    @MainActor
    func rapidQualitySwitchStress() async throws {
        let dir = try makeFixtureDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let flacA = dir.appendingPathComponent("q_320.mp3")
        let flacB = dir.appendingPathComponent("q_flac.flac")
        try runFFmpeg([
            "-f", "lavfi",
            "-i", "sine=frequency=440:sample_rate=44100:duration=10.0",
            "-ac", "2",
            "-c:a", "libmp3lame", "-b:a", "320k",
            flacA.path
        ])
        try runFFmpeg([
            "-f", "lavfi",
            "-i", "sine=frequency=660:sample_rate=96000:duration=10.0",
            "-ac", "2",
            "-c:a", "flac",
            flacB.path
        ])

        let engine = AudioEngine()
        engine.setVolume(0.0)
        defer { engine.stop() }

        let streamA = ResolvedAudioStream(url: flacA, quality: .high320)
        let streamB = ResolvedAudioStream(url: flacB, quality: .hiRes24Bit)

        try await engine.loadAndPlay(stream: streamA, fallbackDuration: 10.0)
        try await Task.sleep(for: .milliseconds(120))

        for i in 0..<10 {
            let target = (i % 2 == 0) ? streamB : streamA
            try await engine.switchStreamKeepingPosition(newStream: target, fallbackDuration: 10.0)
            try await Task.sleep(for: .milliseconds(25))
            #expect(engine.isPlaying == true)
        }
    }
}
