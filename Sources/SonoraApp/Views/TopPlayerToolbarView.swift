import SonoraCore
import SwiftUI

/// Floating macOS 26/27 Liquid Glass Bottom Player Capsule (modeled after Apple Music Liquid Glass).
struct TopPlayerToolbarView: View {
    @Bindable var appState: AppState
    @State private var isHoveringPill = false
    @State private var isDraggingScrubber = false
    @State private var dragProgress: Double = 0
    @State private var showVolumePopover = false

    var body: some View {
        let track = appState.currentTrack
        let displayProgress: Double = {
            if isDraggingScrubber { return dragProgress }
            guard appState.duration > 0 else { return 0 }
            return min(1, max(0, appState.currentTime / appState.duration))
        }()

        SonoraGlassContainer(spacing: 12) {
            ZStack(alignment: .bottom) {
                HStack(spacing: 14) {
                    // Left: Transport Controls (mirrors Apple Music floating pill left cluster)
                    HStack(spacing: 13) {
                        Button(action: { appState.isShuffle.toggle() }) {
                            Image(systemName: "shuffle")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(appState.isShuffle ? appState.themeManager.accentColor : .secondary)
                        }
                        .help("随机播放")

                        Button(action: { appState.previousTrack() }) {
                            Image(systemName: "backward.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(.primary)
                        }
                        .help("上一首")

                        Button(action: { appState.togglePlayPause() }) {
                            Image(systemName: appState.playbackState == .playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 24, height: 24)
                        }
                        .help("播放 / 暂停 (空格)")

                        Button(action: { appState.nextTrack() }) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(.primary)
                        }
                        .help("下一首")

                        Button(action: { appState.repeatMode = appState.repeatMode.next }) {
                            Image(systemName: appState.repeatMode.systemImage)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(appState.repeatMode == .off ? Color.secondary : appState.themeManager.accentColor)
                        }
                        .help("循环模式")
                    }
                    .buttonStyle(.plain)

                    // Center: Now Playing Artwork, Metadata, Animated EQ & Quality Pill (or subtle Sonora watermark)
                    centerTrackInfo(track: track, displayProgress: displayProgress)
                        .frame(maxWidth: .infinity)

                    // Right: EQ, Desktop Lyrics, Immersive Lyrics, Queue, Volume (mirrors Apple Music pill right cluster)
                    HStack(spacing: 13) {
                        Button(action: { appState.showEqualizerPopover.toggle() }) {
                            Image(systemName: "slider.vertical.3")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(appState.equalizerState.isEnabled ? appState.themeManager.accentColor : .primary.opacity(0.82))
                        }
                        .help("10 段均衡器与实时频谱")
                        .popover(isPresented: $appState.showEqualizerPopover, arrowEdge: .top) {
                            EqualizerPopoverView(appState: appState)
                        }

                        Button(action: { appState.showDesktopLyrics.toggle() }) {
                            Image(systemName: "captions.bubble")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(appState.showDesktopLyrics ? appState.themeManager.accentColor : .primary.opacity(0.82))
                        }
                        .help("桌面悬浮歌词")

                        Button(action: {
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                                appState.showImmersiveLyrics.toggle()
                            }
                        }) {
                            Image(systemName: appState.showImmersiveLyrics ? "quote.bubble.fill" : "quote.bubble")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(appState.showImmersiveLyrics ? appState.themeManager.accentColor : .primary.opacity(0.82))
                        }
                        .help("沉浸歌词视图")

                        Button(action: {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                appState.showQueueDrawer.toggle()
                            }
                        }) {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(appState.showQueueDrawer ? appState.themeManager.accentColor : .primary.opacity(0.82))
                        }
                        .help("待播清单")

                        Button(action: { showVolumePopover.toggle() }) {
                            Image(systemName: volumeIconName)
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.85))
                                .frame(width: 18)
                        }
                        .help("音量")
                        .popover(isPresented: $showVolumePopover, arrowEdge: .top) {
                            HStack(spacing: 10) {
                                Image(systemName: "speaker.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Slider(
                                    value: Binding(
                                        get: { Double(appState.volume) },
                                        set: { appState.updateVolume(Float($0)) }
                                    ),
                                    in: 0...1
                                )
                                .frame(width: 130)
                                .tint(appState.themeManager.accentColor)
                                Image(systemName: "speaker.wave.3.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .frame(height: 58)

                // Sleek inset progress scrubber along the bottom of the Liquid Glass capsule
                if track != nil {
                    GeometryReader { geo in
                        let w = max(1, geo.size.width)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.12))
                                .frame(height: isHoveringPill || isDraggingScrubber ? 4 : 2.5)
                            Capsule()
                                .fill(appState.themeManager.accentColor)
                                .frame(width: max(4, w * displayProgress), height: isHoveringPill || isDraggingScrubber ? 4 : 2.5)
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
                    .frame(height: 10)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 2)
                }
            }
            .frame(maxWidth: 740)
            .sonoraGlassCapsule(interactive: true)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.16)) {
                    isHoveringPill = hovering
                }
            }
        }
    }

    @ViewBuilder
    private func centerTrackInfo(track: Track?, displayProgress: Double) -> some View {
        if let track {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                        appState.showImmersiveLyrics.toggle()
                    }
                } label: {
                    ArtworkThumbView(
                        artworkPath: track.artworkPath,
                        artworkURL: track.artworkURL,
                        size: 38,
                        cornerRadius: 8
                    )
                }
                .buttonStyle(.plain)
                .help("展开沉浸歌词")

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        if appState.playbackState == .loading {
                            ProgressView().controlSize(.mini).scaleEffect(0.75)
                        }
                    }

                    if isHoveringPill || isDraggingScrubber {
                        let shownTime = isDraggingScrubber ? dragProgress * appState.duration : appState.currentTime
                        HStack(spacing: 6) {
                            Text(Track.formatTime(shownTime))
                            Text("·")
                            Text("\(track.artist) — \(track.album)")
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("-\(Track.formatTime(max(0, appState.duration - shownTime)))")
                        }
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    } else {
                        Text("\(track.artist) — \(track.album)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if appState.playbackState == .playing {
                    MiniAnimatedEQBars(isPlaying: true, accent: appState.themeManager.accentColor)
                }

                Button {
                    appState.showQualityPopover.toggle()
                } label: {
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
                .buttonStyle(.plain)
                .help("点击查看音频规格或切换第三方源音质")
                .popover(isPresented: $appState.showQualityPopover, arrowEdge: .top) {
                    QualityPickerPopover(appState: appState)
                }
            }
            .padding(.horizontal, 6)
        } else {
            // Signature subtle centered brand mark when idle (mirrors Apple Music floating glass bar)
            HStack(spacing: 6) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.45))
                Text("Sonora")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.45))
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var volumeIconName: String {
        if appState.volume <= 0.01 { return "speaker.slash.fill" }
        if appState.volume < 0.35 { return "speaker.wave.1.fill" }
        if appState.volume < 0.72 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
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
