@preconcurrency import AVFoundation
import Foundation
import SonoraCore
import Synchronization

public struct AudioEngineSnapshot: Sendable {
    public var state: PlaybackState
    public var currentTime: TimeInterval
    public var duration: TimeInterval
    public var formatInfo: SonoraCore.AudioFormatInfo
    public var activeStream: ResolvedAudioStream?

    public init(
        state: PlaybackState = .stopped,
        currentTime: TimeInterval = 0,
        duration: TimeInterval = 0,
        formatInfo: SonoraCore.AudioFormatInfo = SonoraCore.AudioFormatInfo(),
        activeStream: ResolvedAudioStream? = nil
    ) {
        self.state = state
        self.currentTime = currentTime
        self.duration = duration
        self.formatInfo = formatInfo
        self.activeStream = activeStream
    }
}

private final class RenderState: @unchecked Sendable {
    let ringBuffer: RingBuffer
    let isPlaying = Atomic<Bool>(false)
    let isResetting = Atomic<Bool>(false)
    let renderedFramesSinceBase = Atomic<UInt64>(0)
    let fadeInRemainingFrames = Atomic<Int>(0)
    let fadeInTotalFrames: Int
    let scratchCapacityFrames: Int
    let scratchInterleaved: UnsafeMutablePointer<Float>

    init(sampleRate: Double) {
        // ~4 seconds stereo Float32 ring buffer
        let ringFrames = Int(sampleRate * 4.0)
        self.ringBuffer = RingBuffer(capacityFrames: max(ringFrames, 65_536), channels: 2)
        self.fadeInTotalFrames = max(256, Int(sampleRate * 0.025))
        self.scratchCapacityFrames = 8192
        self.scratchInterleaved = UnsafeMutablePointer<Float>.allocate(capacity: 8192 * 2)
        self.scratchInterleaved.initialize(repeating: 0, count: 8192 * 2)
    }

    deinit {
        scratchInterleaved.deinitialize(count: scratchCapacityFrames * 2)
        scratchInterleaved.deallocate()
    }
}

public final class AudioEngine: @unchecked Sendable {
    public var onSnapshot: (@Sendable (AudioEngineSnapshot) -> Void)?
    public var onSpectrum: (@Sendable ([Float]) -> Void)?
    public var onTrackFinished: (@Sendable () -> Void)?
    public var onGaplessTransition: (@Sendable (ResolvedAudioStream) -> Void)?
    public var onError: (@Sendable (String) -> Void)?

    private let decodeQueue = DispatchQueue(label: "com.sonora.audio.decode", qos: .userInitiated)
    private let stateLock = NSLock()
    private let graphLock = NSLock()

    private var avEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var eqUnit: AVAudioUnitEQ?
    private var renderState: RenderState
    private let spectrumAnalyzer = SpectrumAnalyzer()

    private var engineSampleRate: Double = 48_000
    private var activeDecoder: FFmpegDecoder?
    private var nextDecoder: FFmpegDecoder?
    private var activeStream: ResolvedAudioStream?
    private var nextStream: ResolvedAudioStream?

    private var currentState: PlaybackState = .stopped
    private var currentBaseTime: TimeInterval = 0
    private var currentDuration: TimeInterval = 0
    private var currentFormatInfo = SonoraCore.AudioFormatInfo()
    private var eqState = EqualizerState()
    private var volume: Float = 0.85

    // Decode loop coordination (accessed only on decodeQueue or under stateLock)
    private var decodeLoopGeneration: UInt64 = 0
    private var decodeTimer: DispatchSourceTimer?
    private var monitorTimer: DispatchSourceTimer?
    private var decoderEOFReached = false
    private var cumulativeDecodedFramesForActive: UInt64 = 0
    private var gaplessBoundaryFrame: UInt64?
    private var pendingGaplessStream: ResolvedAudioStream?
    private var pendingGaplessFormat: SonoraCore.AudioFormatInfo?
    private var pendingGaplessDuration: TimeInterval = 0
    private var endedNotified = false

    public init() {
        self.renderState = RenderState(sampleRate: 48_000)
    }

    deinit {
        stop()
    }

    // MARK: - Setup AVAudioEngine Graph

