import SonoraCore
import SonoraPlugins
import SwiftUI

struct SearchDiscoverView: View {
    @Bindable var appState: AppState
    @FocusState private var isSearchFocused: Bool
    @State private var selectedTab: String = "all"

    var body: some View {
        let trimmedQuery = appState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeLX = appState.installedPlugins.first(where: { $0.kind == .lxCustomSource && $0.isEnabled && $0.isPrimaryStreamSource })
            ?? appState.installedPlugins.first(where: { $0.kind == .lxCustomSource && $0.isEnabled })

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header: Bold Apple Music title + compact Liquid Glass source pill
                HStack(alignment: .center, spacing: 12) {
                    Text("搜索")
                        .font(.system(size: 30, weight: .bold))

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
                            Label("导入在线音源", systemImage: "puzzlepiece.extension")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .sonoraGlassCapsule(interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Single Unified Liquid Glass Search Capsule
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isSearchFocused ? appState.themeManager.accentColor : .secondary)

                    TextField("搜索歌曲、艺人、专辑（支持本地与在线平台）", text: $appState.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .focused($isSearchFocused)
                        .onSubmit {
                            appState.scheduleSearch(immediate: true)
                        }
                        .onChange(of: appState.searchQuery) { _, newValue in
                            if !newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                                appState.scheduleSearch(immediate: false)
                            } else {
                                appState.scheduleSearch(immediate: true)
                            }
                        }

                    if !appState.searchQuery.isEmpty {
                        Button {
                            appState.searchQuery = ""
                            appState.scheduleSearch(immediate: true)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("清空搜索")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .sonoraGlassCapsule(interactive: true)

                // Platform & Result Filter Pills in Liquid Glass Container
                ScrollView(.horizontal, showsIndicators: false) {
                    SonoraGlassContainer(spacing: 8) {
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
                        .padding(.vertical, 2)
                        .padding(.horizontal, 2)
                    }
                }

                // Onboarding hint when no LX source is installed yet
                if trimmedQuery.isEmpty && activeLX == nil {
                    HStack(spacing: 12) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(appState.themeManager.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("尚未启用在线音乐源")
                                .font(.subheadline.weight(.semibold))
                            Text("导入并启用 LX 自定义源 (.js) 后，即可检索网易云 / QQ / 酷我 / 酷狗 / 咪咕歌曲并切换多档无损音质。")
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
                    .padding(14)
                    .sonoraGlassCard(cornerRadius: 14)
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
                            Text("右键曲目或点击底部悬浮胶囊音质徽章可切换音质")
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

                // Empty State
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
            .padding(.horizontal, 26)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
        .contentMargins(.bottom, 96, for: .scrollContent)
        .onChange(of: appState.searchFocusNonce) { _, _ in
            isSearchFocused = true
        }
        .task {
            if appState.localSearchResults.isEmpty && appState.searchQuery.isEmpty {
                appState.localSearchResults = appState.allTracks
            }
            if appState.searchQuery.isEmpty {
                isSearchFocused = true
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
                .padding(.horizontal, 13)
                .padding(.vertical, 6.5)
                .foregroundStyle(active ? .white : .primary)
                .sonoraGlassCapsule(
                    tint: active ? appState.themeManager.accentColor : nil,
                    interactive: true
                )
        }
        .buttonStyle(.plain)
    }
}
