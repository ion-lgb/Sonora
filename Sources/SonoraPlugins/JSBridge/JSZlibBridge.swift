import Foundation
@preconcurrency import JavaScriptCore
import zlib

enum JSZlibBridge {
    static let maxDecompressedBytes = 32 * 1024 * 1024

    static func install(on targetObject: JSValue, in context: JSContext) {
        let zlibObj = JSValue(newObjectIn: context)!

        let deflateFn: @convention(block) (JSValue) -> JSValue = { bufVal in
            guard let ctx = JSContext.current() else { return JSValue(undefinedIn: context) }
            let bytes = JSBufferBridge.extractBytes(from: bufVal, in: ctx) ?? []
            guard let compressed = deflate(bytes: bytes) else {
                return JSValue(nullIn: ctx)
            }
            return JSBufferBridge.makeUint8Array(from: compressed, in: ctx)
        }

        let inflateFn: @convention(block) (JSValue) -> JSValue = { bufVal in
            guard let ctx = JSContext.current() else { return JSValue(undefinedIn: context) }
            let bytes = JSBufferBridge.extractBytes(from: bufVal, in: ctx) ?? []
            guard let decompressed = inflate(bytes: bytes) else {
                return JSValue(nullIn: ctx)
            }
            return JSBufferBridge.makeUint8Array(from: decompressed, in: ctx)
        }

        zlibObj.setObject(unsafeBitCast(deflateFn, to: AnyObject.self), forKeyedSubscript: "deflate" as NSString)
        zlibObj.setObject(unsafeBitCast(inflateFn, to: AnyObject.self), forKeyedSubscript: "inflate" as NSString)
        targetObject.setObject(zlibObj, forKeyedSubscript: "zlib" as NSString)
    }

    static func deflate(bytes: [UInt8]) -> [UInt8]? {
        guard !bytes.isEmpty else { return [] }
        var stream = z_stream()
        guard deflateInit_(&stream, Z_DEFAULT_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            return nil
        }
        defer { deflateEnd(&stream) }

        var output: [UInt8] = []
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let status: Int32 = bytes.withUnsafeBytes { srcPtr in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcPtr.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(bytes.count)

            repeat {
                let writeStatus: Int32 = buffer.withUnsafeMutableBytes { dstPtr in
                    stream.next_out = dstPtr.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return zlib.deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: buffer[0..<produced])
                }
                if writeStatus == Z_STREAM_ERROR {
                    return writeStatus
                }
            } while stream.avail_out == 0
            return Z_STREAM_END
        }
        return status == Z_STREAM_END ? output : nil
    }

    static func inflate(bytes: [UInt8]) -> [UInt8]? {
        if let standard = inflate(bytes: bytes, windowBits: MAX_WBITS) {
            return standard
        }
        // Fallback to raw deflate stream (-MAX_WBITS)
        return inflate(bytes: bytes, windowBits: -MAX_WBITS)
    }

    private static func inflate(bytes: [UInt8], windowBits: Int32) -> [UInt8]? {
        guard !bytes.isEmpty else { return [] }
        var stream = z_stream()
        guard inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            return nil
        }
        defer { inflateEnd(&stream) }

        var output: [UInt8] = []
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        var lastStatus: Int32 = Z_OK
        bytes.withUnsafeBytes { srcPtr in
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcPtr.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(bytes.count)

            repeat {
                lastStatus = buffer.withUnsafeMutableBytes { dstPtr in
                    stream.next_out = dstPtr.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return zlib.inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    if output.count + produced > maxDecompressedBytes {
                        lastStatus = Z_MEM_ERROR
                        break
                    }
                    output.append(contentsOf: buffer[0..<produced])
                }
                if lastStatus != Z_OK && lastStatus != Z_STREAM_END {
                    break
                }
            } while lastStatus != Z_STREAM_END && stream.avail_out == 0
        }

        return lastStatus == Z_STREAM_END ? output : nil
    }
}