    private func ensureAudioGraphStarted() throws {
        try graphLock.withLock {
            if let avEngine, avEngine.isRunning {
                return
            }

            let engine = avEngine ?? AVAudioEngine()
            let hwRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
            let resolvedRate = (hwRate >= 44_100 && hwRate <= 192_000) ? hwRate : 48_000

            let currentEngineRate = stateLock.withLock { engineSampleRate }
            if sourceNode == nil || abs(resolvedRate - currentEngineRate) > 1.0 {
                engine.stop()
                if let oldSrc = sourceNode { engine.detach(oldSrc) }
                if let oldEq = eqUnit { engine.detach(oldEq) }

                let newRenderState = RenderState(sampleRate: resolvedRate)
                stateLock.withLock {
                    engineSampleRate = resolvedRate
                    renderState = newRenderState
                }

                let renderFormat = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32,
                    sampleRate: resolvedRate,
                    channels: 2,
                    interleaved: false
                )!

                let capturedRenderState = newRenderState
                let srcNode = AVAudioSourceNode(format: renderFormat) { _, _, frameCount, audioBufferList -> OSStatus in
                    let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
                    guard abl.count >= 2,
                          let left = abl[0].mData?.assumingMemoryBound(to: Float.self),
                          let right = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
                        return noErr
                    }

                    let totalFrames = Int(frameCount)
                    if !capturedRenderState.isPlaying.load(ordering: .acquiring) ||
                        capturedRenderState.isResetting.load(ordering: .acquiring) {
                        left.initialize(repeating: 0, count: totalFrames)
                        right.initialize(repeating: 0, count: totalFrames)
                        return noErr
                    }

                    var offset = 0
                    var framesReadTotal = 0
                    let scratch = capturedRenderState.scratchInterleaved
                    let chunkCap = capturedRenderState.scratchCapacityFrames

                    while offset < totalFrames {
                        let chunk = min(chunkCap, totalFrames - offset)
                        let readFloats = capturedRenderState.ringBuffer.read(into: scratch, floatCount: chunk * 2)
                        let readFrames = readFloats / 2

                        var fadeRem = capturedRenderState.fadeInRemainingFrames.load(ordering: .relaxed)
                        let fadeTotal = capturedRenderState.fadeInTotalFrames

                        for i in 0..<readFrames {
                            var gain: Float = 1.0
                            if fadeRem > 0 {
                                gain = Float(fadeTotal - fadeRem) / Float(fadeTotal)
                                fadeRem -= 1
                            }
                            left[offset + i] = scratch[i * 2] * gain
                            right[offset + i] = scratch[i * 2 + 1] * gain
                        }

                        if readFrames > 0 {
                            capturedRenderState.fadeInRemainingFrames.store(fadeRem, ordering: .relaxed)
                            framesReadTotal += readFrames
                        }

                        if readFrames < chunk {
                            let rem = chunk - readFrames
                            (left + offset + readFrames).initialize(repeating: 0, count: rem)
                            (right + offset + readFrames).initialize(repeating: 0, count: rem)
                        }
                        offset += chunk
                    }

                    if framesReadTotal > 0 {
                        capturedRenderState.renderedFramesSinceBase.add(UInt64(framesReadTotal), ordering: .releasing)
                    }
                    return noErr
                }

                let eq = AVAudioUnitEQ(numberOfBands: 10)
                let eqSnapshot = stateLock.withLock { eqState }
                let volSnapshot = stateLock.withLock { volume }
                configureEQUnit(eq, with: eqSnapshot)

                engine.attach(srcNode)
                engine.attach(eq)
                engine.connect(srcNode, to: eq, format: renderFormat)
                engine.connect(eq, to: engine.mainMixerNode, format: renderFormat)
                engine.mainMixerNode.outputVolume = volSnapshot

                // Tap mixer with format: nil so CoreAudio matches mixer's native output format safely on all DACs
                let analyzer = spectrumAnalyzer
                let spectrumCallback = { [weak self] (bands: [Float]) in
                    self?.onSpectrum?(bands)
                }
                engine.mainMixerNode.removeTap(onBus: 0)
                engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
                    guard capturedRenderState.isPlaying.load(ordering: .acquiring),
                          let channelData = buffer.floatChannelData?[0] else {
                        return
                    }
                    let tapRate = buffer.format.sampleRate > 0 ? Float(buffer.format.sampleRate) : Float(resolvedRate)
                    if let bands = analyzer.processIfDue(
                        samples: channelData,
                        count: Int(buffer.frameLength),
                        sampleRate: tapRate
                    ) {
                        spectrumCallback(bands)
                    }
                }

