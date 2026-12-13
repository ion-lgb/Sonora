import SonoraCore
import SwiftUI

struct MainSplitView: View {
    @Bindable var appState: AppState
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        ZStack {
            // Keep NavigationSplitView permanently mounted so opening/closing Immersive Lyrics
            // never tears down the sidebar, playlist table, or scroll position (silky 120fps motion!)
            NavigationSplitView(columnVisibility: $columnVisibility) {
                SidebarView(appState: appState)
                    .navigationSplitViewColumnWidth(min: 204, ideal: 224, max: 268)
            } detail: {
                ZStack(alignment: .bottom) {
                    // Full-bleed scrolling content stage (extends cleanly to top edge and scrolls underneath bottom glass pill)
                    mainContentStage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea(.container, edges: .top)
                        .background(stageBackground.ignoresSafeArea())

                    // Floating Liquid Glass Queue Drawer (top-right card hovering above the player pill)
                    if appState.showQueueDrawer {
                        HStack {
                            Spacer()
                            QueueDrawerView(appState: appState)
                                .padding(.top, 14)
                                .padding(.trailing, 14)
                                .padding(.bottom, 86)
                        }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .zIndex(20)
                    }

                    // Signature Apple Music macOS Liquid Glass Floating Bottom Player Pill
                    VStack(spacing: 10) {
                        if let errorMsg = appState.playbackErrorMessage {
                            HStack(spacing: 10) {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .foregroundStyle(.white)
                                Text(errorMsg)
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                Spacer()
                                Button("关闭") {
                                    appState.playbackErrorMessage = nil
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(
                                Capsule()
                                    .fill(Color.red.opacity(0.92))
                                    .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
                            )
                            .frame(maxWidth: 520)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }

                        TopPlayerToolbarView(appState: appState)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                    .zIndex(30)
                }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            }
            .navigationSplitViewStyle(.balanced)
            .toolbarVisibility(appState.showImmersiveLyrics ? .hidden : .visible, for: .windowToolbar)
            .scaleEffect(appState.showImmersiveLyrics ? 0.965 : 1.0)
            .opacity(appState.showImmersiveLyrics ? 0.45 : 1.0)
            .allowsHitTesting(!appState.showImmersiveLyrics)
            .accessibilityHidden(appState.showImmersiveLyrics)

            // Full-window Apple Music Immersive Player glides smoothly up over the preserved workspace
            if appState.showImmersiveLyrics {
                ImmersiveLyricsView(appState: appState)
                    .ignoresSafeArea()
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .move(edge: .bottom).combined(with: .opacity)
                        )
                    )
                    .zIndex(100)
            }
        }
        .animation(.spring(response: 0.44, dampingFraction: 0.88), value: appState.showImmersiveLyrics)
    }

    @ViewBuilder
    private var stageBackground: some View {
        appState.themeManager.contentBackground
    }

    @ViewBuilder
    private var mainContentStage: some View {
        switch appState.selectedDestination {
        case .home:
            DiscoverHomeView(appState: appState)

        case .search:
            SearchDiscoverView(appState: appState)

        case .recentlyAdded:
            AlbumGridView(appState: appState, title: "最近添加", albums: appState.albums)

        case .albums:
            AlbumGridView(appState: appState, title: "专辑", albums: appState.albums)

        case .artists:
            artistsSplitStage

        case .songs:
            LibraryTracksView(
                appState: appState,
                title: "歌曲",
                subtitle: "共 \(appState.allTracks.count) 首本地与分轨音乐",
                tracks: appState.allTracks
            )

        case .losslessAndCue:
            LibraryTracksView(
                appState: appState,
                title: "无损与 CUE 分轨",
                subtitle: "FLAC / ALAC / APE / WAV / DSD / CUE 整轨拆分曲目",
                tracks: appState.losslessAndCueTracks
            )

        case .favorites:
            LibraryTracksView(
                appState: appState,
                title: "我喜欢的音乐",
                subtitle: "共 \(appState.favoriteTracks.count) 首收藏曲目",
                tracks: appState.favoriteTracks,
                showSourceBadge: true
            )

        case .playlist(let playlistId):
            let playlistObj = appState.playlists.first(where: { $0.id == playlistId })
            let playlistName = playlistObj?.name ?? "播放列表"
            LibraryTracksView(
                appState: appState,
                title: playlistName,
                subtitle: "共 \(appState.selectedPlaylistTracks.count) 首曲目",
                tracks: appState.selectedPlaylistTracks,
                showSourceBadge: true,
                playlist: playlistObj
            )

        case .plugins:
            PluginManagerView(appState: appState)

        case .settings:
            SettingsView(appState: appState)
        }
    }

    private var artistsSplitStage: some View {
        let artists = appState.artists
        let activeArtist = appState.selectedArtistName ?? artists.first?.name
        let tracks = artists.first(where: { $0.name == activeArtist })?.tracks ?? []

        return HStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    Text("艺人 (\(artists.count))")
                        .font(.headline)
                        .padding(.horizontal, 14)
                        .padding(.top, 20)
                        .padding(.bottom, 10)

                    ForEach(artists, id: \.name) { entry in
                        let selected = entry.name == activeArtist
                        Button {
                            appState.selectedArtistName = entry.name
                        } label: {
                            HStack {
                                Image(systemName: "music.mic")
                                    .font(.caption)
                                    .foregroundStyle(selected ? .white : appState.themeManager.accentColor)
                                Text(entry.name)
                                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(entry.tracks.count)")
                                    .font(.caption2)
                                    .opacity(0.7)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selected ? appState.themeManager.accentColor : Color.clear)
                            )
                            .foregroundStyle(selected ? .white : .primary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 8)
                    }
                }
            }
            .contentMargins(.bottom, 96, for: .scrollContent)
            .frame(width: 220)
            .overlay(alignment: .trailing) {
                Rectangle().fill(appState.themeManager.subtleStroke).frame(width: 0.5)
            }

            LibraryTracksView(
                appState: appState,
                title: activeArtist ?? "艺人",
                subtitle: tracks.isEmpty ? nil : "共 \(tracks.count) 首曲目",
                tracks: tracks
            )
        }
    }
}
