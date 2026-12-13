import SonoraCore
import SwiftUI

struct SettingsView: View {
    @Bindable var appState: AppState

    private let themeColumns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 4)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("偏好设置")
                    .font(.system(size: 28, weight: .bold))
                    .padding(.top, 4)

                // MARK: - Appearance / Theme
                settingsSection("外观主题") {
                    LazyVGrid(columns: themeColumns, spacing: 12) {
                        ForEach(SonoraThemeID.allCases) { theme in
                            themeCard(theme)
                        }
                    }
                }

                // MARK: - Playback & Audio Quality
                settingsSection("播放与音质") {
                    groupedCard {
                        settingsRow("在线默认首选音质") {
                            Picker(
                                "首选音质",
                                selection: Binding(
                                    get: { appState.qualityPreference.preferredQuality },
                                    set: { newQ in
                                        var pref = appState.qualityPreference
                                        pref.preferredQuality = newQ
                                        appState.updateQualityPreference(pref)
                                    }
                                )
                            ) {
                                ForEach(AudioQuality.selectableOnlineTiers, id: \.self) { q in
                                    Text(q.displayName).tag(q)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 195)
                        }

                        rowDivider

                        settingsRow(
                            "首选音质不可用时自动降级",
                            subtitle: "当前音质解析失败时自动切换至下一可用档位"
                        ) {
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { appState.qualityPreference.allowAutomaticFallback },
                                    set: { allow in
                                        var pref = appState.qualityPreference
                                        pref.allowAutomaticFallback = allow
                                        appState.updateQualityPreference(pref)
                                    }
                                )
                            )
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                        }
                    }
                }

                // MARK: - Local Watched Folders
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("本地音乐目录")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !appState.watchedFolders.isEmpty {
                            Button("重新扫描") {
                                Task { await appState.rescanAllFolders() }
                            }
                            .font(.caption)
                            .buttonStyle(.plain)
                            .foregroundStyle(appState.themeManager.accentColor)
                            .disabled(appState.isScanning)
                        }
                    }
                    .padding(.horizontal, 2)

                    groupedCard {
                        if appState.watchedFolders.isEmpty {
                            HStack(spacing: 12) {
                                Image(systemName: "folder.badge.plus")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.secondary)
                                Text("尚未添加本地音乐文件夹")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("添加文件夹") {
                                    appState.promptAndAddMusicFolder()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(appState.themeManager.accentColor)
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                        } else {
                            ForEach(Array(appState.watchedFolders.enumerated()), id: \.element.id) { idx, folder in
                                if idx > 0 {
                                    rowDivider
                                }
                                HStack(spacing: 10) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(appState.themeManager.accentColor)
                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(URL(fileURLWithPath: folder.path).lastPathComponent)
                                            .font(.system(size: 13, weight: .medium))
                                            .lineLimit(1)
                                        Text("\(folder.path) · \(folder.trackCount) 首")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer(minLength: 10)
                                    Button {
                                        Task { await appState.scanMusicFolder(URL(fileURLWithPath: folder.path)) }
                                    } label: {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("重新扫描此目录")

                                    Button(role: .destructive) {
                                        Task { await appState.removeWatchedFolder(folder) }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(.red.opacity(0.85))
                                    }
                                    .buttonStyle(.plain)
                                    .help("移除此目录")
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                            }

                            rowDivider

                            HStack {
                                Spacer()
                                Button {
                                    appState.promptAndAddMusicFolder()
                                } label: {
                                    Label("添加文件夹", systemImage: "plus")
                                        .font(.system(size: 12.5, weight: .medium))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(appState.themeManager.accentColor)
                                Spacer()
                            }
                            .padding(.vertical, 9)
                        }
                    }
                }

                // MARK: - Desktop & Menu Bar Lyrics
                settingsSection("歌词显示") {
                    groupedCard {
                        settingsRow("桌面悬浮歌词") {
                            Toggle("", isOn: Bindable(appState).showDesktopLyrics)
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .controlSize(.small)
                        }

                        rowDivider

                        settingsRow("锁定桌面歌词（鼠标穿透）") {
                            Toggle("", isOn: Bindable(appState).desktopLyricsLocked)
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .controlSize(.small)
                        }

                        rowDivider

                        settingsRow("桌面歌词显示双语翻译") {
                            Toggle("", isOn: Bindable(appState).desktopLyricsShowTranslation)
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .controlSize(.small)
                        }

                        rowDivider

                        settingsRow("菜单栏实时滚动歌词") {
                            Toggle("", isOn: Bindable(appState).showMenuBarLyrics)
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .controlSize(.small)
                        }

                        rowDivider

                        settingsRow("桌面歌词字号") {
                            HStack(spacing: 10) {
                                Slider(value: Bindable(appState).desktopLyricsFontSize, in: 16...38, step: 1)
                                    .frame(width: 170)
                                    .tint(appState.themeManager.accentColor)
                                Text("\(Int(appState.desktopLyricsFontSize)) pt")
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 36, alignment: .trailing)
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .contentMargins(.bottom, 96, for: .scrollContent)
    }

    // MARK: - Settings Primitives

    private func settingsSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)
            content()
        }
    }

    private func groupedCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(appState.themeManager.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(appState.themeManager.subtleStroke, lineWidth: 0.6)
        )
    }

    private func settingsRow<Control: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5))
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 16)
            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var rowDivider: some View {
        Divider()
            .opacity(0.55)
            .padding(.leading, 14)
    }

    // MARK: - Theme Card

    @ViewBuilder
    private func themeCard(_ theme: SonoraThemeID) -> some View {
        let isSelected = appState.themeManager.selectedTheme == theme
        Button {
            appState.setTheme(theme)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    themeSwatch(for: theme)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(appState.themeManager.accentColor)
                    }
                }
                Text(theme.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(theme.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(appState.themeManager.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected ? appState.themeManager.accentColor : appState.themeManager.subtleStroke,
                        lineWidth: isSelected ? 1.8 : 0.6
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func themeSwatch(for theme: SonoraThemeID) -> some View {
        let colors: [Color]
        switch theme {
        case .appleMusicNative:
            colors = [ThemeManager.appleMusicRose, Color.primary.opacity(0.15), Color.secondary.opacity(0.2)]
        case .obsidianStudio:
            colors = [Color(red: 0.08, green: 0.09, blue: 0.1), Color(red: 0.98, green: 0.24, blue: 0.32), Color(red: 0.2, green: 0.22, blue: 0.26)]
        case .porcelainDaylight:
            colors = [Color(red: 0.98, green: 0.97, blue: 0.95), ThemeManager.appleMusicRose, Color(red: 0.88, green: 0.86, blue: 0.82)]
        case .dynamicAlbumAura:
            colors = [appState.themeManager.auraPalette.primary, appState.themeManager.auraPalette.secondary, appState.themeManager.auraPalette.accent]
        }

        return HStack(spacing: -5) {
            ForEach(0..<colors.count, id: \.self) { i in
                Circle()
                    .fill(colors[i])
                    .frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8))
            }
        }
    }
}
