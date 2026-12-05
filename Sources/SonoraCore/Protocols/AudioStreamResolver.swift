import Foundation

public protocol AudioStreamResolver: Sendable {
    var id: String { get }
    var supportedSources: [String: [AudioQuality]] { get }

    func canResolve(track: Track) -> Bool
    func availableQualities(for track: Track) -> [AudioQuality]
    func resolveStream(
        for track: Track,
        preferredQuality: AudioQuality,
        allowFallback: Bool
    ) async throws -> ResolvedAudioStream
}