                self.avEngine = engine
                self.sourceNode = srcNode
                self.eqUnit = eq
            }

            do {
                try avEngine?.start()
            } catch {
                throw AudioEngineError.engineStartFailed(error.localizedDescription)
            }
        }
    }

    // MARK: - Playback Controls

    public func loadAndPlay(stream: ResolvedAudioStream, fallbackDuration: TimeInterval = 0) async throws {
        try ensureAudioGraphStarted()
        let sampleRateInt = stateLock.withLock { Int(engineSampleRate) }

        let decoder = try await openDecoderOffThread(stream: stream, targetSampleRate: sampleRateInt)

        stopDecodeTimers()
        let currentRenderState = stateLock.withLock { renderState }
        currentRenderState.isResetting.store(true, ordering: .releasing)
        currentRenderState.isPlaying.store(false, ordering: .releasing)
        currentRenderState.renderedFramesSinceBase.store(0, ordering: .releasing)
        currentRenderState.fadeInRemainingFrames.store(currentRenderState.fadeInTotalFrames, ordering: .releasing)

        let (generation, oldActive, oldNext) = stateLock.withLock { () -> (UInt64, FFmpegDecoder?, FFmpegDecoder?) in
            let prevActive = activeDecoder
            let prevNext = nextDecoder
            activeDecoder = decoder
            nextDecoder = nil
            activeStream = stream
            nextStream = nil
            currentBaseTime = 0
            currentDuration = decoder.durationSeconds > 0 ? decoder.durationSeconds : fallbackDuration
            currentFormatInfo = decoder.streamInfo
            currentState = .playing
            decoderEOFReached = false
            cumulativeDecodedFramesForActive = 0
            gaplessBoundaryFrame = nil
            pendingGaplessStream = nil
            endedNotified = false
            decodeLoopGeneration &+= 1
            return (decodeLoopGeneration, prevActive, prevNext)
        }

        closeDecodersAsync(oldActive, oldNext)

        // Reset ring buffer and prime asynchronously on decodeQueue (after any aborted old pump finishes)
        let primeFrames = stateLock.withLock { Int(engineSampleRate * 0.5) }
        await primeRingBufferOffThread(generation: generation, targetFrames: primeFrames, resetRingBufferFirst: true)

        let stillCurrent = stateLock.withLock { decodeLoopGeneration == generation }
        guard stillCurrent else { return }

        currentRenderState.isResetting.store(false, ordering: .releasing)
        currentRenderState.isPlaying.store(true, ordering: .releasing)

        startDecodeAndMonitorTimers(generation: generation)
        emitSnapshot()
    }

    public func preloadNext(stream: ResolvedAudioStream?) async {
        guard let stream else {
            let oldNext = stateLock.withLock { () -> FFmpegDecoder? in
                let prev = nextDecoder
                nextDecoder = nil
                nextStream = nil
                return prev
            }
            closeDecodersAsync(oldNext)
            return
        }

        let sampleRateInt = stateLock.withLock { Int(engineSampleRate) }
        guard let decoder = try? await openDecoderOffThread(stream: stream, targetSampleRate: sampleRateInt) else {
            return
        }

        let oldNext = stateLock.withLock { () -> FFmpegDecoder? in
            let prev = nextDecoder
            nextDecoder = decoder
            nextStream = stream
            return prev
        }
        closeDecodersAsync(oldNext)
    }

    /// Seamlessly switches the active stream (e.g. changing third-party quality) while keeping the exact playback timestamp.
    public func switchStreamKeepingPosition(newStream: ResolvedAudioStream, fallbackDuration: TimeInterval = 0) async throws {
        try ensureAudioGraphStarted()
        let initialWasPlaying = isPlaying
        let initialResumeTime = currentTime
        let sampleRateInt = stateLock.withLock { Int(engineSampleRate) }

        let newDecoder = try await openDecoderOffThread(stream: newStream, targetSampleRate: sampleRateInt)
        let resumeTime = max(initialResumeTime, currentTime)
        if resumeTime > 0.1 {
            do {
                try await seekDecoderOffThread(newDecoder, to: resumeTime)
            } catch {
                closeDecodersAsync(newDecoder)
                throw error
            }
        }

        let wasPlaying = isPlaying || initialWasPlaying
        stopDecodeTimers()
        let currentRenderState = stateLock.withLock { renderState }
        currentRenderState.isResetting.store(true, ordering: .releasing)
        currentRenderState.isPlaying.store(false, ordering: .releasing)
        currentRenderState.renderedFramesSinceBase.store(0, ordering: .releasing)
        currentRenderState.fadeInRemainingFrames.store(currentRenderState.fadeInTotalFrames, ordering: .releasing)

        let (generation, oldActive) = stateLock.withLock { () -> (UInt64, FFmpegDecoder?) in
            let prevActive = activeDecoder
            activeDecoder = newDecoder
            activeStream = newStream
            currentBaseTime = resumeTime
            currentDuration = newDecoder.durationSeconds > 0 ? newDecoder.durationSeconds : fallbackDuration
            currentFormatInfo = newDecoder.streamInfo
            currentState = wasPlaying ? .playing : .paused
            decoderEOFReached = false
            cumulativeDecodedFramesForActive = 0
            gaplessBoundaryFrame = nil
            pendingGaplessStream = nil
            endedNotified = false
            decodeLoopGeneration &+= 1
            return (decodeLoopGeneration, prevActive)
        }

        closeDecodersAsync(oldActive)

        let primeFrames = wasPlaying ? stateLock.withLock { Int(engineSampleRate * 0.4) } : 0
        await primeRingBufferOffThread(generation: generation, targetFrames: primeFrames, resetRingBufferFirst: true)

        let stillCurrent = stateLock.withLock { decodeLoopGeneration == generation }
        guard stillCurrent else { return }

        currentRenderState.isResetting.store(false, ordering: .releasing)
        currentRenderState.isPlaying.store(wasPlaying, ordering: .releasing)
        startDecodeAndMonitorTimers(generation: generation)
        emitSnapshot()
    }

    public func play() {
        let hasDecoder = stateLock.withLock { activeDecoder != nil }
        guard hasDecoder else { return }
        try? ensureAudioGraphStarted()
        let currentRenderState = stateLock.withLock { () -> RenderState in
            currentState = .playing
            return renderState
        }
        currentRenderState.fadeInRemainingFrames.store(currentRenderState.fadeInTotalFrames / 2, ordering: .releasing)
        currentRenderState.isPlaying.store(true, ordering: .releasing)
        emitSnapshot()
    }

    public func pause() {
        let currentRenderState = stateLock.withLock { () -> RenderState in
            if currentState == .playing || currentState == .loading {
                currentState = .paused
            }
            return renderState
        }
        currentRenderState.isPlaying.store(false, ordering: .releasing)
        spectrumAnalyzer.reset()
        onSpectrum?(Array(repeating: 0, count: 32))
        emitSnapshot()
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func stop() {
        let currentRenderState = stateLock.withLock { renderState }
        currentRenderState.isPlaying.store(false, ordering: .releasing)
        stopDecodeTimers()
        currentRenderState.isResetting.store(true, ordering: .releasing)
        currentRenderState.renderedFramesSinceBase.store(0, ordering: .releasing)

        let (generation, oldActive, oldNext) = stateLock.withLock { () -> (UInt64, FFmpegDecoder?, FFmpegDecoder?) in
            decodeLoopGeneration &+= 1
            let prevActive = activeDecoder
            let prevNext = nextDecoder
            activeDecoder = nil
            nextDecoder = nil
            activeStream = nil
            nextStream = nil
            currentBaseTime = 0
            currentDuration = 0
            currentFormatInfo = SonoraCore.AudioFormatInfo()
            currentState = .stopped
            decoderEOFReached = false
            gaplessBoundaryFrame = nil
            pendingGaplessStream = nil
            return (decodeLoopGeneration, prevActive, prevNext)
        }

        closeDecodersAsync(oldActive, oldNext)
        currentRenderState.ringBuffer.reset()
        decodeQueue.async { [weak self] in
            guard let self else { return }
            let stillStopped = self.stateLock.withLock { self.decodeLoopGeneration == generation }
            if stillStopped {
                currentRenderState.ringBuffer.reset()
            }
        }
        currentRenderState.isResetting.store(false, ordering: .releasing)

        spectrumAnalyzer.reset()
        onSpectrum?(Array(repeating: 0, count: 32))
        emitSnapshot()
    }

    public func seek(to seconds: TimeInterval) {
        stateLock.lock()
        guard let decoder = activeDecoder else {
            stateLock.unlock()
            return
        }
        let target = max(0, min(seconds, currentDuration > 0 ? currentDuration : seconds))
        let wasPlaying = (currentState == .playing)
        let currentRenderState = renderState
        decodeLoopGeneration &+= 1
        let generation = decodeLoopGeneration
        stateLock.unlock()

        stopDecodeTimers()
        currentRenderState.isResetting.store(true, ordering: .releasing)
        currentRenderState.isPlaying.store(false, ordering: .releasing)
        currentRenderState.renderedFramesSinceBase.store(0, ordering: .releasing)
        currentRenderState.fadeInRemainingFrames.store(currentRenderState.fadeInTotalFrames / 2, ordering: .releasing)

        decodeQueue.async { [weak self] in
            guard let self else { return }
            let stillCurrentBeforeSeek = self.stateLock.withLock { self.decodeLoopGeneration == generation }
            guard stillCurrentBeforeSeek else { return }

            do {
                try decoder.seek(toRelativeSeconds: target)
                self.stateLock.lock()
                guard self.decodeLoopGeneration == generation else {
                    self.stateLock.unlock()
                    return
                }
                self.currentBaseTime = target
                self.decoderEOFReached = false
                self.cumulativeDecodedFramesForActive = 0
                self.gaplessBoundaryFrame = nil
                self.pendingGaplessStream = nil
                self.endedNotified = false
                let primeFrames = Int(self.engineSampleRate * 0.4)
                self.stateLock.unlock()

                self.pumpDecoderIntoRingBuffer(generation: generation, targetFrames: primeFrames, resetRingBufferFirst: true)
                let stillCurrentAfterPrime = self.stateLock.withLock { self.decodeLoopGeneration == generation }
                guard stillCurrentAfterPrime else { return }

                currentRenderState.isResetting.store(false, ordering: .releasing)
                currentRenderState.isPlaying.store(wasPlaying, ordering: .releasing)
                self.startDecodeAndMonitorTimers(generation: generation)
                self.emitSnapshot()
            } catch {
                let isStillCurrent = self.stateLock.withLock { self.decodeLoopGeneration == generation }
                guard isStillCurrent else { return }
                currentRenderState.isResetting.store(false, ordering: .releasing)
                self.onError?(error.localizedDescription)
            }
        }
    }

    public func setVolume(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        stateLock.withLock {
            volume = clamped
        }
        graphLock.withLock {
            avEngine?.mainMixerNode.outputVolume = clamped
        }
    }

    public func applyEQ(_ newState: EqualizerState) {
        stateLock.withLock {
            eqState = newState
        }
        graphLock.withLock {
            if let eqUnit {
                configureEQUnit(eqUnit, with: newState)
            }
        }
    }

    public var isPlaying: Bool {
        let currentRenderState = stateLock.withLock { renderState }
        return currentRenderState.isPlaying.load(ordering: .acquiring)
    }

    public var currentTime: TimeInterval {
        let (base, sr, dur, currentRenderState) = stateLock.withLock {
            (currentBaseTime, engineSampleRate, currentDuration, renderState)
        }
        let frames = currentRenderState.renderedFramesSinceBase.load(ordering: .acquiring)
        let elapsed = base + (Double(frames) / max(sr, 1))
        return dur > 0 ? min(elapsed, dur) : elapsed
    }

    public func currentSnapshot() -> AudioEngineSnapshot {
        return stateLock.withLock {
            let frames = renderState.renderedFramesSinceBase.load(ordering: .acquiring)
            let rawElapsed = currentBaseTime + (Double(frames) / max(engineSampleRate, 1))
            let elapsed = currentDuration > 0 ? min(rawElapsed, currentDuration) : rawElapsed
            return AudioEngineSnapshot(
                state: currentState,
                currentTime: elapsed,
                duration: currentDuration,
                formatInfo: currentFormatInfo,
                activeStream: activeStream
            )
        }
    }

    // MARK: - Private Helpers

    private func configureEQUnit(_ eq: AVAudioUnitEQ, with state: EqualizerState) {
        eq.bypass = !state.isEnabled
        eq.globalGain = state.isEnabled ? state.preampDb : 0
        for idx in 0..<min(eq.bands.count, EqualizerState.bandFrequencies.count) {
            let band = eq.bands[idx]
            band.filterType = .parametric
            band.frequency = EqualizerState.bandFrequencies[idx]
            band.bandwidth = 1.0
            band.gain = state.isEnabled ? state.bandGains[idx] : 0
            band.bypass = false
        }
    }

    private func openDecoderOffThread(stream: ResolvedAudioStream, targetSampleRate: Int) async throws -> FFmpegDecoder {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let dec = try FFmpegDecoder(
                        url: stream.url,
                        headers: stream.headers,
                        rangeStart: stream.rangeStart ?? 0,
                        rangeEnd: stream.rangeEnd ?? 0,
                        targetSampleRate: targetSampleRate
                    )
                    continuation.resume(returning: dec)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func closeDecodersAsync(_ decoders: FFmpegDecoder?...) {
        let nonNil = decoders.compactMap { $0 }
        guard !nonNil.isEmpty else { return }
        for decoder in nonNil {
            decoder.abort()
        }
        DispatchQueue.global(qos: .utility).async {
            for decoder in nonNil {
                decoder.close()
            }
        }
    }

    private func seekDecoderOffThread(_ decoder: FFmpegDecoder, to seconds: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try decoder.seek(toRelativeSeconds: seconds)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func primeRingBufferOffThread(generation: UInt64, targetFrames: Int, resetRingBufferFirst: Bool = false) async {
        await withCheckedContinuation { continuation in
            decodeQueue.async { [weak self] in
                self?.pumpDecoderIntoRingBuffer(
                    generation: generation,
                    targetFrames: targetFrames,
                    resetRingBufferFirst: resetRingBufferFirst
                )
                continuation.resume()
            }
        }
    }

    private func startDecodeAndMonitorTimers(generation: UInt64) {
        let decTimer = DispatchSource.makeTimerSource(queue: decodeQueue)
        decTimer.schedule(deadline: .now() + .milliseconds(10), repeating: .milliseconds(20))
        decTimer.setEventHandler { [weak self] in
            self?.pumpDecoderIntoRingBuffer(generation: generation, targetFrames: 8192)
        }
        decTimer.resume()

        let monTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        monTimer.schedule(deadline: .now() + .milliseconds(40), repeating: .milliseconds(50))
        monTimer.setEventHandler { [weak self] in
            self?.checkProgressAndTransitions(generation: generation)
        }
        monTimer.resume()

        stateLock.lock()
        decodeTimer?.cancel()
        monitorTimer?.cancel()
        decodeTimer = decTimer
        monitorTimer = monTimer
        stateLock.unlock()
    }

    private func stopDecodeTimers() {
        stateLock.lock()
        decodeTimer?.cancel()
        monitorTimer?.cancel()
        decodeTimer = nil
        monitorTimer = nil
        stateLock.unlock()
    }

    private func pumpDecoderIntoRingBuffer(generation: UInt64, targetFrames: Int, resetRingBufferFirst: Bool = false) {
        let currentRenderState: RenderState
        var decoder: FFmpegDecoder
        stateLock.lock()
        guard decodeLoopGeneration == generation,
              let active = activeDecoder,
              !decoderEOFReached else {
            stateLock.unlock()
            return
        }
        currentRenderState = renderState
        decoder = active
        stateLock.unlock()

        if resetRingBufferFirst {
            currentRenderState.ringBuffer.reset()
        }
        guard targetFrames > 0 else { return }

        let chunkFrames = 4096
        let temp = UnsafeMutablePointer<Float>.allocate(capacity: chunkFrames * 2)
        defer { temp.deallocate() }

        var writtenTotal = 0
        while writtenTotal < targetFrames {
            let stillCurrent = stateLock.withLock { decodeLoopGeneration == generation }
            if !stillCurrent { break }

            let availWriteFrames = currentRenderState.ringBuffer.availableWriteFloats / 2
            if availWriteFrames < chunkFrames {
                break
            }

            do {
                let (framesRead, eof) = try decoder.readPCM(into: temp, maxFrames: chunkFrames)

                let stillValidAfterRead = stateLock.withLock { decodeLoopGeneration == generation }
                if !stillValidAfterRead { break }

                if framesRead > 0 {
                    let writtenFloats = currentRenderState.ringBuffer.write(temp, floatCount: framesRead * 2)
                    let writtenFrames = writtenFloats / 2
                    writtenTotal += writtenFrames
                    stateLock.lock()
                    if decodeLoopGeneration == generation {
                        cumulativeDecodedFramesForActive += UInt64(writtenFrames)
                    }
                    stateLock.unlock()
                }
                if eof {
                    var oldToClose: FFmpegDecoder?
                    var shouldContinue = false
                    stateLock.lock()
                    if decodeLoopGeneration == generation,
                       let upcomingDecoder = nextDecoder,
                       let upcomingStream = nextStream {
                        // Seamless gapless transition into next decoder!
                        gaplessBoundaryFrame = cumulativeDecodedFramesForActive
                        pendingGaplessStream = upcomingStream
                        pendingGaplessFormat = upcomingDecoder.streamInfo
                        pendingGaplessDuration = upcomingDecoder.durationSeconds
                        oldToClose = activeDecoder
                        activeDecoder = upcomingDecoder
                        decoder = upcomingDecoder
                        nextDecoder = nil
                        nextStream = nil
                        decoderEOFReached = false
                        shouldContinue = true
                    } else if decodeLoopGeneration == generation {
                        decoderEOFReached = true
                    }
                    stateLock.unlock()

                    if let oldToClose {
                        closeDecodersAsync(oldToClose)
                    }
                    if shouldContinue {
                        continue
                    } else {
                        break
                    }
                }
                if framesRead == 0 {
                    break
                }
            } catch {
                let isStillCurrent = stateLock.withLock { () -> Bool in
                    guard decodeLoopGeneration == generation else { return false }
                    decoderEOFReached = true
                    return true
                }
                if isStillCurrent {
                    onError?(error.localizedDescription)
                }
                break
            }
        }
    }

    private func checkProgressAndTransitions(generation: UInt64) {
        stateLock.lock()
        guard decodeLoopGeneration == generation else {
            stateLock.unlock()
            return
        }

        let currentRenderState = renderState
        let rendered = currentRenderState.renderedFramesSinceBase.load(ordering: .acquiring)

        // Check gapless boundary crossing
        if let boundary = gaplessBoundaryFrame,
           let nextStream = pendingGaplessStream,
           rendered >= boundary {
            activeStream = nextStream
            currentFormatInfo = pendingGaplessFormat ?? currentFormatInfo
            currentDuration = pendingGaplessDuration
            currentBaseTime = 0
            // Atomic subtraction preserves frames rendered concurrently by the audio callback
            _ = currentRenderState.renderedFramesSinceBase.wrappingSubtract(boundary, ordering: .acquiringAndReleasing)
            cumulativeDecodedFramesForActive = cumulativeDecodedFramesForActive >= boundary ? (cumulativeDecodedFramesForActive - boundary) : 0
            gaplessBoundaryFrame = nil
            pendingGaplessStream = nil
            pendingGaplessFormat = nil
            stateLock.unlock()

            onGaplessTransition?(nextStream)
            emitSnapshot()
            return
        }

        let isEOF = decoderEOFReached
        let remainingFloats = currentRenderState.ringBuffer.availableReadFloats
        let alreadyEnded = endedNotified
        if isEOF && remainingFloats == 0 && !alreadyEnded {
            endedNotified = true
            currentState = .stopped
            stateLock.unlock()
            currentRenderState.isPlaying.store(false, ordering: .releasing)
            stopDecodeTimers()
            emitSnapshot()
            onTrackFinished?()
            return
        }
        stateLock.unlock()

        if currentRenderState.isPlaying.load(ordering: .acquiring) {
            emitSnapshot()
        }
    }

    private func emitSnapshot() {
        onSnapshot?(currentSnapshot())
    }
}
