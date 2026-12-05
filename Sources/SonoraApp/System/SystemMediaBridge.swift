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

        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onPlay?() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onPause?() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onTogglePlayPause?() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onNext?() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.onPrevious?() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let targetTime = posEvent.positionTime
            Task { @MainActor in self?.onSeek?(targetTime) }
            return .success
        }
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
                    cachedMediaArtwork = MPMediaItemArtwork(boundsSize: size) { _ in
                        NSImage(data: artworkData) ?? NSImage(size: size)
                    }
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
}
