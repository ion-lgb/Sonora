import Foundation
import SonoraAudioBridge

/// Swift wrapper around the lock-free C11 SPSC Float32 ring buffer.
public final class RingBuffer: @unchecked Sendable {
    private let raw: OpaquePointer
    public let capacityFloats: Int

    public init(capacityFrames: Int, channels: Int = 2) {
        let minFloats = max(4096, capacityFrames * channels)
        guard let ptr = sonora_ringbuf_create(minFloats) else {
            fatalError("Failed to allocate sonora_ringbuf_t")
        }
        self.raw = ptr
        self.capacityFloats = minFloats
    }

    deinit {
        sonora_ringbuf_destroy(raw)
    }

    public func reset() {
        sonora_ringbuf_reset(raw)
    }

    public var availableReadFloats: Int {
        Int(sonora_ringbuf_available_read(raw))
    }

    public var availableWriteFloats: Int {
        Int(sonora_ringbuf_available_write(raw))
    }

    @discardableResult
    public func write(_ data: UnsafePointer<Float>, floatCount: Int) -> Int {
        Int(sonora_ringbuf_write(raw, data, floatCount))
    }

    @discardableResult
    public func read(into out: UnsafeMutablePointer<Float>, floatCount: Int) -> Int {
        Int(sonora_ringbuf_read(raw, out, floatCount))
    }
}
