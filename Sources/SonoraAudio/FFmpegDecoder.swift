import Foundation
import SonoraAudioBridge
import SonoraCore

public enum AudioEngineError: LocalizedError, Sendable {
    case openFailed(String)
    case decodeFailed(String)
    case seekFailed(String)
    case engineStartFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "无法打开音频流：\(msg)"
        case .decodeFailed(let msg): return "音频解码出错：\(msg)"
        case .seekFailed(let msg): return "进度跳转失败：\(msg)"
        case .engineStartFailed(let msg): return "音频引擎启动失败：\(msg)"
        }
    }
}

public final class FFmpegDecoder: @unchecked Sendable {
    private let ioLock = NSLock()
    private let stateLock = NSLock()
    private var handle: OpaquePointer?
    private var isClosed = false
    public let streamInfo: AudioFormatInfo
    public let durationSeconds: TimeInterval
    public let outputSampleRate: Int
    public let outputChannels: Int
    public let sourceURL: URL
    public let rangeStart: TimeInterval
    public let rangeEnd: TimeInterval

    public init(
        url: URL,
        headers: [String: String] = [:],
        rangeStart: TimeInterval = 0,
        rangeEnd: TimeInterval = 0,
        targetSampleRate: Int = 0
    ) throws {
        self.sourceURL = url
        self.rangeStart = max(0, rangeStart)
        self.rangeEnd = max(0, rangeEnd)

        let urlString = url.isFileURL ? url.path : url.absoluteString
        let headersCRLF: String = headers
            .map { "\($0.key): \($0.value)" }
            .joined(separator: "\r\n")
        let headersParam = headersCRLF.isEmpty ? "" : headersCRLF + "\r\n"

        var info = sonora_stream_info_t()
        var errBuf = [CChar](repeating: 0, count: 512)

        let ptr = urlString.withCString { uPtr in
            headersParam.withCString { hPtr in
                sonora_decoder_open(
                    uPtr,
                    headersParam.isEmpty ? nil : hPtr,
                    rangeStart,
                    rangeEnd,
                    Int32(targetSampleRate),
                    &info,
                    &errBuf,
                    errBuf.count
                )
            }
        }

        guard let ptr else {
            let msg = Self.decodeCStringBuffer(errBuf)
            throw AudioEngineError.openFailed(msg)
        }

        self.handle = ptr
        self.durationSeconds = max(0, info.duration_seconds)
        self.outputSampleRate = Int(info.output_sample_rate)
        self.outputChannels = Int(info.output_channels)

        let codecName = withUnsafePointer(to: &info.codec_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: 64) {
                String(cString: $0)
            }
        }

        let sr = Int(info.source_sample_rate)
        let bd = Int(info.bit_depth)
        self.streamInfo = AudioFormatInfo(
            codec: codecName,
            sampleRate: sr,
            bitDepth: bd,
            bitrateKbps: Int(info.bitrate_kbps),
            channels: Int(info.source_channels),
            isLossless: info.is_lossless,
            isHiRes: info.is_dsd || bd >= 24 || sr > 48_000,
            isDSD: info.is_dsd
        )
    }

    deinit {
        close()
    }

    /// Signals any in-flight FFmpeg network/file read to abort immediately without blocking on `ioLock`.
    public func abort() {
        stateLock.lock()
        if let handle, !isClosed {
            sonora_decoder_abort(handle)
        }
        stateLock.unlock()
    }

    public func close() {
        stateLock.lock()
        if isClosed {
            stateLock.unlock()
            return
        }
        isClosed = true
        if let handle {
            sonora_decoder_abort(handle)
        }
        stateLock.unlock()

        ioLock.lock()
        stateLock.lock()
        let handleToClose = handle
        handle = nil
        stateLock.unlock()
        if let handleToClose {
            sonora_decoder_close(handleToClose)
        }
        ioLock.unlock()
    }

    public func readPCM(
        into buffer: UnsafeMutablePointer<Float>,
        maxFrames: Int
    ) throws -> (framesRead: Int, eof: Bool) {
        ioLock.lock()
        defer { ioLock.unlock() }

        stateLock.lock()
        let activeHandle = isClosed ? nil : handle
        stateLock.unlock()

        guard let activeHandle else {
            return (0, true)
        }
        var framesRead: Int32 = 0
        var eof = false
        let ret = sonora_decoder_read_pcm(activeHandle, buffer, Int32(maxFrames), &framesRead, &eof)
        if ret < 0 {
            throw AudioEngineError.decodeFailed("FFmpeg error code \(ret)")
        }
        return (Int(framesRead), eof)
    }

    public func seek(toRelativeSeconds seconds: TimeInterval) throws {
        ioLock.lock()
        defer { ioLock.unlock() }

        stateLock.lock()
        let activeHandle = isClosed ? nil : handle
        stateLock.unlock()

        guard let activeHandle else { return }
        var errBuf = [CChar](repeating: 0, count: 256)
        let ret = sonora_decoder_seek(activeHandle, seconds, &errBuf, errBuf.count)
        if ret < 0 {
            throw AudioEngineError.seekFailed(Self.decodeCStringBuffer(errBuf))
        }
    }

    private static func decodeCStringBuffer(_ buf: [CChar]) -> String {
        let bytes = buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
