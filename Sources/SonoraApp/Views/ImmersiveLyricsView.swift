import SonoraCore
import SwiftUI

/// Full-window Apple Music macOS Liquid Glass Immersive Player (modeled after official Apple Music full-screen view).
struct ImmersiveLyricsView: View {
    private enum RightPaneMode {
        case lyrics
        case queue
    }

    @Bindable var appState: AppState
    @State private var rightMode: RightPaneMode = .lyrics
    @State private var hoveredLineId: String?
    @State private var isHoveringLyrics = false
    @State private var isHoveringProgress = false
    @State private var isDraggingProgress = false
    @State private var dragProgress: Double = 0
    @State private var showQualityPopover = false
    @State private var showMorePopover = false
    @State private var showEQPopover = false

    var body: some View {
        ZStack {
            fluidBackdrop

            // Main two-column stage
            HStack(spacing: 56) {
                leftPlayerColumn
                    .frame(width: 310)

                Group {
                    switch rightMode {
                    case .lyrics:
                        rightLyricsColumn
                    case .queue:
                        rightQueueColumn
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 68)
            .padding(.top, 56)
            .padding(.bottom, 52)

            // Top Chrome Bar: sleek 26pt pills aligned harmoniously alongside macOS traffic lights
            VStack {
                HStack(spacing: 12) {
                    // Left Liquid Glass Pill [ ⌄ | Desktop Lyrics ] — balanced height & spacing beside traffic lights
                    HStack(spacing: 2) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.24)) {
                                appState.showImmersiveLyrics = false
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                                .frame(width: 26, height: 22)
                                .contentShape(Capsule())
                        }
                        .help("收起歌词页 (⌘L)")

                        Rectangle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 0.5, height: 11)

                        Button {
                            appState.showDesktopLyrics.toggle()
                        } label: {
                            Image(systemName: appState.showDesktopLyrics ? "pip.fill" : "pip")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(appState.showDesktopLyrics ? ThemeManager.appleMusicRose : .white.opacity(0.88))
                                .frame(width: 26, height: 22)
                                .contentShape(Capsule())
                        }
                        .help("切换桌面悬浮歌词")
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 5)
                    .frame(height: 26)
                    .sonoraGlassCapsule(interactive: true, clear: true)
                    .padding(.leading, 86)

                    Spacer()

                    // Right Liquid Glass Volume Pill matching left pill height
                    HStack(spacing: 8) {
                        volumeScrubber
                            .frame(width: 88, height: 16)

                        Image(systemName: volumeIconName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 16)
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .sonoraGlassCapsule(interactive: true, clear: true)
                    .padding(.trailing, 16)
                }
                .padding(.top, 6)

                Spacer()

                // Bottom-Right Liquid Glass Mode Switcher Capsule [ (💬)  ☰ ] matching Apple Music
                HStack {
                    Spacer()

                    HStack(spacing: 6) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                rightMode = .lyrics
                            }
                        } label: {
                            Image(systemName: "quote.bubble.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(rightMode == .lyrics ? .black : .white.opacity(0.86))
                                .frame(width: 28, height: 28)
                                .background(
                                    Circle()
                                        .fill(rightMode == .lyrics ? Color.white : Color.clear)
                                )
                        }
                        .help("歌词")

                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                rightMode = .queue
                            }
                        } label: {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(rightMode == .queue ? .black : .white.opacity(0.86))
                                .frame(width: 28, height: 28)
                                .background(
                                    Circle()
                                        .fill(rightMode == .queue ? Color.white : Color.clear)
                                )
                        }
                        .help("待播清单")
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .sonoraGlassCapsule(interactive: true, clear: true)
                    .padding(.trailing, 18)
                    .padding(.bottom, 16)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .popover(isPresented: $showEQPopover) {
            EqualizerPopoverView(appState: appState)
        }
    }

    // MARK: - Ambient Fluid Backdrop

    private var fluidBackdrop: some View {
        let palette = appState.themeManager.auraPalette
        return ZStack {
            Color(red: 0.08, green: 0.07, blue: 0.09)

            TimelineView(.animation(minimumInterval: 0.06)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                ZStack {
                    Circle()
                        .fill(palette.primary.opacity(0.74))
                        .frame(width: 680, height: 680)
                        .offset(x: cos(t * 0.20) * 180 - 150, y: sin(t * 0.18) * 120 - 80)
                        .blur(radius: 115)

                    Circle()
                        .fill(palette.secondary.opacity(0.64))
                        .frame(width: 620, height: 620)
                        .offset(x: sin(t * 0.15) * 200 + 170, y: cos(t * 0.21) * 130 + 90)
                        .blur(radius: 120)

                    Circle()
                        .fill(palette.tertiary.opacity(0.58))
                        .frame(width: 560, height: 560)
                        .offset(x: cos(t * 0.12) * 130, y: sin(t * 0.14) * 160)
                        .blur(radius: 105)
                }
            }

            Rectangle()
                .fill(Color.black.opacity(0.24))
        }
    }

    // MARK: - Left Column (Matches Apple Music Image 1 Layout)

    private var leftPlayerColumn: some View {
        let track = appState.currentTrack
        let displayProgress: Double = {
            if isDraggingProgress { return dragProgress }
            guard appState.duration > 0 else { return 0 }
            return min(1, max(0, appState.currentTime / appState.duration))
        }()
        let shownTime = isDraggingProgress ? dragProgress * appState.duration : appState.currentTime

        return VStack(spacing: 0) {
            Spacer()

            // Centered Album Artwork with soft Apple Music breathing scale
            ArtworkThumbView(
                artworkPath: track?.artworkPath,
                artworkURL: track?.artworkURL,
                size: 292,
                cornerRadius: 12
            )
            .scaleEffect(appState.playbackState == .playing ? 1.0 : 0.94)
            .shadow(color: .black.opacity(0.42), radius: 30, y: 16)
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: appState.playbackState)
            .padding(.bottom, 28)

            // Left-aligned Title + Artist — Album, with right-aligned circular ☆ & ··· buttons
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(track?.title ?? "未在播放")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(track.map { "\($0.artist) — \($0.album)" } ?? "")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let track {
                    let isFav = appState.isFavorite(track)
                    HStack(spacing: 8) {
                        Button {
                            Task { await appState.toggleFavorite(track) }
                        } label: {
                            Image(systemName: isFav ? "star.fill" : "star")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(isFav ? ThemeManager.appleMusicRose : .white.opacity(0.88))
                                .frame(width: 28, height: 28)
                                .sonoraGlassCircle(interactive: true, clear: true)
                        }
                        .help(isFav ? "取消喜欢" : "收藏歌曲")

                        Button {
                            showMorePopover.toggle()
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white.opacity(0.88))
                                .frame(width: 28, height: 28)
                                .sonoraGlassCircle(interactive: true, clear: true)
                        }
                        .help("更多选项")
                        .popover(isPresented: $showMorePopover, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 6) {
                                Button {
                                    showMorePopover = false
                                    showQualityPopover = true
                                } label: {
                                    Label("切换音质 / 查看规格", systemImage: "waveform")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .padding(.vertical, 4)

                                Button {
                                    showMorePopover = false
                                    showEQPopover = true
                                } label: {
                                    Label("10 段均衡器与频谱", systemImage: "slider.vertical.3")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .padding(.vertical, 4)

                                Button {
                                    appState.showDesktopLyrics.toggle()
                                } label: {
                                    Label(appState.showDesktopLyrics ? "隐藏桌面悬浮歌词" : "显示桌面悬浮歌词", systemImage: "captions.bubble")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .padding(.vertical, 4)
                            }
                            .font(.system(size: 13))
                            .padding(10)
                            .frame(width: 200)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 292)
            .padding(.bottom, 14)

            // Sleek Apple Music hairline progress scrubber (expands smoothly on hover/drag, no chunky knob)
            VStack(spacing: 6) {
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let barH: CGFloat = (isHoveringProgress || isDraggingProgress) ? 7 : 5
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.20))
                            .frame(height: barH)
                        Capsule()
                            .fill(Color.white.opacity(isHoveringProgress || isDraggingProgress ? 0.92 : 0.72))
                            .frame(width: max(barH, w * displayProgress), height: barH)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                isDraggingProgress = true
                                dragProgress = min(1, max(0, value.location.x / w))
                            }
                            .onEnded { value in
                                let finalProgress = min(1, max(0, value.location.x / w))
                                isDraggingProgress = false
                                appState.seek(to: finalProgress * appState.duration)
                            }
                    )
                }
                .frame(height: 14)
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.14)) {
                        isHoveringProgress = hovering
                    }
                }

                HStack(alignment: .center) {
                    Text(Track.formatTime(shownTime))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.58))

                    Spacer()

                    if let track {
                        Button {
                            showQualityPopover.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                if appState.formatInfo.isLossless || (appState.currentPlayingQuality?.isLossless ?? false) {
                                    Image(systemName: "waveform")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                Text(qualityPillLabel(for: track))
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(.white.opacity(0.84))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showQualityPopover, arrowEdge: .bottom) {
                            QualityPickerPopover(appState: appState)
                        }
                    }

                    Spacer()

                    Text("-" + Track.formatTime(max(0, appState.duration - shownTime)))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.58))
                }
            }
            .frame(width: 292)
            .padding(.bottom, 22)

            // Apple Music 5-Icon Bare Transport Bar (no chunky white circle around play/pause!)
            HStack {
                Button(action: { appState.isShuffle.toggle() }) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(appState.isShuffle ? .white : .white.opacity(0.52))
                }
                .help("随机播放")

                Spacer()

                Button(action: { appState.previousTrack() }) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.86))
                }
                .help("上一首")

                Spacer()

                Button(action: { appState.togglePlayPause() }) {
                    Image(systemName: appState.playbackState == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                }
                .help("播放 / 暂停 (空格)")

                Spacer()

                Button(action: { appState.nextTrack() }) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.86))
                }
                .help("下一首")

                Spacer()

                Button(action: { appState.repeatMode = appState.repeatMode.next }) {
                    Image(systemName: appState.repeatMode.systemImage)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(appState.repeatMode == .off ? .white.opacity(0.52) : .white)
                }
                .help("循环模式")
            }
            .buttonStyle(.plain)
            .frame(width: 276)

            Spacer()
        }
    }

    // MARK: - Right Column: Synchronized Lyrics (with auto-scroll on appear + hover unblur + vertical edge mask)

    private var rightLyricsColumn: some View {
        Group {
            if appState.lyricDocument.isEmpty {
                VStack(spacing: 8) {
                    Text("无可用歌词")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                    Text("此歌曲没有任何可用的歌词。")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.white.opacity(0.58))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 24) {
                            Spacer().frame(height: 160)

                            ForEach(Array(appState.lyricDocument.lines.enumerated()), id: \.element.id) { index, line in
                                let activeIdx = appState.activeLyricIndex
                                let isActive = (activeIdx == index)
                                let distance = activeIdx.map { abs($0 - index) } ?? 0
                                let isHovered = hoveredLineId == line.id

                                Button {
                                    if appState.lyricDocument.isSynced {
                                        appState.seek(to: line.startTime)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(line.text.isEmpty ? "•••" : line.text)
                                            .font(.system(size: isActive ? 32 : 27, weight: .bold))
                                            .foregroundStyle(
                                                isActive
                                                    ? Color.white
                                                    : Color.white.opacity(isHovered ? 0.88 : (isHoveringLyrics ? 0.56 : 0.36))
                                            )
                                            .multilineTextAlignment(.leading)

                                        if let translation = line.translation, !translation.isEmpty {
                                            Text(translation)
                                                .font(.system(size: isActive ? 18 : 15.5, weight: .medium))
                                                .foregroundStyle(
                                                    isActive
                                                        ? Color.white.opacity(0.86)
                                                        : Color.white.opacity(isHovered ? 0.72 : 0.30)
                                                )
                                                .multilineTextAlignment(.leading)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 6)
                                    .padding(.horizontal, 12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(isHovered ? Color.white.opacity(0.10) : Color.clear)
                                    )
                                    .blur(radius: lyricBlurRadius(isActive: isActive, isHovered: isHovered, distance: distance))
                                    .scaleEffect(isActive ? 1.02 : 1.0, anchor: .leading)
                                    .animation(.spring(response: 0.35, dampingFraction: 0.84), value: appState.activeLyricIndex)
                                }
                                .buttonStyle(.plain)
                                .id(line.id)
                                .onHover { hovered in
                                    hoveredLineId = hovered ? line.id : nil
                                }
                            }

                            if !appState.lyricDocument.sourceLabel.isEmpty {
                                Text("歌词来源：\(appState.lyricDocument.sourceLabel)")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.38))
                                    .padding(.horizontal, 12)
                                    .padding(.top, 12)
                            }

                            Spacer().frame(height: 200)
                        }
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.14),
                                .init(color: .black, location: 0.86),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .onHover { hovering in
                        withAnimation(.easeInOut(duration: 0.22)) {
                            isHoveringLyrics = hovering
                        }
                    }
                    .onAppear {
                        scrollToActiveLyric(proxy: proxy, animated: false)
                    }
                    .onChange(of: appState.activeLyricIndex) { _, _ in
                        scrollToActiveLyric(proxy: proxy, animated: true)
                    }
                    .onChange(of: appState.lyricDocument.lines.count) { _, _ in
                        scrollToActiveLyric(proxy: proxy, animated: false)
                    }
                }
            }
        }
    }

    // MARK: - Right Column: Immersive Queue View

    private var rightQueueColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("待播清单")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                if !appState.upNextTracks.isEmpty {
                    Button("清空") {
                        appState.clearUpNext()
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 20)

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if appState.upNextTracks.isEmpty {
                        Text("接下来没有更多待播歌曲")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.top, 40)
                    } else {
                        let startIdx = (appState.currentQueueIndex ?? 0) + 1
                        ForEach(Array(appState.upNextTracks.enumerated()), id: \.offset) { offset, track in
                            Button {
                                appState.playFromQueue(at: startIdx + offset)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkThumbView(
                                        artworkPath: track.artworkPath,
                                        artworkURL: track.artworkURL,
                                        size: 42,
                                        cornerRadius: 6
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.title)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(track.artist)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(.white.opacity(0.62))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(track.displayDuration)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.5))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color.white.opacity(0.06))
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.bottom, 40)
            }
        }
    }

    // MARK: - Helpers

    private var volumeScrubber: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let progress = CGFloat(min(max(appState.volume, 0), 1))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.26))
                    .frame(height: 4)
                Capsule()
                    .fill(Color.white.opacity(0.95))
                    .frame(width: max(8, w * progress), height: 4)
                Circle()
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                    .offset(x: max(0, min(w - 12, w * progress - 6)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let v = Float(min(1, max(0, value.location.x / w)))
                        appState.updateVolume(v)
                    }
            )
        }
    }

    private func lyricBlurRadius(isActive: Bool, isHovered: Bool, distance: Int) -> CGFloat {
        if !appState.lyricDocument.isSynced || isActive || isHovered || isHoveringLyrics {
            return 0
        }
        guard appState.activeLyricIndex != nil else { return 0 }
        return min(1.8, CGFloat(max(0, distance - 1)) * 0.45)
    }

    private func scrollToActiveLyric(proxy: ScrollViewProxy, animated: Bool) {
        guard let idx = appState.activeLyricIndex,
              idx >= 0, idx < appState.lyricDocument.lines.count else {
            return
        }
        let lineId = appState.lyricDocument.lines[idx].id
        if animated {
            withAnimation(.spring(response: 0.48, dampingFraction: 0.86)) {
                proxy.scrollTo(lineId, anchor: .center)
            }
        } else {
            DispatchQueue.main.async {
                proxy.scrollTo(lineId, anchor: .center)
            }
        }
    }

    private func qualityPillLabel(for track: Track) -> String {
        if let q = appState.currentPlayingQuality {
            return q.shortBadge
        }
        if !appState.formatInfo.codec.isEmpty {
            return appState.formatInfo.formattedBadge
        }
        return track.primaryQualityBadge
    }

    private var volumeIconName: String {
        if appState.volume <= 0.01 { return "speaker.slash.fill" }
        if appState.volume < 0.35 { return "speaker.wave.1.fill" }
        if appState.volume < 0.72 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }
}
