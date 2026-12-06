import SonoraCore
import SwiftUI

struct SidebarView: View {
    @Bindable var appState: AppState
    @State private var showNewPlaylistAlert = false
    @State private var newPlaylistName = ""

    var body: some View {
        VStack(spacing: 0) {
            // Apple Music-style embedded rounded search field at top of sidebar
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索", text: $appState.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .onSubmit {
                        appState.selectedDestination = .search
                        appState.scheduleSearch(immediate: true)
                    }
                    .onChange(of: appState.searchQuery) { _, newValue in
                        if !newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                            appState.selectedDestination = .search
                            appState.scheduleSearch(immediate: false)
                        }
                    }
                if !appState.searchQuery.isEmpty {
                    Button {
                        appState.searchQuery = ""
                        appState.scheduleSearch(immediate: true)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.065))
            )
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            List(selection: Binding(
                get: { appState.selectedDestination },
                set: { dest in
                    appState.selectedDestination = dest
                    appState.selectedAlbum = nil
                    appState.selectedArtistName = nil
                    appState.showImmersiveLyrics = false
                    if case .playlist(let id) = dest {
                        Task { await appState.loadPlaylistTracks(playlistId: id) }
                    }
                }
            )) {
                Section("发现与在线") {
                    sidebarRow("在线与本地搜索", icon: "magnifyingglass", tag: .search)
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
                    sidebarRow("音乐源插件", icon: "puzzlepiece.extension", tag: .plugins)
                    sidebarRow("外观与偏好", icon: "gearshape", tag: .settings)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            // Bottom quick import status bar
            VStack(spacing: 6) {
                if appState.isScanning, let progress = appState.scanProgress {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            ProgressView().controlSize(.mini)
                            Text("正在扫描 \(progress.scannedCount)/\(progress.totalCount)")
                                .font(.caption2.weight(.medium))
                        }
                        Text(progress.currentFileName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                }

                HStack(spacing: 8) {
                    Button {
                        appState.promptAndAddMusicFolder()
                    } label: {
                        Label("导入音乐", systemImage: "folder.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        appState.promptAndInstallPlugin()
                    } label: {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("导入 .js 音乐源脚本")
                }
            }
            .padding(10)
        }
        .background(
            Group {
                if appState.themeManager.usesVibrancySidebar {
                    VisualEffectView(material: .sidebar, blendingMode: .behindWindow)
                } else {
                    Color(red: 0.11, green: 0.115, blue: 0.13)
                }
            }
        )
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
