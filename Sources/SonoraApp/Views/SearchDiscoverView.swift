import SonoraCore
import SwiftUI

struct SearchDiscoverView: View {
    @Bindable var appState: AppState
    @State private var selectedTab: String = "all"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    Text("搜索与在线发现")
                        .font(.system(size: 28, weight: .bold))
                    Spacer()
                    if appState.isSearchingRemote {
                        ProgressView().controlSize(.small)
                        Text("正在检索已启用的音乐源...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Prominent Search Field
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索本地曲库或已导入的在线目录插件...", text: $appState.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .onSubmit {
                            Task { await appState.performSearch() }
                        }
                    if !appState.searchQuery.isEmpty {
                        Button("搜索") {
                            Task { await appState.performSearch() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appState.themeManager.accentColor)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(appState.themeManager.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(appState.themeManager.subtleStroke, lineWidth: 0.8)
                )

                // Source filter pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterPill(id: "all", title: "全部结果")
                        filterPill(id: "local", title: "本地资料库 (\(appState.localSearchResults.count))")
                        ForEach(appState.remoteSearchPages, id: \.sourceName) { page in
                            filterPill(id: "remote:\(page.sourceName)", title: "\(page.sourceName) (\(page.tracks.count))")
                        }
                    }
                }

                let hasCatalogPlugins = appState.installedPlugins.contains { $0.kind == .sonoraCatalog && $0.isEnabled }
                let hasLXPlugins = appState.installedPlugins.contains { $0.kind == .lxCustomSource && $0.isEnabled }

                if !hasCatalogPlugins || !hasLXPlugins {
                    HStack(spacing: 12) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(appState.themeManager.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("配置第三方在线音乐源")
                                .font(.subheadline.weight(.semibold))
                            Text("导入目录源插件可在线搜索歌曲，导入 LX 自定义源 (.js) 后即可解析在线无损音频流并自由切换音质。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("前往插件中心") {
                            appState.selectedDestination = .plugins
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(appState.themeManager.accentColor.opacity(0.08))
                    )
                }

                // Local Search Section
                if (selectedTab == "all" || selectedTab == "local") && !appState.localSearchResults.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("本地资料库")
                            .font(.title3.weight(.semibold))
                        TrackTableListView(appState: appState, tracks: appState.localSearchResults, showAlbumColumn: true)
                    }
                }

                // Remote Catalog Sections
                ForEach(appState.remoteSearchPages, id: \.sourceName) { page in
                    if selectedTab == "all" || selectedTab == "remote:\(page.sourceName)" {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(page.sourceName)
                                    .font(.title3.weight(.semibold))
                                Text("右键歌曲或点击顶部胶囊徽章可自由切换源支持的音质")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if page.tracks.isEmpty {
                                Text("该目录源未返回匹配结果")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else {
                                TrackTableListView(
                                    appState: appState,
                                    tracks: page.tracks,
                                    showAlbumColumn: true,
                                    showSourceBadge: true
                                )
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .task(id: appState.searchQuery) {
            if appState.localSearchResults.isEmpty && appState.searchQuery.isEmpty {
                appState.localSearchResults = appState.allTracks
            }
        }
    }

    @ViewBuilder
    private func filterPill(id: String, title: String) -> some View {
        let active = selectedTab == id
        Button {
            selectedTab = id
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(active ? appState.themeManager.accentColor : Color.primary.opacity(0.07))
                )
                .foregroundStyle(active ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}
