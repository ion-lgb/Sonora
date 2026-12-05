import Foundation

public protocol MusicCatalogProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    var capabilities: CatalogCapabilities { get }

    func search(query: String, page: Int, limit: Int) async throws -> SearchResultPage
    func fetchPlaylist(id: String) async throws -> PlaylistDetail
    func fetchLyric(for track: Track) async throws -> LyricPayload?
}
