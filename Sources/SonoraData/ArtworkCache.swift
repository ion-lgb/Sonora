import Foundation
import CryptoKit

/// Disk-backed cache for extracted local album artwork and downloaded cover images.
public actor ArtworkCache {
    public let directoryURL: URL

    public init(directoryURL: URL? = nil) throws {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directoryURL = appSupport.appendingPathComponent("Sonora/ArtworkCache", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
    }

    /// Stores raw image bytes deduplicated by SHA-256 hash and returns the cached file path.
    public func store(data: Data, preferredExtension: String? = nil) throws -> String {
        let digest = SHA256.hash(data: data)
        let hashHex = digest.map { String(format: "%02x", $0) }.joined()
        let ext = preferredExtension ?? Self.detectExtension(from: data)
        let destination = directoryURL.appendingPathComponent("\(hashHex).\(ext)")
        if !FileManager.default.fileExists(atPath: destination.path) {
            try data.write(to: destination, options: .atomic)
        }
        return destination.path
    }

    /// Stores image data keyed by a logical string key (e.g. remote URL).
    public func cachedPath(forKey key: String, ext: String = "jpg") -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hashHex = digest.map { String(format: "%02x", $0) }.joined()
        return directoryURL.appendingPathComponent("\(hashHex).\(ext)")
    }

    public func fetchAndCache(url: URL) async -> String? {
        let targetURL = cachedPath(forKey: url.absoluteString)
        if FileManager.default.fileExists(atPath: targetURL.path) {
            return targetURL.path
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty else {
                return nil
            }
            let ext = Self.detectExtension(from: data)
            let finalURL = cachedPath(forKey: url.absoluteString, ext: ext)
            try data.write(to: finalURL, options: .atomic)
            return finalURL.path
        } catch {
            return nil
        }
    }

    public func clearCache() throws {
        let contents = try FileManager.default.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil)
        for url in contents {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func detectExtension(from data: Data) -> String {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            return "png"
        }
        if data.starts(with: [0x52, 0x49, 0x46, 0x46]) {
            return "webp"
        }
        return "jpg"
    }
}
