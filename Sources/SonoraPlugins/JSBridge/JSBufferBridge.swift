import Foundation
@preconcurrency import JavaScriptCore

enum JSBufferBridge {
    /// Converts a JSValue (Uint8Array, ArrayBuffer, Array<Number>, or String) into [UInt8].
    static func extractBytes(from value: JSValue?, in context: JSContext) -> [UInt8]? {
        guard let value, !value.isUndefined, !value.isNull else { return nil }
        if value.isString {
            return Array((value.toString() ?? "").utf8)
        }

        // Convert TypedArray / ArrayBuffer / Buffer-like objects via JS helper
        let helperName = "__sonoraExtractBytes"
        if context.objectForKeyedSubscript(helperName)?.isUndefined != false {
            context.evaluateScript("""
            globalThis.\(helperName) = function(v) {
                if (v == null) return null;
                if (v instanceof ArrayBuffer) return Array.from(new Uint8Array(v));
                if (ArrayBuffer.isView(v)) return Array.from(new Uint8Array(v.buffer, v.byteOffset, v.byteLength));
                if (Array.isArray(v)) return v;
                if (v && Array.isArray(v.data)) return v.data;
                return null;
            };
            """)
        }

        if let arrVal = context.objectForKeyedSubscript(helperName)?.call(withArguments: [value]),
           arrVal.isArray,
           let rawArray = arrVal.toArray() as? [NSNumber] {
            return rawArray.map { UInt8(truncating: $0) }
        }
        return nil
    }

    /// Creates a genuine JS Uint8Array from Swift bytes inside the given JSContext.
    static func makeUint8Array(from bytes: [UInt8], in context: JSContext) -> JSValue {
        let helperName = "__sonoraMakeUint8Array"
        if context.objectForKeyedSubscript(helperName)?.isUndefined != false {
            context.evaluateScript("""
            globalThis.\(helperName) = function(arr) {
                return new Uint8Array(arr);
            };
            """)
        }
        let ints = bytes.map { NSNumber(value: $0) }
        return context.objectForKeyedSubscript(helperName).call(withArguments: [ints])
    }

    static func install(on targetObject: JSValue, in context: JSContext) {
        let bufferObj = JSValue(newObjectIn: context)!

        let fromFn: @convention(block) (JSValue, JSValue) -> JSValue = { input, encodingVal in
            guard let ctx = JSContext.current() else { return JSValue(undefinedIn: context) }
            let enc = (encodingVal.isUndefined || encodingVal.isNull) ? "utf8" : (encodingVal.toString() ?? "utf8").lowercased()

            let bytes: [UInt8]
            if input.isString {
                let str = input.toString() ?? ""
                switch enc {
                case "base64":
                    bytes = Array(Data(base64Encoded: str, options: .ignoreUnknownCharacters) ?? Data())
                case "hex":
                    bytes = hexToBytes(str)
                default:
                    bytes = Array(str.utf8)
                }
            } else if let extracted = extractBytes(from: input, in: ctx) {
                bytes = extracted
            } else {
                bytes = []
            }
            return makeUint8Array(from: bytes, in: ctx)
        }

        let bufToStringFn: @convention(block) (JSValue, JSValue) -> String = { bufVal, encodingVal in
            guard let ctx = JSContext.current() else { return "" }
            let enc = (encodingVal.isUndefined || encodingVal.isNull) ? "utf8" : (encodingVal.toString() ?? "utf8").lowercased()
            let bytes = extractBytes(from: bufVal, in: ctx) ?? []
            let data = Data(bytes)
            switch enc {
            case "base64":
                return data.base64EncodedString()
            case "hex":
                return bytes.map { String(format: "%02x", $0) }.joined()
            default:
                return String(decoding: data, as: UTF8.self)
            }
        }

        bufferObj.setObject(unsafeBitCast(fromFn, to: AnyObject.self), forKeyedSubscript: "from" as NSString)
        bufferObj.setObject(unsafeBitCast(bufToStringFn, to: AnyObject.self), forKeyedSubscript: "bufToString" as NSString)
        targetObject.setObject(bufferObj, forKeyedSubscript: "buffer" as NSString)
    }

    static func hexToBytes(_ hex: String) -> [UInt8] {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2, limitedBy: clean.endIndex) ?? clean.endIndex
            if next <= clean.endIndex && clean.distance(from: idx, to: next) == 2 {
                if let byte = UInt8(clean[idx..<next], radix: 16) {
                    bytes.append(byte)
                }
            }
            idx = next
        }
        return bytes
    }
}
