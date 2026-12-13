import SonoraCore
import SwiftUI

struct SidebarView: View {
    @Bindable var appState: AppState
    @State private var showNewPlaylistAlert = false
    @State private var newPlaylistName = ""

    var body: some View {
        List(selection: Binding(
            get: { appState.selectedDestination },
            set: { dest in
                appState.selectedDestination = dest
                appState.selectedAlbum = nil
                appState.selectedArtistName = nil
                appState.selectedRemotePlaylist = nil
                appState.selectedRemotePlaylistDetail = nil
                appState.showImmersiveLyrics = false
                if case .playlist(let id) = dest {
                    Task { await appState.loadPlaylistTracks(playlistId: id) }
                }
            }
        )) {
            Section {
                sidebarRow("搜索", icon: "magnifyingglass", tag: .search)
                sidebarRow("主页", icon: "house", tag: .home)
            }

            Section("资料库") {
                sidebarRow("最近添加", icon: "clock", tag: .recentlyAdded)
                sidebarRow("艺人", icon: "music.mic", tag: .artists)
                sidebarRow("专辑", icon: "square.stack", tag: .albums)
                sidebarRow("歌曲", icon: "music.note", tag: .songs)
                sidebarRow("无损与 CUE", icon: "hifispeaker", tag: .losslessAndCue)
            }

            Section {
                sidebarRow("我喜欢的音乐", icon: "heart.fill", tag: .favorites, iconTint: appState.themeManager.accentColor)
                ForEach(appState.playlists) { playlist in
                    Label {
                        HStack {
                            Text(playlist.name)
                                .lineLimit(1)
                            Spacer()
                            if playlist.trackCount > 0 {
                                Text("\(playlist.trackCount)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: "music.note.list")
                            .foregroundStyle(appState.themeManager.accentColor)
                    }
                    .tag(SidebarDestination.playlist(playlist.id))
                    .contextMenu {
                        Button("删除播放列表", role: .destructive) {
                            Task { await appState.deletePlaylist(playlist) }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("播放列表")
                    Spacer()
                    Button {
                        newPlaylistName = ""
                        showNewPlaylistAlert = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("新建播放列表")
                }
            }

            Section("扩展与设置") {
                Label {
                    HStack {
                        Text("音乐源插件")
                        Spacer()
                        if !appState.pluginUpdateAlerts.isEmpty {
                            Text("有更新")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(appState.themeManager.accentColor))
                                .foregroundStyle(.white)
                        }
                    }
                } icon: {
                    Image(systemName: "puzzlepiece.extension")
                        .foregroundStyle(appState.themeManager.accentColor)
                }
                .tag(SidebarDestination.plugins)
                sidebarRow("外观与偏好", icon: "gearshape", tag: .settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                if appState.isScanning, let progress = appState.scanProgress {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("扫描中 \(progress.scannedCount)/\(progress.totalCount)")
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .sonoraGlassCapsule()
                }

                HStack(spacing: 4) {
                    SidebarMinimalAction(
                        title: "导入音乐",
                        systemImage: "folder.badge.plus",
                        accent: appState.themeManager.accentColor,
                        helpText: "扫描本地无损与 CUE 文件夹 (⌘O)"
                    ) {
                        appState.promptAndAddMusicFolder()
                    }

                    SidebarMinimalAction(
                        title: "导入音源",
                        systemImage: "puzzlepiece.extension",
                        accent: appState.themeManager.accentColor,
                        helpText: "导入 .js 音乐源脚本 (⇧⌘I)"
                    ) {
                        appState.promptAndInstallPlugin()
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 10)
            .overlay(alignment: .top) {
                Divider().opacity(0.45)
            }
        }
        .alert("新建播放列表", isPresented: $showNewPlaylistAlert) {
            TextField("输入歌单名称", text: $newPlaylistName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                Task { await appState.createPlaylist(name: newPlaylistName) }
            }
        }
    }

    @ViewBuilder
    private func sidebarRow(
        _ title: String,
        icon: String,
        tag: SidebarDestination,
        iconTint: Color? = nil
    ) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(iconTint ?? appState.themeManager.accentColor)
        }
        .tag(tag)
    }
}

private struct SidebarMinimalAction: View {
    let title: String
    let systemImage: String
    let accent: Color
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(isHovered ? 0.08 : 0.0))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }
}
