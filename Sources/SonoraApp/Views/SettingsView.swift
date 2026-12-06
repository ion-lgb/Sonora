import SonoraCore
import SwiftUI

struct SettingsView: View {
    @Bindable var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("外观与偏好设置")
                    .font(.system(size: 28, weight: .bold))
                    .padding(.top, 4)

                // Theme Studio
                VStack(alignment: .leading, spacing: 12) {
                    Text("界面主题")
                        .font(.headline)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                        ForEach(SonoraThemeID.allCases) { theme in
                            themeCard(theme)
                        }
                    }
                }

                Divider()

                // Playback & Audio Quality Preferences
                VStack(alignment: .leading, spacing: 12) {
                    Text("播放与音质偏好")
                        .font(.headline)

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("在线源默认首选音质")
                                .font(.subheadline)
                            Spacer()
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
                                ForEach([AudioQuality.master, .atmosPlus, .atmos, .hiRes, .hiRes24Bit, .losslessFlac, .high320, .standard128], id: \.self) { q in
                                    Text(q.displayName).tag(q)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 220)
                        }

                        Toggle(
                            "首选音质不可用时自动降级到下一可用档位",
                            isOn: Binding(
                                get: { appState.qualityPreference.allowAutomaticFallback },
                                set: { allow in
                                    var pref = appState.qualityPreference
                                    pref.allowAutomaticFallback = allow
                                    appState.updateQualityPreference(pref)
                                }
                            )
                        )
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(appState.themeManager.cardBackground))
                }

                Divider()

                // Local Watched Folders
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("本地音乐目录管理")
                            .font(.headline)
                        Spacer()
                        Button("重新扫描全部") {
                            Task { await appState.rescanAllFolders() }
                        }
                        .disabled(appState.watchedFolders.isEmpty || appState.isScanning)

                        Button("添加文件夹") {
                            appState.promptAndAddMusicFolder()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appState.themeManager.accentColor)
                    }

                    if appState.watchedFolders.isEmpty {
                        Text("尚未添加任何本地音乐目录。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(appState.watchedFolders) { folder in
                                HStack {
                                    Image(systemName: "folder.fill")
                                        .foregroundStyle(appState.themeManager.accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(folder.path)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        Text("\(folder.trackCount) 首曲目")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("重新扫描") {
                                        Task { await appState.scanMusicFolder(URL(fileURLWithPath: folder.path)) }
                                    }
                                    .font(.caption)
                                    Button("移除", role: .destructive) {
                                        Task { await appState.removeWatchedFolder(folder) }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                }
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 10).fill(appState.themeManager.cardBackground))
                            }
                        }
                    }
                }

                Divider()

                // Desktop & Menu Bar Lyrics
                VStack(alignment: .leading, spacing: 12) {
                    Text("歌词与菜单栏控制")
                        .font(.headline)

                    VStack(spacing: 12) {
                        Toggle("显示桌面悬浮歌词", isOn: Bindable(appState).showDesktopLyrics)
                        Toggle("锁定桌面歌词（鼠标穿透）", isOn: Bindable(appState).desktopLyricsLocked)
                        Toggle("桌面歌词显示双语翻译", isOn: Bindable(appState).desktopLyricsShowTranslation)
                        Toggle("菜单栏显示实时滚动歌词", isOn: Bindable(appState).showMenuBarLyrics)

                        HStack {
                            Text("桌面歌词字号：\(Int(appState.desktopLyricsFontSize)) pt")
                                .font(.subheadline)
                            Slider(value: Bindable(appState).desktopLyricsFontSize, in: 16...38, step: 1)
                                .frame(width: 220)
                                .tint(appState.themeManager.accentColor)
                            Spacer()
                        }
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(appState.themeManager.cardBackground))
                }
            }
            .padding(24)
        }
        .contentMargins(.bottom, 96, for: .scrollContent)
    }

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
                            .foregroundStyle(appState.themeManager.accentColor)
                    }
                }
                Text(theme.displayName)
                    .font(.subheadline.weight(.semibold))
                Text(theme.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(appState.themeManager.cardBackground))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? appState.themeManager.accentColor : appState.themeManager.subtleStroke, lineWidth: isSelected ? 2 : 0.8)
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

        return HStack(spacing: -6) {
            ForEach(0..<colors.count, id: \.self) { i in
                Circle()
                    .fill(colors[i])
                    .frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.4), lineWidth: 1))
            }
        }
    }
}
