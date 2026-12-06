import SonoraCore
import SonoraPlugins
import SwiftUI

struct SearchDiscoverView: View {
    @Bindable var appState: AppState
    @State private var selectedTab: String = "all"

    var body: some View {
        let trimmedQuery = appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeLX = appState.installedPlugins.first(where: { $0.kind == .lxCustomSource && $0.isEnabled && $0.isPrimaryStreamSource })
            ?? appState.installedPlugins.first(where: { $0.kind == .lxCustomSource && $0.isEnabled })

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Clean Apple Music-style Search Results Header (single search field lives in the sidebar)
                HStack(alignment: .center, spacing: 12) {
                    if trimmedQuery.isEmpty {
                        Text("探索与搜索")
                            .font(.system(size: 26, weight: .bold))
                    } else {
                        Text("“\(trimmedQuery)”")
                            .font(.system(size: 26, weight: .bold))
                            .lineLimit(1)
                    }

                    if appState.isSearchingRemote {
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
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .fill(Color.primary.opacity(0.055))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(appState.themeManager.subtleStroke, lineWidth: 0.6)
                            )
                        }
                        .buttonStyle(.plain)
                        .help("已关联播放音源：\(activeLX.metadata.name)\n点击管理音源插件")
                    } else {
                        Button {
                            appState.selectedDestination = .plugins
                        } label: {
                            Label("导入在线音源", systemImage: "puzzlepiece.extension")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if !trimmedQuery.isEmpty {
                        Button {
                            appState.scheduleSearch(immediate: true)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .background(
                                    Circle()
                                        .fill(Color.primary.opacity(0.055))
                                )
                        }
                        .buttonStyle(.plain)
                        .help("重新检索")
                    }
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

                // Onboarding hint when no query is active and no LX source is installed yet
                if trimmedQuery.isEmpty && activeLX == nil {
                    HStack(spacing: 12) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(appState.themeManager.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("尚未启用在线音乐源")
                                .font(.subheadline.weight(.semibold))
                            Text("导入并启用 LX 自定义源 (.js) 后，即可在左侧搜索栏（⌘F）一键检索网易云 / QQ / 酷我 / 酷狗 / 咪咕歌曲并切换多档无损音质。")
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

                // Empty query prompt when local library is also empty
                if trimmedQuery.isEmpty && appState.localSearchResults.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 36, weight: .light))
                            .foregroundStyle(.secondary.opacity(0.55))
                        Text("在左侧搜索栏输入歌名、艺人或专辑")
                            .font(.headline)
                        Text("按 ⌘F 可随时快速聚焦搜索，支持同时检索本地曲库与已启用的在线音乐平台。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("开始搜索 (⌘F)") {
                            appState.requestSearchFocus()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appState.themeManager.accentColor)
                        .controlSize(.regular)
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 56)
                }

                // Local Search Section
                if (selectedTab == "all" || selectedTab == "local") && !appState.localSearchResults.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("本地资料库")
                                .font(.title3.weight(.semibold))
                            Text("共 \(appState.localSearchResults.count) 首")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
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
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(page.sourceName)
                                .font(.title3.weight(.semibold))
                            Text("共 \(page.tracks.count) 首")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("右键曲目或点击顶部音质徽章可切换音质")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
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
                if !trimmedQuery.isEmpty &&
                    !appState.isSearchingRemote &&
                    appState.localSearchResults.isEmpty &&
                    filteredPages.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 34, weight: .light))
                            .foregroundStyle(.secondary.opacity(0.6))
                        Text("未找到与“\(trimmedQuery)”匹配的歌曲")
                            .font(.headline)
                        Text("可尝试更换关键词，或切换“全部平台”重新检索。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .task {
            if appState.localSearchResults.isEmpty && appState.searchQuery.isEmpty {
                appState.localSearchResults = appState.allTracks
            }
        }
    }

    private func compactSourceTitle(_ raw: String) -> String {
        if let bracketIdx = raw.firstIndex(of: "[") {
            let trimmed = raw[..<bracketIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return raw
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
