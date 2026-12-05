import SonoraCore
import SwiftUI

struct TopPlayerToolbarView: View {
    @Bindable var appState: AppState
    @State private var isHoveringLCD = false
    @State private var isDraggingScrubber = false
    @State private var dragProgress: Double = 0

    var body: some View {
        HStack(spacing: 14) {
            // Left: Compact Apple Music Transport Controls
            HStack(spacing: 14) {
                Button(action: { appState.isShuffle.toggle() }) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(appState.isShuffle ? appState.themeManager.accentColor : .secondary)
                }
                .help("随机播放")

                Button(action: { appState.previousTrack() }) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 15))
                }
                .help("上一首")

                Button(action: { appState.togglePlayPause() }) {
                    Image(systemName: appState.playbackState == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 19))
                        .frame(width: 22, height: 22)
                }
                .help("播放 / 暂停 (空格)")

                Button(action: { appState.nextTrack() }) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15))
                }
                .help("下一首")

                Button(action: { appState.repeatMode = appState.repeatMode.next }) {
                    Image(systemName: appState.repeatMode.systemImage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(appState.repeatMode == .off ? Color.secondary : appState.themeManager.accentColor)
                }
                .help("循环模式")
            }
            .buttonStyle(.plain)
            .padding(.leading, 4)

            Spacer(minLength: 8)

            // Center: Signature Apple Music LCD Now Playing Capsule
            lcdCapsule
                .frame(minWidth: 320, maxWidth: 480)

            Spacer(minLength: 8)

            // Right: Volume, EQ, Desktop Lyrics, Immersive Lyrics, Queue
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: appState.volume <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { Double(appState.volume) },
                            set: { appState.updateVolume(Float($0)) }
                        ),
                        in: 0...1
                    )
                    .frame(width: 78)
                    .controlSize(.mini)
                    .tint(.secondary)
                }

                Button(action: { appState.showEqualizerPopover.toggle() }) {
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(appState.equalizerState.isEnabled ? appState.themeManager.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("10 段均衡器与实时频谱")
                .popover(isPresented: $appState.showEqualizerPopover, arrowEdge: .bottom) {
                    EqualizerPopoverView(appState: appState)
                }

                Button(action: { appState.showDesktopLyrics.toggle() }) {
                    Image(systemName: "captions.bubble")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(appState.showDesktopLyrics ? appState.themeManager.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("桌面悬浮歌词")

                Button(action: {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                        appState.showImmersiveLyrics.toggle()
                    }
                }) {
                    Image(systemName: appState.showImmersiveLyrics ? "quote.bubble.fill" : "quote.bubble")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(appState.showImmersiveLyrics ? appState.themeManager.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("沉浸歌词视图")

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        appState.showQueueDrawer.toggle()
                    }
                }) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(appState.showQueueDrawer ? appState.themeManager.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("待播清单")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .background(
            VisualEffectView(material: .headerView, blendingMode: .withinWindow)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(appState.themeManager.subtleStroke).frame(height: 0.5)
                }
        )
    }

    @ViewBuilder
    private var lcdCapsule: some View {
        let track = appState.currentTrack
        let displayProgress: Double = {
            if isDraggingScrubber { return dragProgress }
            guard appState.duration > 0 else { return 0 }
            return min(1, max(0, appState.currentTime / appState.duration))
        }()

        ZStack(alignment: .bottom) {
            HStack(spacing: 10) {
                // Album artwork thumbnail (clicking opens Immersive Lyrics)
                Button {
                    if track != nil {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                            appState.showImmersiveLyrics.toggle()
                        }
                    }
                } label: {
                    ArtworkThumbView(
                        artworkPath: track?.artworkPath,
                        artworkURL: track?.artworkURL,
                        size: 36,
                        cornerRadius: 5
                    )
                }
                .buttonStyle(.plain)

                if let track {
                    VStack(spacing: 1) {
                        HStack(spacing: 6) {
                            Text(track.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                            if appState.playbackState == .loading {
                                ProgressView().controlSize(.mini)
                            }
                        }

                        if isHoveringLCD || isDraggingScrubber {
                            HStack {
                                Text(Track.formatTime(isDraggingScrubber ? dragProgress * appState.duration : appState.currentTime))
                                Spacer()
                                Text(track.artist + " — " + track.album)
                                    .lineLimit(1)
                                Spacer()
                                Text("-" + Track.formatTime(max(0, appState.duration - (isDraggingScrubber ? dragProgress * appState.duration : appState.currentTime))))
                            }
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                        } else {
                            Text("\(track.artist) — \(track.album)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // Interactive Lossless / Quality Badge
                    HStack(spacing: 6) {
                        if appState.playbackState == .playing {
                            MiniAnimatedEQBars(isPlaying: true, accent: appState.themeManager.accentColor)
                        }

                        Button {
                            appState.showQualityPopover.toggle()
                        } label: {
                            HStack(spacing: 3) {
                                if appState.isSwitchingQuality {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    QualityBadgePill(
                                        label: activeQualityBadgeLabel(for: track),
                                        isLossless: isCurrentLossless(for: track),
                                        isHiRes: isCurrentHiRes(for: track),
                                        accent: appState.themeManager.accentColor
                                    )
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .help("点击查看音频规格或切换第三方源音质")
                        .popover(isPresented: $appState.showQualityPopover, arrowEdge: .bottom) {
                            QualityPickerPopover(appState: appState)
                        }
                    }
                    .padding(.trailing, 4)
                } else {
                    Spacer()
                    Image(systemName: "apple.logo")
                        .opacity(0)
                    VStack(spacing: 1) {
                        Text("Sonora")
                            .font(.system(size: 13, weight: .semibold))
                        Text("导入本地无损或音乐源开始聆听")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            // Hairline interactive scrubber along the bottom edge of the LCD capsule
            if track != nil {
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.10))
                            .frame(height: isHoveringLCD || isDraggingScrubber ? 4 : 2)
                        Rectangle()
                            .fill(appState.themeManager.accentColor)
                            .frame(width: w * displayProgress, height: isHoveringLCD || isDraggingScrubber ? 4 : 2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                isDraggingScrubber = true
                                dragProgress = min(1, max(0, value.location.x / w))
                            }
                            .onEnded { value in
                                let finalProgress = min(1, max(0, value.location.x / w))
                                isDraggingScrubber = false
                                appState.seek(to: finalProgress * appState.duration)
                            }
                    )
                }
                .frame(height: 8)
            }
        }
        .frame(height: 42)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(appState.themeManager.subtleStroke, lineWidth: 0.7)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHoveringLCD = hovering
            }
        }
    }

    private func activeQualityBadgeLabel(for track: Track) -> String {
        if !appState.formatInfo.codec.isEmpty {
            return appState.formatInfo.formattedBadge
        }
        return appState.currentPlayingQuality?.shortBadge ?? track.primaryQualityBadge
    }

    private func isCurrentLossless(for track: Track) -> Bool {
        if !appState.formatInfo.codec.isEmpty {
            return appState.formatInfo.isLossless
        }
        return appState.currentPlayingQuality?.isLossless ?? track.formatInfo.isLossless
    }

    private func isCurrentHiRes(for track: Track) -> Bool {
        if !appState.formatInfo.codec.isEmpty {
            return appState.formatInfo.isHiRes
        }
        return appState.currentPlayingQuality?.isHiRes ?? track.formatInfo.isHiRes
    }
}
