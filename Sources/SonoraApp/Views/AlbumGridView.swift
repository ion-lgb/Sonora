import SonoraCore
import SwiftUI

struct AlbumGridView: View {
    @Bindable var appState: AppState
    let title: String
    let albums: [AlbumGroup]

    private let columns = [
        GridItem(.adaptive(minimum: 170, maximum: 210), spacing: 22, alignment: .top)
    ]

    var body: some View {
        if let selected = appState.selectedAlbum {
            AlbumDetailView(appState: appState, album: selected)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title)
                            .font(.system(size: 28, weight: .bold))
                        Spacer()
                        Text("\(albums.count) 张专辑")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)

                    if albums.isEmpty {
                        emptyLibraryView
                    } else {
                        LazyVGrid(columns: columns, spacing: 24) {
                            ForEach(albums) { album in
                                AlbumCardView(appState: appState, album: album)
                            }
                        }
                    }
                }
                .padding(24)
            }
            .contentMargins(.bottom, 96, for: .scrollContent)
        }
    }

    private var emptyLibraryView: some View {
        VStack(spacing: 14) {
            Image(systemName: "opticaldisc")
                .font(.system(size: 48))
                .foregroundStyle(.secondary.opacity(0.6))
            Text("资料库暂无专辑")
                .font(.title3.weight(.semibold))
            Text("导入包含 FLAC、APE、DSF、MP3 或 CUE 分轨的本地音乐文件夹，或前往搜索与插件页面在线听歌。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 12) {
                Button("导入本地音乐文件夹") {
                    appState.promptAndAddMusicFolder()
                }
                .buttonStyle(.borderedProminent)
                .tint(appState.themeManager.accentColor)

                Button("前往音乐源插件") {
                    appState.selectedDestination = .plugins
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 72)
    }
}

private struct AlbumCardView: View {
    @Bindable var appState: AppState
    let album: AlbumGroup
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        ArtworkThumbView(
                            artworkPath: album.artworkPath,
                            artworkURL: album.artworkURL,
                            size: geo.size.width,
                            cornerRadius: 10
                        )
                    }
                }
                .shadow(color: .black.opacity(isHovered ? 0.25 : 0.14), radius: isHovered ? 12 : 6, y: 4)
                .overlay(alignment: .bottomLeading) {
                    if isHovered {
                        Button {
                            if let first = album.tracks.first {
                                appState.play(track: first, in: album.tracks)
                            }
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(appState.themeManager.accentColor.opacity(0.92)))
                                .shadow(radius: 6)
                        }
                        .buttonStyle(.plain)
                        .padding(10)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                }
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isHovered = hovering
                    }
                }
                .onTapGesture {
                    appState.selectedAlbum = album
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(album.album)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(album.albumArtist)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if album.maxQualityBadge.contains("Lossless") || album.maxQualityBadge.contains("DSD") {
                        Image(systemName: "waveform")
                            .font(.system(size: 9))
                            .foregroundStyle(appState.themeManager.accentColor)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct AlbumDetailView: View {
    @Bindable var appState: AppState
    let album: AlbumGroup

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Button {
                    appState.selectedAlbum = nil
                } label: {
                    Label("返回专辑列表", systemImage: "chevron.left")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(appState.themeManager.accentColor)

                HStack(alignment: .bottom, spacing: 24) {
                    ArtworkThumbView(
                        artworkPath: album.artworkPath,
                        artworkURL: album.artworkURL,
                        size: 210,
                        cornerRadius: 12
                    )
                    .shadow(color: .black.opacity(0.22), radius: 16, y: 8)

                    VStack(alignment: .leading, spacing: 10) {
                        Text(album.album)
                            .font(.system(size: 28, weight: .bold))
                        Text(album.albumArtist)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(appState.themeManager.accentColor)

                        HStack(spacing: 10) {
                            if let year = album.year {
                                Text("\(year)年")
                            }
                            Text("\(album.tracks.count) 首曲目")
                            QualityBadgePill(
                                label: album.maxQualityBadge,
                                isLossless: album.maxQualityBadge.contains("Lossless") || album.maxQualityBadge.contains("DSD"),
                                isHiRes: album.maxQualityBadge.contains("Hi-Res") || album.maxQualityBadge.contains("DSD"),
                                accent: appState.themeManager.accentColor
                            )
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                        HStack(spacing: 12) {
                            Button {
                                if let first = album.tracks.first {
                                    appState.isShuffle = false
                                    appState.play(track: first, in: album.tracks)
                                }
                            } label: {
                                Label("播放", systemImage: "play.fill")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(appState.themeManager.accentColor)

                            Button {
                                if let random = album.tracks.randomElement() {
                                    appState.isShuffle = true
                                    appState.play(track: random, in: album.tracks)
                                }
                            } label: {
                                Label("随机播放", systemImage: "shuffle")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.top, 6)
                    }
                    Spacer()
                }

                Divider()

                TrackTableListView(appState: appState, tracks: album.tracks, showAlbumColumn: false)
            }
            .padding(24)
        }
        .contentMargins(.bottom, 96, for: .scrollContent)
    }
}
