import SonoraCore
import SwiftUI

/// Floating macOS 26/27 Liquid Glass Bottom Player Capsule modeled pixel-for-pixel after Apple Music.
struct TopPlayerToolbarView: View {
    @Bindable var appState: AppState
    @State private var isHoveringPill = false
    @State private var isDraggingScrubber = false
    @State private var dragProgress: Double = 0
    @State private var showMorePopover = false
    @State private var showVolumePopover = false

    var body: some View {
        let track = appState.currentTrack
        let displayProgress: Double = {
            if isDraggingScrubber { return dragProgress }
            guard appState.duration > 0 else { return 0 }
            return min(1, max(0, appState.currentTime / appState.duration))
        }()

        SonoraGlassContainer(spacing: 12) {
            HStack(spacing: 16) {
                // Left: Refined Apple Music Transport Cluster (subtle shuffle/repeat, charcoal skip, bold play/pause)
                HStack(spacing: 12) {
                    Button(action: { appState.isShuffle.toggle() }) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(appState.isShuffle ? appState.themeManager.accentColor : .primary.opacity(0.38))
                    }
                    .help("随机播放")

                    Button(action: { appState.previousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 14.5))
                            .foregroundStyle(.primary.opacity(0.62))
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
                            .font(.system(size: 14.5))
                            .foregroundStyle(.primary.opacity(0.62))
                    }
                    .help("下一首")

                    Button(action: { appState.repeatMode = appState.repeatMode.next }) {
                        Image(systemName: appState.repeatMode.systemImage)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(appState.repeatMode == .off ? .primary.opacity(0.38) : appState.themeManager.accentColor)
                    }
                    .help("循环模式")
                }
                .buttonStyle(.plain)

                // Center: Artwork + Crisp Typography + Inset Scrubber + Frosted Quality Pill
                centerTrackInfo(track: track, displayProgress: displayProgress)
                    .frame(maxWidth: .infinity)

                // Right: Apple Music 4-Icon Minimal Cluster (··· More, Lyrics, Queue, Volume)
                HStack(spacing: 16) {
                    Button(action: { showMorePopover.toggle() }) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.primary.opacity(0.85))
                                .frame(width: 20, height: 20)
                            if appState.equalizerState.isEnabled || appState.showDesktopLyrics {
                                Circle()
                                    .fill(appState.themeManager.accentColor)
                                    .frame(width: 5, height: 5)
                                    .offset(x: 2, y: 1)
                            }
                        }
                    }
                    .help("均衡器、桌面歌词与更多控制")
                    .popover(isPresented: $showMorePopover, arrowEdge: .top) {
                        moreControlsPopover
                    }

                    Button(action: {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                            appState.showImmersiveLyrics.toggle()
                        }
                    }) {
                        Image(systemName: appState.showImmersiveLyrics ? "quote.bubble.fill" : "quote.bubble")
                            .font(.system(size: 15.5, weight: .medium))
                            .foregroundStyle(appState.showImmersiveLyrics ? appState.themeManager.accentColor : .primary.opacity(0.85))
                    }
                    .help("沉浸歌词视图 (⌘L)")

                    Button(action: {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            appState.showQueueDrawer.toggle()
                        }
                    }) {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 15.5, weight: .medium))
                            .foregroundStyle(appState.showQueueDrawer ? appState.themeManager.accentColor : .primary.opacity(0.85))
                    }
                    .help("待播清单")

                    Button(action: { showVolumePopover.toggle() }) {
                        Image(systemName: volumeIconName)
                            .font(.system(size: 15.5, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.82))
                            .frame(width: 20)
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
            .padding(.horizontal, 22)
            .frame(height: 54)
            .frame(maxWidth: 780)
            .sonoraGlassCapsule(interactive: true)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.16)) {
                    isHoveringPill = hovering
                }
            }
            .popover(isPresented: $appState.showEqualizerPopover, arrowEdge: .top) {
                EqualizerPopoverView(appState: appState)
            }
        }
    }

    @ViewBuilder
    private func centerTrackInfo(track: Track?, displayProgress: Double) -> some View {
        if let track {
            HStack(spacing: 11) {
                // Larger crisp 42x42 artwork thumbnail matching Apple Music
                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                        appState.showImmersiveLyrics.toggle()
                    }
                } label: {
                    ArtworkThumbView(
                        artworkPath: track.artworkPath,
                        artworkURL: track.artworkURL,
                        size: 40,
                        cornerRadius: 7
                    )
                }
                .buttonStyle(.plain)
                .help("展开沉浸歌词")

                // Title, Artist — Album, and sleek inset scrubber confined strictly to the track column
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if appState.playbackState == .loading {
                            ProgressView().controlSize(.mini).scaleEffect(0.72)
                        }
                    }

                    if isHoveringPill || isDraggingScrubber {
                        let shownTime = isDraggingScrubber ? dragProgress * appState.duration : appState.currentTime
                        HStack(spacing: 6) {
                            Text(Track.formatTime(shownTime))
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.primary.opacity(0.68))

                            // Interactive inline progress bar (pure glass perimeter stays completely untouched)
                            scrubberBar(progress: displayProgress, height: 4)

                            Text("-\(Track.formatTime(max(0, appState.duration - shownTime)))")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.primary.opacity(0.68))
                        }
                    } else {
                        Text("\(track.artist) — \(track.album)")
                            .font(.system(size: 12))
                            .foregroundStyle(.primary.opacity(0.72))
                            .lineLimit(1)

                        scrubberBar(progress: displayProgress, height: 2)
                            .padding(.top, 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Subtle frosted neutral quality pill (mirrors Apple Music's soft monochrome status pill)
                Button {
                    appState.showQualityPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        if appState.isSwitchingQuality {
                            ProgressView().controlSize(.mini).scaleEffect(0.72)
                        } else {
                            if isCurrentLossless(for: track) {
                                Image(systemName: "waveform")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            Text(compactQualityLabel(for: track))
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(.primary.opacity(0.68))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(0.085))
                    )
                }
                .buttonStyle(.plain)
                .help("点击查看音频规格或切换第三方源音质")
                .popover(isPresented: $appState.showQualityPopover, arrowEdge: .top) {
                    QualityPickerPopover(appState: appState)
                }
            }
        } else {
            // Subtle centered brand watermark when idle (matching Apple Music's centered logo)
            HStack(spacing: 6) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.38))
                Text("Sonora")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.38))
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func scrubberBar(progress: Double, height: CGFloat) -> some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: height)
                Capsule()
                    .fill(Color.primary.opacity(isHoveringPill || isDraggingScrubber ? 0.72 : 0.45))
                    .frame(width: max(height, w * progress), height: height)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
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
        .frame(height: max(8, height + 4))
    }

    private var moreControlsPopover: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let track = appState.currentTrack {
                let isFav = appState.isFavorite(track)
                Button {
                    showMorePopover = false
                    Task { await appState.toggleFavorite(track) }
                } label: {
                    Label(
                        isFav ? "取消喜欢" : "添加到我喜欢的音乐",
                        systemImage: isFav ? "heart.fill" : "heart"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 5)
                .padding(.horizontal, 8)

                Divider()
            }

            Button {
                showMorePopover = false
                appState.showEqualizerPopover = true
            } label: {
                HStack {
                    Label("10 段均衡器与频谱", systemImage: "slider.vertical.3")
                    Spacer()
                    if appState.equalizerState.isEnabled {
                        Text("已开启")
                            .font(.caption2)
                            .foregroundStyle(appState.themeManager.accentColor)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 5)
            .padding(.horizontal, 8)

            Button {
                appState.showDesktopLyrics.toggle()
            } label: {
                HStack {
                    Label("桌面悬浮歌词", systemImage: "captions.bubble")
                    Spacer()
                    if appState.showDesktopLyrics {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(appState.themeManager.accentColor)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 5)
            .padding(.horizontal, 8)

            if appState.showDesktopLyrics {
                Button {
                    appState.desktopLyricsLocked.toggle()
                } label: {
                    HStack {
                        Label(
                            appState.desktopLyricsLocked ? "解锁桌面歌词穿透" : "锁定桌面歌词穿透",
                            systemImage: appState.desktopLyricsLocked ? "lock.open" : "lock"
                        )
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 5)
                .padding(.horizontal, 8)
            }

            if appState.currentTrack != nil {
                Divider()
                Button {
                    showMorePopover = false
                    appState.showQualityPopover = true
                } label: {
                    Label("切换音质 / 查看规格", systemImage: "waveform")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 5)
                .padding(.horizontal, 8)
            }
        }
        .font(.system(size: 13))
        .padding(8)
        .frame(width: 224)
    }

    private var volumeIconName: String {
        if appState.volume <= 0.01 { return "speaker.slash.fill" }
        if appState.volume < 0.35 { return "speaker.wave.1.fill" }
        if appState.volume < 0.72 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func compactQualityLabel(for track: Track) -> String {
        if let q = appState.currentPlayingQuality {
            return q.shortBadge
        }
        if !appState.formatInfo.codec.isEmpty {
            return appState.formatInfo.isHiRes ? "Hi-Res" : (appState.formatInfo.isLossless ? "无损" : appState.formatInfo.codec.uppercased())
        }
        return track.primaryQualityBadge
    }

    private func isCurrentLossless(for track: Track) -> Bool {
        if !appState.formatInfo.codec.isEmpty {
            return appState.formatInfo.isLossless
        }
        return appState.currentPlayingQuality?.isLossless ?? track.formatInfo.isLossless
    }
}
