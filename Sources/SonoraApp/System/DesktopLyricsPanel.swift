import AppKit
import SwiftUI

@MainActor
public final class DesktopLyricsPanel {
    private let panel: NSPanel
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let width: CGFloat = 760
        let height: CGFloat = 116
        let originX = screenFrame.midX - width / 2
        let originY = screenFrame.minY + 64

        let p = NSPanel(
            contentRect: NSRect(x: originX, y: originY, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false

        let hosting = NSHostingView(rootView: DesktopLyricsOverlayView(appState: appState))
        p.contentView = hosting
        self.panel = p
    }

    public func setVisible(_ visible: Bool) {
        if visible {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    public func setClickThroughLocked(_ locked: Bool) {
        panel.ignoresMouseEvents = locked
        panel.isMovableByWindowBackground = !locked
    }
}

private struct DesktopLyricsOverlayView: View {
    var appState: AppState
    @State private var isHovered = false

    var body: some View {
        ZStack {
            if isHovered && !appState.desktopLyricsLocked {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
            }

            VStack(spacing: 6) {
                if isHovered && !appState.desktopLyricsLocked {
                    HStack(spacing: 14) {
                        Button(action: { appState.previousTrack() }) {
                            Image(systemName: "backward.fill")
                        }
                        Button(action: { appState.togglePlayPause() }) {
                            Image(systemName: appState.playbackState == .playing ? "pause.fill" : "play.fill")
                        }
                        Button(action: { appState.nextTrack() }) {
                            Image(systemName: "forward.fill")
                        }

                        Divider().frame(height: 12)

                        Button(action: {
                            appState.desktopLyricsFontSize = max(16, appState.desktopLyricsFontSize - 2)
                        }) {
                            Image(systemName: "textformat.size.smaller")
                        }
                        Button(action: {
                            appState.desktopLyricsFontSize = min(38, appState.desktopLyricsFontSize + 2)
                        }) {
                            Image(systemName: "textformat.size.larger")
                        }

                        Button(action: {
                            appState.desktopLyricsLocked = true
                        }) {
                            Label("锁定穿透", systemImage: "lock.fill")
                                .font(.caption)
                        }
                        .help("锁定后鼠标将穿透桌面歌词，可在菜单栏解锁")

                        Button(action: {
                            appState.showDesktopLyrics = false
                        }) {
                            Image(systemName: "xmark")
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.92))
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.35)))
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }

                let mainText = appState.activeLyricLine?.text
                    ?? appState.currentTrack?.title
                    ?? "Sonora · 等待播放"
                let transText = appState.desktopLyricsShowTranslation ? appState.activeLyricLine?.translation : nil

                Text(mainText)
                    .font(.system(size: appState.desktopLyricsFontSize, weight: .bold, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, Color(red: 1.0, green: 0.85, blue: 0.88)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .shadow(color: .black.opacity(0.82), radius: 4, x: 0, y: 2)
                    .shadow(color: .black.opacity(0.5), radius: 10, x: 0, y: 0)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .animation(.easeInOut(duration: 0.2), value: mainText)

                if let transText, !transText.isEmpty {
                    Text(transText)
                        .font(.system(size: max(13, appState.desktopLyricsFontSize * 0.56), weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .shadow(color: .black.opacity(0.8), radius: 3, x: 0, y: 1)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
    }
}
