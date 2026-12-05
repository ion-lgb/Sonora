import CommonCrypto
import CryptoKit
import Foundation
@preconcurrency import JavaScriptCore
import Security

enum JSCryptoBridge {
    static func install(on targetObject: JSValue, in context: JSContext) {
        let cryptoObj = JSValue(newObjectIn: context)!

        let md5Fn: @convention(block) (JSValue) -> String = { inputVal in
            let str = inputVal.toString() ?? ""
            let digest = Insecure.MD5.hash(data: Data(str.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        }

        let randomBytesFn: @convention(block) (Int) -> JSValue = { size in
            guard let ctx = JSContext.current() else { return JSValue(undefinedIn: context) }
            let count = max(0, min(size, 65_536))
            var bytes = [UInt8](repeating: 0, count: count)
            if count > 0 {
                _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
            }
            return JSBufferBridge.makeUint8Array(from: bytes, in: ctx)
        }

        let aesEncryptFn: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> JSValue = { bufVal, modeVal, keyVal, ivVal in
            guard let ctx = JSContext.current() else { return JSValue(undefinedIn: context) }
            let plainBytes = JSBufferBridge.extractBytes(from: bufVal, in: ctx) ?? []
            let keyBytes = JSBufferBridge.extractBytes(from: keyVal, in: ctx) ?? []
            let ivBytes = JSBufferBridge.extractBytes(from: ivVal, in: ctx) ?? []
            let modeStr = (modeVal.toString() ?? "aes-128-cbc").lowercased()

            guard let encrypted = aesEncrypt(data: plainBytes, mode: modeStr, key: keyBytes, iv: ivBytes) else {
                return JSValue(nullIn: ctx)
            }
            return JSBufferBridge.makeUint8Array(from: encrypted, in: ctx)
        }

        let aesDecryptFn: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> JSValue = { bufVal, modeVal, keyVal, ivVal in
            guard let ctx = JSContext.current() else { return JSValue(undefinedIn: context) }
            let cipherBytes = JSBufferBridge.extractBytes(from: bufVal, in: ctx) ?? []
            let keyBytes = JSBufferBridge.extractBytes(from: keyVal, in: ctx) ?? []
            let ivBytes = JSBufferBridge.extractBytes(from: ivVal, in: ctx) ?? []
            let modeStr = (modeVal.toString() ?? "aes-128-cbc").lowercased()

            guard let decrypted = aesDecrypt(data: cipherBytes, mode: modeStr, key: keyBytes, iv: ivBytes) else {
                return JSValue(nullIn: ctx)
            }
            return JSBufferBridge.makeUint8Array(from: decrypted, in: ctx)
        }

        let rsaEncryptFn: @convention(block) (JSValue, JSValue) -> JSValue = { bufVal, keyVal in
            guard let ctx = JSContext.current() else { return JSValue(undefinedIn: context) }
            let plainBytes = JSBufferBridge.extractBytes(from: bufVal, in: ctx) ?? []
            let pem = keyVal.toString() ?? ""
            guard let encrypted = rsaEncrypt(data: Data(plainBytes), pemPublicKey: pem) else {
                return JSValue(nullIn: ctx)
            }
            return JSBufferBridge.makeUint8Array(from: Array(encrypted), in: ctx)
        }

        cryptoObj.setObject(unsafeBitCast(md5Fn, to: AnyObject.self), forKeyedSubscript: "md5" as NSString)
        cryptoObj.setObject(unsafeBitCast(randomBytesFn, to: AnyObject.self), forKeyedSubscript: "randomBytes" as NSString)
        cryptoObj.setObject(unsafeBitCast(aesEncryptFn, to: AnyObject.self), forKeyedSubscript: "aesEncrypt" as NSString)
        cryptoObj.setObject(unsafeBitCast(aesDecryptFn, to: AnyObject.self), forKeyedSubscript: "aesDecrypt" as NSString)
        cryptoObj.setObject(unsafeBitCast(rsaEncryptFn, to: AnyObject.self), forKeyedSubscript: "rsaEncrypt" as NSString)
        targetObject.setObject(cryptoObj, forKeyedSubscript: "crypto" as NSString)
    }

    private static func aesEncrypt(data: [UInt8], mode: String, key: [UInt8], iv: [UInt8]) -> [UInt8]? {
        performAES(operation: CCOperation(kCCEncrypt), data: data, mode: mode, key: key, iv: iv)
    }

    private static func aesDecrypt(data: [UInt8], mode: String, key: [UInt8], iv: [UInt8]) -> [UInt8]? {
        performAES(operation: CCOperation(kCCDecrypt), data: data, mode: mode, key: key, iv: iv)
    }

    private static func performAES(
        operation: CCOperation,
        data: [UInt8],
        mode: String,
        key: [UInt8],
        iv: [UInt8]
    ) -> [UInt8]? {
        var options: CCOptions = mode.contains("nopadding") ? 0 : CCOptions(kCCOptionPKCS7Padding)
        if mode.contains("ecb") {
            options |= CCOptions(kCCOptionECBMode)
        }

        let expectedKeyLen: Int
        if mode.contains("256") {
            expectedKeyLen = kCCKeySizeAES256
        } else if mode.contains("192") {
            expectedKeyLen = kCCKeySizeAES192
        } else {
            expectedKeyLen = kCCKeySizeAES128
        }

        var normalizedKey = key
        if normalizedKey.count < expectedKeyLen {
            normalizedKey.append(contentsOf: repeatElement(0, count: expectedKeyLen - normalizedKey.count))
        } else if normalizedKey.count > expectedKeyLen {
            normalizedKey = Array(normalizedKey.prefix(expectedKeyLen))
        }

        var normalizedIV = iv
        if normalizedIV.count < kCCBlockSizeAES128 {
            normalizedIV.append(contentsOf: repeatElement(0, count: kCCBlockSizeAES128 - normalizedIV.count))
        }

        let outCapacity = data.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var outLength: size_t = 0

        let status = normalizedKey.withUnsafeBytes { keyPtr in
            normalizedIV.withUnsafeBytes { ivPtr in
                data.withUnsafeBytes { dataPtr in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        options,
                        keyPtr.baseAddress,
                        expectedKeyLen,
                        mode.contains("ecb") ? nil : ivPtr.baseAddress,
                        dataPtr.baseAddress,
                        data.count,
                        &outBytes,
                        outCapacity,
                        &outLength
                    )
                }
            }
        }

        guard status == kCCSuccess else { return nil }
        return Array(outBytes.prefix(outLength))
    }

    private static func rsaEncrypt(data: Data, pemPublicKey: String) -> Data? {
        let cleaned = pemPublicKey
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("-----") }
            .joined()
        guard let derData = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else {
            return nil
        }

        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ]

        var error: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(derData as CFData, attrs as CFDictionary, &error) else {
            return nil
        }

        let cipher = SecKeyCreateEncryptedData(secKey, .rsaEncryptionPKCS1, data as CFData, &error)
        return cipher as Data?
    }
}
