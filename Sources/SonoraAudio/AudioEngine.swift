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

            if sourceNode == nil || abs(resolvedRate - engineSampleRate) > 1.0 {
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
        let sampleRateInt = Int(engineSampleRate)

        let decoder = try await openDecoderOffThread(stream: stream, targetSampleRate: sampleRateInt)

        stopDecodeTimers()
        renderState.isResetting.store(true, ordering: .releasing)
        renderState.isPlaying.store(false, ordering: .releasing)
        renderState.ringBuffer.reset()
        renderState.renderedFramesSinceBase.store(0, ordering: .releasing)
        renderState.fadeInRemainingFrames.store(renderState.fadeInTotalFrames, ordering: .releasing)

        let generation = stateLock.withLock { () -> UInt64 in
            activeDecoder?.close()
            nextDecoder?.close()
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
            return decodeLoopGeneration
        }

        // Prime ring buffer asynchronously on decodeQueue before un-muting audio callback
        let primeFrames = stateLock.withLock { Int(engineSampleRate * 0.5) }
        await primeRingBufferOffThread(generation: generation, targetFrames: primeFrames)

        let stillCurrent = stateLock.withLock { decodeLoopGeneration == generation }
        guard stillCurrent else { return }

        renderState.isResetting.store(false, ordering: .releasing)
        renderState.isPlaying.store(true, ordering: .releasing)

        startDecodeAndMonitorTimers(generation: generation)
        emitSnapshot()
    }

    public func preloadNext(stream: ResolvedAudioStream?) async {
        guard let stream else {
            stateLock.withLock {
                nextDecoder?.close()
                nextDecoder = nil
                nextStream = nil
            }
            return
        }

        let sampleRateInt = Int(engineSampleRate)
        guard let decoder = try? await openDecoderOffThread(stream: stream, targetSampleRate: sampleRateInt) else {
            return
        }

        stateLock.withLock {
            nextDecoder?.close()
            nextDecoder = decoder
            nextStream = stream
        }
    }

    /// Seamlessly switches the active stream (e.g. changing third-party quality) while keeping the exact playback timestamp.
    public func switchStreamKeepingPosition(newStream: ResolvedAudioStream, fallbackDuration: TimeInterval = 0) async throws {
        try ensureAudioGraphStarted()
        let wasPlaying = isPlaying
        let resumeTime = currentTime
        let sampleRateInt = Int(engineSampleRate)

        let newDecoder = try await openDecoderOffThread(stream: newStream, targetSampleRate: sampleRateInt)
        if resumeTime > 0.1 {
            try await seekDecoderOffThread(newDecoder, to: resumeTime)
        }

        stopDecodeTimers()
        renderState.isResetting.store(true, ordering: .releasing)
        renderState.isPlaying.store(false, ordering: .releasing)
        renderState.ringBuffer.reset()
        renderState.renderedFramesSinceBase.store(0, ordering: .releasing)
        renderState.fadeInRemainingFrames.store(renderState.fadeInTotalFrames, ordering: .releasing)

        let generation = stateLock.withLock { () -> UInt64 in
            activeDecoder?.close()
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
            return decodeLoopGeneration
        }

        if wasPlaying {
            let primeFrames = stateLock.withLock { Int(engineSampleRate * 0.4) }
            await primeRingBufferOffThread(generation: generation, targetFrames: primeFrames)
        }

        let stillCurrent = stateLock.withLock { decodeLoopGeneration == generation }
        guard stillCurrent else { return }

        renderState.isResetting.store(false, ordering: .releasing)
        renderState.isPlaying.store(wasPlaying, ordering: .releasing)
        startDecodeAndMonitorTimers(generation: generation)
        emitSnapshot()
    }

    public func play() {
        guard activeDecoder != nil else { return }
        try? ensureAudioGraphStarted()
        renderState.fadeInRemainingFrames.store(renderState.fadeInTotalFrames / 2, ordering: .releasing)
        renderState.isPlaying.store(true, ordering: .releasing)
        stateLock.lock()
        currentState = .playing
        stateLock.unlock()
        emitSnapshot()
    }

    public func pause() {
        renderState.isPlaying.store(false, ordering: .releasing)
        stateLock.lock()
        if currentState == .playing || currentState == .loading {
            currentState = .paused
        }
        stateLock.unlock()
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
        renderState.isPlaying.store(false, ordering: .releasing)
        stopDecodeTimers()
        renderState.isResetting.store(true, ordering: .releasing)
        renderState.ringBuffer.reset()
        renderState.renderedFramesSinceBase.store(0, ordering: .releasing)
        renderState.isResetting.store(false, ordering: .releasing)

        stateLock.lock()
        decodeLoopGeneration &+= 1
        activeDecoder?.close()
        nextDecoder?.close()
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
        stateLock.unlock()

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
        decodeLoopGeneration &+= 1
        let generation = decodeLoopGeneration
        stateLock.unlock()

        stopDecodeTimers()
        renderState.isResetting.store(true, ordering: .releasing)
        renderState.isPlaying.store(false, ordering: .releasing)
        renderState.ringBuffer.reset()
        renderState.renderedFramesSinceBase.store(0, ordering: .releasing)
        renderState.fadeInRemainingFrames.store(renderState.fadeInTotalFrames / 2, ordering: .releasing)

        decodeQueue.async { [weak self] in
            guard let self else { return }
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
                self.stateLock.unlock()

                self.pumpDecoderIntoRingBuffer(generation: generation, targetFrames: Int(self.engineSampleRate * 0.4))
                self.renderState.isResetting.store(false, ordering: .releasing)
                self.renderState.isPlaying.store(wasPlaying, ordering: .releasing)
                self.startDecodeAndMonitorTimers(generation: generation)
                self.emitSnapshot()
            } catch {
                self.renderState.isResetting.store(false, ordering: .releasing)
                self.onError?(error.localizedDescription)
            }
        }
    }

    public func setVolume(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        stateLock.lock()
        volume = clamped
        stateLock.unlock()
        avEngine?.mainMixerNode.outputVolume = clamped
    }

    public func applyEQ(_ newState: EqualizerState) {
        stateLock.lock()
        eqState = newState
        stateLock.unlock()
        if let eqUnit {
            configureEQUnit(eqUnit, with: newState)
        }
    }

    public var isPlaying: Bool {
        renderState.isPlaying.load(ordering: .acquiring)
    }

    public var currentTime: TimeInterval {
        stateLock.lock()
        let base = currentBaseTime
        let sr = engineSampleRate
        let dur = currentDuration
        stateLock.unlock()
        let frames = renderState.renderedFramesSinceBase.load(ordering: .acquiring)
        let elapsed = base + (Double(frames) / max(sr, 1))
        return dur > 0 ? min(elapsed, dur) : elapsed
    }

    public func currentSnapshot() -> AudioEngineSnapshot {
        let frames = renderState.renderedFramesSinceBase.load(ordering: .acquiring)
        return stateLock.withLock {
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

    private func seekDecoderOffThread(_ decoder: FFmpegDecoder, to seconds: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { continuation in
            decodeQueue.async {
                do {
                    try decoder.seek(toRelativeSeconds: seconds)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func primeRingBufferOffThread(generation: UInt64, targetFrames: Int) async {
        await withCheckedContinuation { continuation in
            decodeQueue.async { [weak self] in
                self?.pumpDecoderIntoRingBuffer(generation: generation, targetFrames: targetFrames)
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

    private func pumpDecoderIntoRingBuffer(generation: UInt64, targetFrames: Int) {
        stateLock.lock()
        guard decodeLoopGeneration == generation,
              let decoder = activeDecoder,
              !decoderEOFReached else {
            stateLock.unlock()
            return
        }
        stateLock.unlock()

        let chunkFrames = 4096
        let temp = UnsafeMutablePointer<Float>.allocate(capacity: chunkFrames * 2)
        defer { temp.deallocate() }

        var writtenTotal = 0
        while writtenTotal < targetFrames {
            let availWriteFrames = renderState.ringBuffer.availableWriteFloats / 2
            if availWriteFrames < chunkFrames {
                break
            }

            do {
                let (framesRead, eof) = try decoder.readPCM(into: temp, maxFrames: chunkFrames)
                if framesRead > 0 {
                    let writtenFloats = renderState.ringBuffer.write(temp, floatCount: framesRead * 2)
                    let writtenFrames = writtenFloats / 2
                    writtenTotal += writtenFrames
                    stateLock.lock()
                    cumulativeDecodedFramesForActive += UInt64(writtenFrames)
                    stateLock.unlock()
                }
                if eof {
                    stateLock.lock()
                    if let upcomingDecoder = nextDecoder, let upcomingStream = nextStream {
                        // Seamless gapless transition into next decoder!
                        gaplessBoundaryFrame = cumulativeDecodedFramesForActive
                        pendingGaplessStream = upcomingStream
                        pendingGaplessFormat = upcomingDecoder.streamInfo
                        pendingGaplessDuration = upcomingDecoder.durationSeconds
                        activeDecoder?.close()
                        activeDecoder = upcomingDecoder
                        nextDecoder = nil
                        nextStream = nil
                        decoderEOFReached = false
                        stateLock.unlock()
                        continue
                    } else {
                        decoderEOFReached = true
                        stateLock.unlock()
                        break
                    }
                }
                if framesRead == 0 {
                    break
                }
            } catch {
                stateLock.lock()
                decoderEOFReached = true
                stateLock.unlock()
                onError?(error.localizedDescription)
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

        let rendered = renderState.renderedFramesSinceBase.load(ordering: .acquiring)

        // Check gapless boundary crossing
        if let boundary = gaplessBoundaryFrame,
           let nextStream = pendingGaplessStream,
           rendered >= boundary {
            activeStream = nextStream
            currentFormatInfo = pendingGaplessFormat ?? currentFormatInfo
            currentDuration = pendingGaplessDuration
            currentBaseTime = 0
            renderState.renderedFramesSinceBase.store(rendered - boundary, ordering: .releasing)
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
        let remainingFloats = renderState.ringBuffer.availableReadFloats
        let alreadyEnded = endedNotified
        if isEOF && remainingFloats == 0 && !alreadyEnded {
            endedNotified = true
            currentState = .stopped
            stateLock.unlock()
            renderState.isPlaying.store(false, ordering: .releasing)
            stopDecodeTimers()
            emitSnapshot()
            onTrackFinished?()
            return
        }
        stateLock.unlock()

        if renderState.isPlaying.load(ordering: .acquiring) {
            emitSnapshot()
        }
    }

    private func emitSnapshot() {
        onSnapshot?(currentSnapshot())
    }
}
