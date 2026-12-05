import SonoraCore
import SwiftUI

struct QueueDrawerView: View {
    @Bindable var appState: AppState
    @State private var tab: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $tab) {
                    Text("待播清单").tag(0)
                    Text("历史记录").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if tab == 0 && !appState.upNextTracks.isEmpty {
                    Button("清空") {
                        appState.clearUpNext()
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(appState.themeManager.accentColor)
                }
            }
            .padding(12)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if tab == 0 {
                        if let current = appState.currentTrack {
                            Text("正在播放")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.top, 8)

                            queueRow(track: current, isCurrent: true, queueIndex: appState.currentQueueIndex)
                        }

                        if !appState.upNextTracks.isEmpty {
                            Text("接下来播放 (\(appState.upNextTracks.count))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.top, 10)

                            let startIdx = (appState.currentQueueIndex ?? 0) + 1
                            ForEach(Array(appState.upNextTracks.enumerated()), id: \.offset) { offset, track in
                                queueRow(track: track, isCurrent: false, queueIndex: startIdx + offset)
                            }
                        } else if appState.currentTrack == nil {
                            emptyText("队列为空，双击任意歌曲即可开始播放")
                        }
                    } else {
                        if appState.recentlyPlayed.isEmpty {
                            emptyText("暂无播放历史记录")
                        } else {
                            ForEach(appState.recentlyPlayed) { entry in
                                if let track = entry.track {
                                    Button {
                                        appState.play(track: track)
                                    } label: {
                                        HStack(spacing: 10) {
                                            ArtworkThumbView(
                                                artworkPath: track.artworkPath,
                                                artworkURL: track.artworkURL,
                                                size: 36,
                                                cornerRadius: 5
                                            )
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(track.title)
                                                    .font(.system(size: 12.5, weight: .medium))
                                                    .lineLimit(1)
                                                Text(track.artist)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            Text(track.displayDuration)
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 16)
            }
        }
        .frame(width: 295)
        .background(
            VisualEffectView(material: .sidebar, blendingMode: .withinWindow)
                .overlay(alignment: .leading) {
                    Rectangle().fill(appState.themeManager.subtleStroke).frame(width: 0.5)
                }
        )
    }

    @ViewBuilder
    private func queueRow(track: Track, isCurrent: Bool, queueIndex: Int?) -> some View {
        HStack(spacing: 10) {
            ArtworkThumbView(
                artworkPath: track.artworkPath,
                artworkURL: track.artworkURL,
                size: 36,
                cornerRadius: 5
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.system(size: 12.5, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(isCurrent ? appState.themeManager.accentColor : .primary)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if !isCurrent, let idx = queueIndex {
                Button {
                    appState.removeFromQueue(at: idx)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else if isCurrent {
                MiniAnimatedEQBars(isPlaying: appState.playbackState == .playing, accent: appState.themeManager.accentColor)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isCurrent ? appState.themeManager.accentColor.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            if !isCurrent, let idx = queueIndex {
                appState.playFromQueue(at: idx)
            }
        }
    }

    private func emptyText(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
            .padding(.horizontal, 16)
    }
}
