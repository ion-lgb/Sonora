import AppKit
import Foundation
@preconcurrency import MediaPlayer
import SonoraCore

@MainActor
public final class SystemMediaBridge {
    public var onPlay: (() -> Void)?
    public var onPause: (() -> Void)?
    public var onTogglePlayPause: (() -> Void)?
    public var onNext: (() -> Void)?
    public var onPrevious: (() -> Void)?
    public var onSeek: ((TimeInterval) -> Void)?

    private var commandsInstalled = false
    private var cachedArtworkTrackId: String?
    private var cachedMediaArtwork: MPMediaItemArtwork?

    public init() {}

    public func installCommandsIfNeeded() {
        guard !commandsInstalled else { return }
        commandsInstalled = true
        Self.installRemoteCommands(bridge: self)
    }

    public func updateNowPlaying(
        track: Track?,
        isPlaying: Bool,
        elapsedTime: TimeInterval,
        duration: TimeInterval,
        artworkImage: NSImage?
    ) {
        let center = MPNowPlayingInfoCenter.default()
        guard let track else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: max(duration, track.duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsedTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]

        if let artworkImage {
            if cachedArtworkTrackId != track.id || cachedMediaArtwork == nil {
                if let artworkData = artworkImage.tiffRepresentation {
                    let size = artworkImage.size
                    cachedMediaArtwork = Self.makeMediaArtwork(data: artworkData, size: size)
                    cachedArtworkTrackId = track.id
                }
            }
            if let cachedMediaArtwork {
                info[MPMediaItemPropertyArtwork] = cachedMediaArtwork
            }
        } else {
            cachedArtworkTrackId = nil
            cachedMediaArtwork = nil
        }

        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }

    // MARK: - Non-Isolated ObjC Callback Factories (Avoid Swift 6 MainActor queue assertion on MediaRemote background queues)

    private nonisolated static func makeMediaArtwork(data: Data, size: NSSize) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: size) { _ in
            NSImage(data: data) ?? NSImage(size: size)
        }
    }

    private nonisolated static func installRemoteCommands(bridge: SystemMediaBridge) {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true

        center.playCommand.addTarget { [weak bridge] _ in
            Task { @MainActor in bridge?.onPlay?() }
            return .success
        }
        center.pauseCommand.addTarget { [weak bridge] _ in
            Task { @MainActor in bridge?.onPause?() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak bridge] _ in
            Task { @MainActor in bridge?.onTogglePlayPause?() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak bridge] _ in
            Task { @MainActor in bridge?.onNext?() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak bridge] _ in
            Task { @MainActor in bridge?.onPrevious?() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak bridge] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let targetTime = posEvent.positionTime
            Task { @MainActor in bridge?.onSeek?(targetTime) }
            return .success
        }
    }
}
