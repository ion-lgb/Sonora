import SonoraCore
import SonoraPlugins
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
                        Text("正在检索在线音乐平台...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Prominent Search Field
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索歌曲、歌手或专辑（回车立即全网检索）...", text: $appState.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .onSubmit {
                            appState.scheduleSearch(immediate: true)
                        }
                    if !appState.searchQuery.isEmpty {
                        Button {
                            appState.searchQuery = ""
                            appState.scheduleSearch(immediate: true)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)

                        Button("搜索") {
                            appState.scheduleSearch(immediate: true)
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

                // Active LX Source status banner
                let activeLX = appState.installedPlugins.first(where: { $0.kind == .lxCustomSource && $0.isEnabled && $0.isPrimaryStreamSource })
                    ?? appState.installedPlugins.first(where: { $0.kind == .lxCustomSource && $0.isEnabled })

                if let activeLX {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("已关联播放音源：\(activeLX.metadata.name)")
                                .font(.subheadline.weight(.semibold))
                            let names = appState.activeLXPlatforms.map { LXPlatformInfo.displayName(for: $0) }
                            Text("可搜索平台：\(names.isEmpty ? "请检查音源配置" : names.joined(separator: " · "))（点击顶部音质徽章或曲目右键可切换该源支持的全部音质）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.green.opacity(0.09))
                    )
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(appState.themeManager.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("尚未启用在线音乐源")
                                .font(.subheadline.weight(.semibold))
                            Text("导入并启用 LX 自定义源 (.js) 后，即可直接在线搜索网易云 / QQ / 酷我 / 酷狗 / 咪咕歌曲并畅听多音质无损流。")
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

                // Platform & Result Filter Pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterPill(id: "all", title: "全部平台")
                        filterPill(id: "local", title: "本地资料库 (\(appState.localSearchResults.count))")
                        ForEach(appState.activeLXPlatforms, id: \.self) { platformKey in
                            let name = LXPlatformInfo.displayName(for: platformKey)
                            let count = appState.remoteSearchPages
                                .first(where: { $0.tracks.first?.sourceKey == platformKey })?.tracks.count
                            let label = count.map { "\(name) (\($0))" } ?? name
                            filterPill(id: "platform:\(platformKey)", title: label)
                        }
                        ForEach(appState.remoteSearchPages, id: \.sourceName) { page in
                            let firstKey = page.tracks.first?.sourceKey ?? ""
                            if !appState.activeLXPlatforms.contains(firstKey) {
                                filterPill(id: "remote:\(page.sourceName)", title: "\(page.sourceName) (\(page.tracks.count))")
                            }
                        }
                    }
                }

                // Local Search Section
                if (selectedTab == "all" || selectedTab == "local") && !appState.localSearchResults.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("本地资料库")
                            .font(.title3.weight(.semibold))
                        TrackTableListView(appState: appState, tracks: appState.localSearchResults, showAlbumColumn: true)
                    }
                }

                // Remote Platform Results
                let filteredPages = appState.remoteSearchPages.filter { page in
                    if selectedTab == "all" { return true }
                    if selectedTab == "local" { return false }
                    if selectedTab.hasPrefix("platform:") {
                        let key = String(selectedTab.dropFirst("platform:".count))
                        return page.tracks.first?.sourceKey == key
                    }
                    return selectedTab == "remote:\(page.sourceName)"
                }

                ForEach(filteredPages, id: \.sourceName) { page in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(page.sourceName)
                                .font(.title3.weight(.semibold))
                            Text("共 \(page.tracks.count) 首")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("右键歌曲或点击顶部胶囊徽章可切换源支持的音质")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        TrackTableListView(
                            appState: appState,
                            tracks: page.tracks,
                            showAlbumColumn: true,
                            showSourceBadge: true
                        )
                    }
                }

                // Empty State when user searched something and got 0 hits
                if !appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                    !appState.isSearchingRemote &&
                    appState.localSearchResults.isEmpty &&
                    filteredPages.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary.opacity(0.6))
                        Text("未找到与“\(appState.searchQuery)”匹配的歌曲")
                            .font(.headline)
                        Text("可尝试更换关键词，或切换“全部平台”重新检索。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                }
            }
            .padding(24)
        }
        .task {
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
            if id.hasPrefix("platform:") {
                appState.selectedSearchPlatform = String(id.dropFirst("platform:".count))
                if !appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    appState.scheduleSearch(immediate: true)
                }
            } else if id == "all" {
                appState.selectedSearchPlatform = nil
                if !appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    appState.scheduleSearch(immediate: true)
                }
            }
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
