import SonoraCore
import SwiftUI

struct SidebarView: View {
    @Bindable var appState: AppState
    @State private var showNewPlaylistAlert = false
    @State private var newPlaylistName = ""
    @State private var importShareInput = ""
    @State private var importPlatform: String = "auto"
    @State private var importAutoSync = true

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
                        HStack(spacing: 5) {
                            Text(playlist.name)
                                .lineLimit(1)
                            Spacer()
                            if appState.syncingPlaylistIDs.contains(playlist.id) {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.75)
                            } else if playlist.trackCount > 0 {
                                Text("\(playlist.trackCount)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: playlist.isRemoteSynced ? "music.note.list" : "music.note.list")
                            .foregroundStyle(appState.themeManager.accentColor)
                    }
                    .tag(SidebarDestination.playlist(playlist.id))
                    .contextMenu {
                        if playlist.isRemoteSynced {
                            Button {
                                Task { await appState.syncRemotePlaylist(id: playlist.id, force: true, silent: false) }
                            } label: {
                                Label("立即同步歌单", systemImage: "arrow.triangle.2.circlepath")
                            }

                            Button {
                                Task { await appState.setPlaylistAutoSync(id: playlist.id, enabled: !playlist.autoSync) }
                            } label: {
                                Label(
                                    playlist.autoSync ? "关闭自动更新" : "开启自动更新",
                                    systemImage: playlist.autoSync ? "bolt.slash" : "bolt"
                                )
                            }

                            Divider()
                        }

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
                    .help("新建本地播放列表")
                }
            }

            Section("扩展与设置") {
                Label {
                    HStack {
                        Text("音乐源")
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
                sidebarRow("偏好设置", icon: "gearshape", tag: .settings)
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
                        title: "导入歌单",
                        systemImage: "link.badge.plus",
                        accent: appState.themeManager.accentColor,
                        helpText: "粘贴网易云、QQ 音乐、酷我、酷狗、咪咕歌单分享链接导入并自动同步"
                    ) {
                        appState.playlistImportError = nil
                        importShareInput = ""
                        importPlatform = "auto"
                        importAutoSync = true
                        appState.showImportPlaylistSheet = true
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
        .sheet(isPresented: $appState.showImportPlaylistSheet) {
            importRemotePlaylistSheet
        }
        .onChange(of: appState.showImportPlaylistSheet) { _, isPresented in
            if isPresented {
                appState.playlistImportError = nil
                importShareInput = ""
                importPlatform = "auto"
                importAutoSync = true
            }
        }
    }

    private var importRemotePlaylistSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("导入在线歌单")
                .font(.headline)

            Text("粘贴网易云、QQ 音乐、酷我、酷狗或咪咕的歌单分享链接（可直接粘贴整段分享文案或短链）。")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("https://music.163.com/playlist?id=... 或完整分享文案", text: $importShareInput, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 12) {
                Text("平台识别")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                Picker("平台识别", selection: $importPlatform) {
                    Text("自动识别链接").tag("auto")
                    Text("网易云音乐").tag("wy")
                    Text("QQ 音乐").tag("tx")
                    Text("酷我音乐").tag("kw")
                    Text("酷狗音乐").tag("kg")
                    Text("咪咕音乐").tag("mg")
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 150)

                Spacer()

                Toggle("自动同步更新", isOn: $importAutoSync)
                    .font(.system(size: 12.5))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("启动应用、打开歌单或后台定时自动同步平台新增曲目")
            }

            if let err = appState.playlistImportError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            HStack {
                if appState.isImportingRemotePlaylist {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在解析链接并拉取曲目...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") {
                    appState.showImportPlaylistSheet = false
                }
                .keyboardShortcut(.cancelAction)

                Button("导入歌单") {
                    Task {
                        let pref = importPlatform == "auto" ? nil : importPlatform
                        if await appState.importRemotePlaylist(
                            shareInput: importShareInput,
                            preferredPlatform: pref,
                            autoSync: importAutoSync
                        ) != nil {
                            importShareInput = ""
                            appState.showImportPlaylistSheet = false
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(appState.themeManager.accentColor)
                .disabled(
                    appState.isImportingRemotePlaylist
                    || importShareInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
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
