import Accelerate
import Foundation

/// Computes a smoothed 32-band logarithmic FFT spectrum using Apple's Accelerate framework.
public final class SpectrumAnalyzer: @unchecked Sendable {
    public let bandCount: Int
    private let fftSize: Int
    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup?
    private var window: [Float]
    private var smoothedBands: [Float]
    private var lastEmitTime: CFAbsoluteTime = 0
    private let lock = NSLock()

    public init(fftSize: Int = 1024, bandCount: Int = 32) {
        self.fftSize = fftSize
        self.bandCount = bandCount
        self.log2n = vDSP_Length(log2(Float(fftSize)))
        self.fftSetup = vDSP_create_fftsetup(self.log2n, FFTRadix(kFFTRadix2))
        self.window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&self.window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        self.smoothedBands = [Float](repeating: 0, count: bandCount)
    }

    deinit {
        if let fftSetup {
            vDSP_destroy_fftsetup(fftSetup)
        }
    }

    public func reset() {
        lock.lock()
        smoothedBands = [Float](repeating: 0, count: bandCount)
        lock.unlock()
    }

    /// Analyzes mono/first-channel float samples and returns 32 normalized magnitudes when ~30fps interval elapses.
    public func processIfDue(samples: UnsafePointer<Float>, count: Int, sampleRate: Float) -> [Float]? {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }

        guard now - lastEmitTime >= 0.032 else { return nil }
        lastEmitTime = now

        guard let fftSetup, count >= 64 else { return nil }

        let n = min(count, fftSize)
        var padded = [Float](repeating: 0, count: fftSize)
        for i in 0..<n {
            padded[i] = samples[i] * window[i]
        }

        let half = fftSize / 2
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var magnitudes = [Float](repeating: 0, count: half)

        real.withUnsafeMutableBufferPointer { realBuf in
            imag.withUnsafeMutableBufferPointer { imagBuf in
                var split = DSPSplitComplex(realp: realBuf.baseAddress!, imagp: imagBuf.baseAddress!)
                padded.withUnsafeBufferPointer { inBuf in
                    inBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(half))
            }
        }

        // Convert to dB-scaled logarithmic frequency bands (20 Hz -> min(16kHz, sr/2))
        let nyquist = max(4000, sampleRate / 2.0)
        let minFreq: Float = 32.0
        let maxFreq: Float = min(16_000.0, nyquist)
        let binHz = nyquist / Float(half)

        var nextBands = [Float](repeating: 0, count: bandCount)
        for b in 0..<bandCount {
            let t0 = Float(b) / Float(bandCount)
            let t1 = Float(b + 1) / Float(bandCount)
            let f0 = minFreq * pow(maxFreq / minFreq, t0)
            let f1 = minFreq * pow(maxFreq / minFreq, t1)

            let startBin = max(1, Int(f0 / binHz))
            let endBin = min(half - 1, max(startBin, Int(f1 / binHz)))

            var peak: Float = 0
            for idx in startBin...endBin {
                if magnitudes[idx] > peak { peak = magnitudes[idx] }
            }

            let rms = sqrt(peak) / Float(fftSize)
            let db = 20.0 * log10(max(rms, 1e-6))
            let normalized = min(1.0, max(0.0, (db + 64.0) / 56.0))
            let prev = smoothedBands[b]
            let coeff: Float = normalized > prev ? 0.55 : 0.22
            smoothedBands[b] = prev + (normalized - prev) * coeff
            nextBands[b] = smoothedBands[b]
        }

        return nextBands
    }
}
