import SonoraCore
import SwiftUI

struct ImmersiveLyricsView: View {
    @Bindable var appState: AppState
    @State private var hoveredLineId: String?
    @State private var showQualitySheet = false

    var body: some View {
        ZStack {
            fluidBackdrop

            VStack(spacing: 0) {
                // Top collapse bar
                HStack {
                    Button {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                            appState.showImmersiveLyrics = false
                        }
                    } label: {
                        Label("收起沉浸歌词", systemImage: "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    if !appState.lyricDocument.sourceLabel.isEmpty {
                        Text("歌词来源：\(appState.lyricDocument.sourceLabel)")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 18)

                HStack(spacing: 48) {
                    // Left column: Album artwork, metadata, controls, quality badge
                    leftControlsColumn
                        .frame(width: 340)

                    // Right column: Apple Music bold left-aligned scrolling lyrics
                    rightLyricsColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 48)
                .padding(.vertical, 24)
            }
        }
        .ignoresSafeArea()
    }

    private var fluidBackdrop: some View {
        let palette = appState.themeManager.auraPalette
        return ZStack {
            Color(red: 0.06, green: 0.06, blue: 0.09)

            TimelineView(.animation(minimumInterval: 0.05)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                ZStack {
                    Circle()
                        .fill(palette.primary.opacity(0.68))
                        .frame(width: 560, height: 560)
                        .offset(x: cos(t * 0.25) * 180 - 140, y: sin(t * 0.22) * 130 - 90)
                        .blur(radius: 95)

                    Circle()
                        .fill(palette.secondary.opacity(0.62))
                        .frame(width: 520, height: 520)
                        .offset(x: sin(t * 0.19) * 200 + 160, y: cos(t * 0.24) * 140 + 80)
                        .blur(radius: 105)

                    Circle()
                        .fill(palette.tertiary.opacity(0.55))
                        .frame(width: 480, height: 480)
                        .offset(x: cos(t * 0.15) * 140, y: sin(t * 0.17) * 180)
                        .blur(radius: 90)
                }
            }

            Rectangle()
                .fill(Color.black.opacity(0.28))
        }
    }

    private var leftControlsColumn: some View {
        let track = appState.currentTrack
        return VStack(spacing: 20) {
            Spacer()

            ArtworkThumbView(
                artworkPath: track?.artworkPath,
                artworkURL: track?.artworkURL,
                size: 290,
                cornerRadius: 16
            )
            .scaleEffect(appState.playbackState == .playing ? 1.0 : 0.94)
            .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: appState.playbackState)

            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Text(track?.title ?? "未在播放")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if let track {
                        Button {
                            Task { await appState.toggleFavorite(track) }
                        } label: {
                            Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 16))
                                .foregroundStyle(track.isFavorite ? ThemeManager.appleMusicRose : .white.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text(track.map { "\($0.artist) — \($0.album)" } ?? "")
                    .font(.system(size: 14.5))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }

            // Progress Slider
            VStack(spacing: 5) {
                Slider(
                    value: Binding(
                        get: { appState.currentTime },
                        set: { appState.seek(to: $0) }
                    ),
                    in: 0...max(1, appState.duration)
                )
                .tint(.white)

                HStack {
                    Text(Track.formatTime(appState.currentTime))
                    Spacer()
                    if let track {
                        Button {
                            showQualitySheet.toggle()
                        } label: {
                            QualityBadgePill(
                                label: appState.formatInfo.codec.isEmpty
                                    ? (appState.currentPlayingQuality?.shortBadge ?? track.primaryQualityBadge)
                                    : appState.formatInfo.formattedBadge,
                                isLossless: appState.formatInfo.isLossless || (appState.currentPlayingQuality?.isLossless ?? false),
                                isHiRes: appState.formatInfo.isHiRes || (appState.currentPlayingQuality?.isHiRes ?? false),
                                accent: .white
                            )
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showQualitySheet) {
                            QualityPickerPopover(appState: appState)
                        }
                    }
                    Spacer()
                    Text("-" + Track.formatTime(max(0, appState.duration - appState.currentTime)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.68))
            }

            // Transport
            HStack(spacing: 30) {
                Button(action: { appState.previousTrack() }) {
                    Image(systemName: "backward.fill").font(.system(size: 22))
                }
                Button(action: { appState.togglePlayPause() }) {
                    Image(systemName: appState.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 50))
                }
                Button(action: { appState.nextTrack() }) {
                    Image(systemName: "forward.fill").font(.system(size: 22))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)

            Spacer()
        }
    }

    private var rightLyricsColumn: some View {
        Group {
            if appState.lyricDocument.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "text.quote")
                        .font(.system(size: 42))
                        .foregroundStyle(.white.opacity(0.45))
                    Text("暂无歌词")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                    Text("支持读取音频内嵌歌词、同目录 .lrc 文件，或由在线插件自动加载。")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.55))
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            Spacer().frame(height: 120)

                            ForEach(Array(appState.lyricDocument.lines.enumerated()), id: \.element.id) { index, line in
                                let isActive = (appState.activeLyricIndex == index)
                                let distance = abs((appState.activeLyricIndex ?? 0) - index)
                                let isHovered = hoveredLineId == line.id

                                Button {
                                    if appState.lyricDocument.isSynced {
                                        appState.seek(to: line.startTime)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(line.text.isEmpty ? "•••" : line.text)
                                            .font(.system(size: isActive ? 32 : 26, weight: .bold))
                                            .foregroundStyle(isActive ? Color.white : Color.white.opacity(isHovered ? 0.85 : 0.40))
                                            .multilineTextAlignment(.leading)

                                        if let translation = line.translation, !translation.isEmpty {
                                            Text(translation)
                                                .font(.system(size: isActive ? 18 : 15.5, weight: .medium))
                                                .foregroundStyle(isActive ? Color.white.opacity(0.88) : Color.white.opacity(0.34))
                                                .multilineTextAlignment(.leading)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 6)
                                    .padding(.horizontal, 12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(isHovered ? Color.white.opacity(0.08) : Color.clear)
                                    )
                                    .blur(radius: (!appState.lyricDocument.isSynced || isActive || isHovered) ? 0 : min(2.0, Double(max(0, distance - 1)) * 0.45))
                                    .scaleEffect(isActive ? 1.02 : 1.0, anchor: .leading)
                                    .animation(.spring(response: 0.35, dampingFraction: 0.82), value: appState.activeLyricIndex)
                                }
                                .buttonStyle(.plain)
                                .id(line.id)
                                .onHover { hovered in
                                    hoveredLineId = hovered ? line.id : nil
                                }
                            }

                            Spacer().frame(height: 180)
                        }
                    }
                    .onChange(of: appState.activeLyricIndex) { _, newIdx in
                        guard let newIdx, newIdx >= 0, newIdx < appState.lyricDocument.lines.count else { return }
                        let lineId = appState.lyricDocument.lines[newIdx].id
                        withAnimation(.spring(response: 0.48, dampingFraction: 0.85)) {
                            proxy.scrollTo(lineId, anchor: .center)
                        }
                    }
                }
            }
        }
    }
}
