import SonoraCore
import SonoraPlugins
import SwiftUI

/// Apple Music-inspired Liquid Glass Home screen showcasing public online playlists across major platforms.
struct DiscoverHomeView: View {
    @Bindable var appState: AppState

    private let gridColumns = [
        GridItem(.adaptive(minimum: 168, maximum: 210), spacing: 20, alignment: .top)
    ]

    var body: some View {
        if let selected = appState.selectedRemotePlaylist {
            playlistDetailView(selected)
        } else {
            playlistPlazaView
        }
    }

    // MARK: - Online Playlist Plaza (歌单广场)

    private var playlistPlazaView: some View {
        let activeLX = appState.installedPlugins.first(where: { $0.kind == .lxCustomSource && $0.isEnabled && $0.isPrimaryStreamSource })
            ?? appState.installedPlugins.first(where: { $0.kind == .lxCustomSource && $0.isEnabled })

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Header: Bold "主页" + Compact Source Status Pill + Refresh
                HStack(alignment: .center, spacing: 12) {
                    Text("主页")
                        .font(.system(size: 28, weight: .bold))

                    if appState.isLoadingHomePlaylists {
                        ProgressView()
                            .controlSize(.small)
                    }

                    Spacer()

                    if let activeLX {
                        Button {
                            appState.selectedDestination = .plugins
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 7, height: 7)
                                Text(compactSourceTitle(activeLX.metadata.name))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .sonoraGlassCapsule(interactive: true)
                        }
                        .buttonStyle(.plain)
                        .help("已关联播放音源：\(activeLX.metadata.name)\n点击管理音源插件")
                    } else {
                        Button {
                            appState.selectedDestination = .plugins
                        } label: {
                            Label("导入音源以播放", systemImage: "puzzlepiece.extension")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .sonoraGlassCapsule(interactive: true)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        appState.playlistImportError = nil
                        appState.showImportPlaylistSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "link.badge.plus")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(appState.themeManager.accentColor)
                            Text("导入歌单")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .sonoraGlassCapsule(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .help("粘贴分享链接导入在线歌单并开启自动同步")

                    Button {
                        Task { await appState.loadHomePlaylists(forceRefresh: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .sonoraGlassCircle(interactive: true)
                    }
                    .buttonStyle(.plain)
                    .help("刷新当前平台歌单")
                }

                // Platform Switcher Pills (Liquid Glass)
                ScrollView(.horizontal, showsIndicators: false) {
                    SonoraGlassContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach(appState.homeAvailablePlatforms, id: \.self) { platformKey in
                                let active = appState.homePlatform == platformKey
                                Button {
                                    appState.selectHomePlatform(platformKey)
                                } label: {
                                    Text(LXPlatformInfo.displayName(for: platformKey))
                                        .font(.system(size: 13, weight: .semibold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .foregroundStyle(active ? .white : .primary)
                                        .sonoraGlassCapsule(
                                            tint: active ? appState.themeManager.accentColor : nil,
                                            interactive: true
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                        .padding(.horizontal, 2)
                    }
                }

                // Category / Tag Sub-Filter Strip
                let tags = appState.homeTagOptions
                if tags.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(tags) { tag in
                                let selected = appState.homeSelectedTag == tag.value
                                Button {
                                    appState.selectHomeTag(tag.value)
                                } label: {
                                    Text(tag.name)
                                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule()
                                                .fill(selected ? appState.themeManager.accentColor.opacity(0.15) : Color.primary.opacity(0.055))
                                        )
                                        .foregroundStyle(selected ? appState.themeManager.accentColor : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Section Title
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(LXPlatformInfo.displayName(for: appState.homePlatform))精选歌单")
                        .font(.title3.weight(.bold))
                    if let activeTag = tags.first(where: { $0.value == appState.homeSelectedTag }) {
                        Text(activeTag.name)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !appState.homePlaylists.isEmpty {
                        Text("点击封面查看曲目 · 悬停一键播放")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.top, 2)

                // Playlist Grid / Loading / Empty State
                if appState.homePlaylists.isEmpty && appState.isLoadingHomePlaylists {
                    LazyVGrid(columns: gridColumns, spacing: 24) {
                        ForEach(0..<12, id: \.self) { _ in
                            playlistSkeletonCard
                        }
                    }
                } else if appState.homePlaylists.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 38, weight: .light))
                            .foregroundStyle(.secondary.opacity(0.55))
                        Text("暂时无法加载该平台歌单")
                            .font(.headline)
                        Text("请检查网络连接，或点击右上角刷新 / 切换其他音乐平台。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("重新加载") {
                            Task { await appState.loadHomePlaylists(forceRefresh: true) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appState.themeManager.accentColor)
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 68)
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 24) {
                        ForEach(appState.homePlaylists) { playlist in
                            RemotePlaylistCard(
                                playlist: playlist,
                                accent: appState.themeManager.accentColor,
                                onOpen: { appState.openRemotePlaylist(playlist) },
                                onPlay: { appState.playRemotePlaylistImmediately(playlist) }
                            )
                        }
                    }

                    if appState.homeHasMore {
                        HStack {
                            Spacer()
                            Button {
                                Task { await appState.loadMoreHomePlaylists() }
                            } label: {
                                HStack(spacing: 8) {
                                    if appState.isLoadingHomePlaylists {
                                        ProgressView().controlSize(.mini)
                                    }
                                    Text(appState.isLoadingHomePlaylists ? "加载中..." : "加载更多歌单")
                                        .font(.system(size: 13, weight: .semibold))
                                }
                                .padding(.horizontal, 22)
                                .padding(.vertical, 9)
                                .sonoraGlassCapsule(interactive: true)
                            }
                            .buttonStyle(.plain)
                            .disabled(appState.isLoadingHomePlaylists)
                            Spacer()
                        }
                        .padding(.top, 8)
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .contentMargins(.bottom, 96, for: .scrollContent)
        .task {
            if appState.homePlaylists.isEmpty && !appState.isLoadingHomePlaylists {
                await appState.loadHomePlaylists(forceRefresh: false)
            }
        }
    }

    // MARK: - Playlist Detail View (歌单详情页)

    private func playlistDetailView(_ basePlaylist: RemotePlaylist) -> some View {
        let playlist = appState.selectedRemotePlaylistDetail?.playlist ?? basePlaylist
        let tracks = appState.selectedRemotePlaylistDetail?.tracks ?? []

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Back bar
                HStack(spacing: 12) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            appState.selectedRemotePlaylist = nil
                            appState.selectedRemotePlaylistDetail = nil
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .semibold))
                            Text("返回歌单广场")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .sonoraGlassCapsule(interactive: true)
                    }
                    .buttonStyle(.plain)

                    Text(LXPlatformInfo.displayName(for: playlist.sourceKey))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(appState.themeManager.accentColor.opacity(0.14)))
                        .foregroundStyle(appState.themeManager.accentColor)

                    Spacer()
                }

                // Hero Playlist Header (Apple Music macOS Playlist Detail Layout)
                HStack(alignment: .bottom, spacing: 24) {
                    ArtworkThumbView(
                        artworkPath: nil,
                        artworkURL: playlist.coverURL,
                        size: 210,
                        cornerRadius: 14
                    )
                    .shadow(color: .black.opacity(0.22), radius: 22, y: 10)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(playlist.title)
                            .font(.system(size: 26, weight: .bold))
                            .lineLimit(2)

                        HStack(spacing: 10) {
                            if !playlist.creator.isEmpty {
                                Text(playlist.creator)
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(appState.themeManager.accentColor)
                            }
                            if !playlist.playCountText.isEmpty {
                                Text("· 播放 \(playlist.playCountText)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            if let count = playlist.trackCount, count > 0 {
                                Text("· \(count) 首歌曲")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if !playlist.descriptionText.isEmpty {
                            Text(playlist.descriptionText)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .padding(.top, 2)
                        }

                        HStack(spacing: 10) {
                            Button {
                                if let first = tracks.first {
                                    appState.play(track: first, in: tracks)
                                }
                            } label: {
                                Label("播放全部", systemImage: "play.fill")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 8.5)
                                    .background(Capsule().fill(appState.themeManager.accentColor))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                            .disabled(tracks.isEmpty)

                            Button {
                                if !tracks.isEmpty {
                                    appState.isShuffle = true
                                    let shuffled = tracks.shuffled()
                                    appState.play(track: shuffled[0], in: shuffled)
                                }
                            } label: {
                                Label("随机播放", systemImage: "shuffle")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 8.5)
                                    .sonoraGlassCapsule(interactive: true)
                            }
                            .buttonStyle(.plain)
                            .disabled(tracks.isEmpty)

                            let isSaved = appState.isRemotePlaylistSaved(playlist)
                            Button {
                                Task {
                                    await appState.toggleSaveRemotePlaylist(playlist, prefetchedTracks: tracks)
                                }
                            } label: {
                                Label(isSaved ? "已收藏歌单" : "收藏歌单", systemImage: isSaved ? "heart.fill" : "heart")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(isSaved ? appState.themeManager.accentColor : .primary)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8.5)
                                    .sonoraGlassCapsule(interactive: true)
                            }
                            .buttonStyle(.plain)
                            .help(isSaved ? "已加入侧边栏播放列表并自动同步，点击取消收藏" : "收藏到侧边栏播放列表并自动同步更新")
                        }
                        .padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Tracklist
                if appState.isLoadingRemotePlaylistDetail {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在加载歌单曲目列表...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 56)
                } else if tracks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "music.note")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.secondary.opacity(0.6))
                        Text("未能获取到该歌单的曲目列表")
                            .font(.headline)
                        Button("重试") {
                            appState.openRemotePlaylist(playlist)
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 56)
                } else {
                    TrackTableListView(
                        appState: appState,
                        tracks: tracks,
                        showAlbumColumn: true,
                        showSourceBadge: true
                    )
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .contentMargins(.bottom, 96, for: .scrollContent)
    }

    private var playlistSkeletonCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .aspectRatio(1, contentMode: .fit)
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.primary.opacity(0.06))
                .frame(height: 14)
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.primary.opacity(0.04))
                .frame(width: 90, height: 11)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func compactSourceTitle(_ raw: String) -> String {
        if let bracketIdx = raw.firstIndex(of: "[") {
            let trimmed = raw[..<bracketIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return raw
    }
}

// MARK: - Playlist Cover Card

private struct RemotePlaylistCard: View {
    let playlist: RemotePlaylist
    let accent: Color
    let onOpen: () -> Void
    let onPlay: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        ArtworkThumbView(
                            artworkPath: nil,
                            artworkURL: playlist.coverURL,
                            size: geo.size.width,
                            cornerRadius: 12
                        )
                    }
                }
                .shadow(color: .black.opacity(isHovered ? 0.24 : 0.12), radius: isHovered ? 16 : 8, y: isHovered ? 8 : 4)
                .overlay(alignment: .topTrailing) {
                    if !playlist.playCountText.isEmpty {
                        HStack(spacing: 3) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 8.5, weight: .bold))
                            Text(playlist.playCountText)
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(Color.black.opacity(0.48))
                        )
                        .padding(8)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isHovered {
                        Button(action: onPlay) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(accent.opacity(0.92)))
                                .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
                        }
                        .buttonStyle(.plain)
                        .help("立即播放该歌单")
                        .padding(10)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                }
                .scaleEffect(isHovered ? 1.02 : 1.0)
                .animation(.spring(response: 0.26, dampingFraction: 0.8), value: isHovered)

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                if !playlist.creator.isEmpty {
                    Text(playlist.creator)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
    }
}
