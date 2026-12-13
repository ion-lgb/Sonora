import AppKit
import SonoraCore
import SwiftUI

struct LibraryTracksView: View {
    @Bindable var appState: AppState
    let title: String
    let subtitle: String?
    let tracks: [Track]
    var showSourceBadge: Bool = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: 28, weight: .bold))
                        if let subtitle {
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if !tracks.isEmpty {
                        HStack(spacing: 10) {
                            Button {
                                if let first = tracks.first {
                                    appState.isShuffle = false
                                    appState.play(track: first, in: tracks)
                                }
                            } label: {
                                Label("全部播放", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(appState.themeManager.accentColor)

                            Button {
                                if let rnd = tracks.randomElement() {
                                    appState.isShuffle = true
                                    appState.play(track: rnd, in: tracks)
                                }
                            } label: {
                                Label("随机", systemImage: "shuffle")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(.top, 4)

                if tracks.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 42))
                            .foregroundStyle(.secondary.opacity(0.6))
                        Text("暂无曲目")
                            .font(.title3.weight(.semibold))
                        Text("点击左下角“导入音乐”扫描本地文件夹，或通过在线搜索发现并播放第三方源歌曲。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 64)
                } else {
                    TrackTableListView(appState: appState, tracks: tracks, showAlbumColumn: true, showSourceBadge: showSourceBadge)
                }
            }
            .padding(24)
        }
        .contentMargins(.bottom, 96, for: .scrollContent)
    }
}

struct TrackTableListView: View {
    @Bindable var appState: AppState
    let tracks: [Track]
    var showAlbumColumn: Bool = true
    var showSourceBadge: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            // Header row
            HStack(spacing: 12) {
                Text("歌曲")
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showAlbumColumn {
                    Text("专辑")
                        .frame(width: 210, alignment: .leading)
                }
                Text("音质")
                    .frame(width: 118, alignment: .leading)
                Text("时长")
                    .frame(width: 56, alignment: .trailing)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            Divider()

            LazyVStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    TrackRowView(
                        appState: appState,
                        track: track,
                        allTracksInView: tracks,
                        isAlternate: index % 2 == 1,
                        showAlbumColumn: showAlbumColumn,
                        showSourceBadge: showSourceBadge
                    )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct TrackRowView: View {
    @Bindable var appState: AppState
    let track: Track
    let allTracksInView: [Track]
    let isAlternate: Bool
    let showAlbumColumn: Bool
    let showSourceBadge: Bool

    @State private var isHovered = false

    private var isCurrent: Bool {
        appState.currentTrack?.id == track.id
    }

    var body: some View {
        HStack(spacing: 12) {
            // Cover + Title + Artist
            HStack(spacing: 10) {
                ZStack {
                    ArtworkThumbView(
                        artworkPath: track.artworkPath,
                        artworkURL: track.artworkURL,
                        size: 38,
                        cornerRadius: 5
                    )
                    if isCurrent || isHovered {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.black.opacity(0.45))
                            .frame(width: 38, height: 38)
                        if isCurrent && appState.playbackState == .playing {
                            MiniAnimatedEQBars(isPlaying: true, accent: .white)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .onTapGesture {
                    appState.play(track: track, in: allTracksInView)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.system(size: 13.5, weight: isCurrent ? .semibold : .medium))
                            .foregroundStyle(isCurrent ? appState.themeManager.accentColor : .primary)
                            .lineLimit(1)
                        if track.sourceKind == .cue {
                            Text("CUE")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.16)))
                                .foregroundStyle(.secondary)
                        }
                        if showSourceBadge && track.isRemote {
                            Text(track.sourceKey.uppercased())
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 3).fill(appState.themeManager.accentColor.opacity(0.15)))
                                .foregroundStyle(appState.themeManager.accentColor)
                        }
                    }
                    Text(track.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showAlbumColumn {
                Text(track.album)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 210, alignment: .leading)
            }

            // Quality Badge (reflects active third-party source's best supported quality for remote tracks)
            let remoteQualities = track.isRemote ? appState.availableQualitiesSync(for: track) : track.availableQualities
            let bestQuality = remoteQualities.max()
            let badgeText = track.isRemote ? (bestQuality?.shortBadge ?? track.sourceKey.uppercased()) : track.primaryQualityBadge
            let badgeLossless = track.formatInfo.isLossless || remoteQualities.contains(where: \.isLossless)
            let badgeHiRes = track.formatInfo.isHiRes || remoteQualities.contains(where: \.isHiRes)

            HStack(spacing: 6) {
                QualityBadgePill(
                    label: badgeText,
                    isLossless: badgeLossless,
                    isHiRes: badgeHiRes,
                    accent: appState.themeManager.accentColor
                )
            }
            .frame(width: 118, alignment: .leading)

            // Favorite heart + Duration
            let isFav = appState.isFavorite(track)
            HStack(spacing: 8) {
                if isHovered || isFav {
                    Button {
                        Task { await appState.toggleFavorite(track) }
                    } label: {
                        Image(systemName: isFav ? "heart.fill" : "heart")
                            .font(.system(size: 12))
                            .foregroundStyle(isFav ? appState.themeManager.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                Text(track.displayDuration)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 72, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    isCurrent
                    ? appState.themeManager.accentColor.opacity(0.09)
                    : (isHovered ? Color.primary.opacity(0.06) : (isAlternate ? Color.primary.opacity(0.025) : Color.clear))
                )
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) {
            appState.play(track: track, in: allTracksInView)
        }
        .contextMenu {
            Button {
                appState.play(track: track, in: allTracksInView)
            } label: {
                Label("立即播放", systemImage: "play.fill")
            }

            Button {
                appState.playNext(track: track)
            } label: {
                Label("下一首播放", systemImage: "text.insert")
            }

            // Dynamic per-source quality selector for third-party tracks!
            if track.isRemote {
                let qualities = appState.availableQualitiesSync(for: track)
                if !qualities.isEmpty {
                    Menu("选择音质播放") {
                        ForEach(qualities.sorted(by: >), id: \.self) { quality in
                            Button(quality.displayName) {
                                appState.play(track: track, in: allTracksInView, requestedQuality: quality)
                            }
                        }
                    }
                }
            }

            Divider()

            Button {
                Task { await appState.toggleFavorite(track) }
            } label: {
                let isFav = appState.isFavorite(track)
                Label(isFav ? "取消喜欢" : "我喜欢", systemImage: isFav ? "heart.slash" : "heart")
            }

            if !appState.playlists.isEmpty {
                Menu("添加到播放列表") {
                    ForEach(appState.playlists) { playlist in
                        Button(playlist.name) {
                            Task { await appState.addTrack(track, to: playlist) }
                        }
                    }
                }
            }

            if let path = track.filePath {
                Divider()
                Button("在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
        }
    }
}
