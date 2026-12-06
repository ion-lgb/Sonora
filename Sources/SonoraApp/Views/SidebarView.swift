import SonoraCore
import SwiftUI

struct SidebarView: View {
    @Bindable var appState: AppState
    @FocusState private var isSearchFocused: Bool
    @State private var showNewPlaylistAlert = false
    @State private var newPlaylistName = ""

    var body: some View {
        VStack(spacing: 0) {
            // Top inset reserves space for macOS traffic lights while keeping sidebar vibrancy full-bleed
            Color.clear
                .frame(height: 36)

            // Single unified Apple Music-style sidebar search field
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSearchFocused ? appState.themeManager.accentColor : .secondary)

                TextField("搜索歌曲、艺人、专辑", text: $appState.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($isSearchFocused)
                    .onSubmit {
                        appState.selectedDestination = .search
                        appState.scheduleSearch(immediate: true)
                    }
                    .onChange(of: appState.searchQuery) { _, newValue in
                        if !newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                            appState.selectedDestination = .search
                            appState.scheduleSearch(immediate: false)
                        } else if appState.selectedDestination == .search {
                            appState.scheduleSearch(immediate: true)
                        }
                    }

                if appState.isSearchingRemote {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                } else if !appState.searchQuery.isEmpty {
                    Button {
                        appState.searchQuery = ""
                        appState.scheduleSearch(immediate: true)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("清空搜索")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isSearchFocused ? 0.08 : 0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isSearchFocused
                            ? appState.themeManager.accentColor.opacity(0.65)
                            : Color.primary.opacity(0.08),
                        lineWidth: isSearchFocused ? 1.2 : 0.6
                    )
            )
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 10)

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
            .contentMargins(.top, 6, for: .scrollContent)

            // Refined bottom import footer with hairline separator and balanced dual actions
            VStack(spacing: 8) {
                if appState.isScanning, let progress = appState.scanProgress {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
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
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.055))
                    )
                }

                HStack(spacing: 8) {
                    SidebarFooterButton(
                        title: "导入音乐",
                        systemImage: "folder.badge.plus",
                        accent: appState.themeManager.accentColor,
                        helpText: "扫描本地无损音乐与 CUE 文件夹 (⌘O)"
                    ) {
                        appState.promptAndAddMusicFolder()
                    }

                    SidebarFooterButton(
                        title: "导入音源",
                        systemImage: "puzzlepiece.extension",
                        accent: appState.themeManager.accentColor,
                        helpText: "导入 .js 音乐源脚本 (⇧⌘I)"
                    ) {
                        appState.promptAndInstallPlugin()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(appState.themeManager.subtleStroke)
                    .frame(height: 0.5)
            }
        }
        .background(
            Group {
                if appState.themeManager.usesVibrancySidebar {
                    VisualEffectView(material: .sidebar, blendingMode: .behindWindow)
                } else {
                    Color(red: 0.11, green: 0.115, blue: 0.13)
                }
            }
            .ignoresSafeArea(.all, edges: .top)
        )
        .onChange(of: appState.searchFocusNonce) { _, _ in
            isSearchFocused = true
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

private struct SidebarFooterButton: View {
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
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.10 : 0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isHovered ? 0.14 : 0.07), lineWidth: 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}
