import SonoraCore
import SwiftUI

struct QualityPickerPopover: View {
    @Bindable var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(badgeTitle)
                        .font(.headline)
                    if !appState.formatInfo.detailedLabel.isEmpty {
                        Text(appState.formatInfo.detailedLabel)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if appState.isSwitchingQuality {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "hifispeaker.fill")
                        .font(.title3)
                        .foregroundStyle(appState.themeManager.accentColor)
                }
            }

            Divider()

            if let track = appState.currentTrack {
                if track.isRemote {
                    let available = appState.availableQualitiesForCurrentTrack
                    if available.isEmpty {
                        Text("当前音源未声明其他可切换音质")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("切换第三方源音质（保留当前播放进度）")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        VStack(spacing: 4) {
                            ForEach(available.sorted(by: >), id: \.self) { quality in
                                Button {
                                    Task {
                                        await appState.switchQuality(to: quality)
                                    }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(quality.displayName)
                                                .font(.system(size: 13, weight: .medium))
                                            Text(quality.detailDescription)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if appState.currentPlayingQuality == quality {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(appState.themeManager.accentColor)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(appState.currentPlayingQuality == quality
                                                  ? appState.themeManager.accentColor.opacity(0.12)
                                                  : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(appState.isSwitchingQuality)
                            }
                        }

                        if available.count == 1 {
                            Text("该音源当前仅声明了此单一音质")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let err = appState.qualitySwitchError {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(.red)
                    }

                    Divider()

                    Toggle(
                        "所选音质不可用时自动降级",
                        isOn: Binding(
                            get: { appState.qualityPreference.allowAutomaticFallback },
                            set: { newVal in
                                var pref = appState.qualityPreference
                                pref.allowAutomaticFallback = newVal
                                appState.updateQualityPreference(pref)
                            }
                        )
                    )
                    .toggleStyle(.switch)
                    .controlSize(.small)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.sourceKind == .cue ? "本地 CUE 分轨无损直出" : "本地文件原生解码直出")
                            .font(.subheadline.weight(.medium))
                        Text("通过 FFmpeg + CoreAudio 32-bit 浮点高精度渲染引擎输出。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("暂无正在播放的曲目")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 290)
    }

    private var badgeTitle: String {
        if !appState.formatInfo.codec.isEmpty {
            return appState.formatInfo.formattedBadge
        }
        return appState.currentPlayingQuality?.shortBadge ?? "音频规格"
    }
}
