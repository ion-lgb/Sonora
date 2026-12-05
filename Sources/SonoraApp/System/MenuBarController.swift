import AppKit
import SonoraCore
import SwiftUI

@MainActor
public final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let appState: AppState

    public init(appState: AppState) {
        self.appState = appState
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Sonora")
            button.imagePosition = .imageLeading
            button.action = #selector(togglePopover(_:))
            button.target = self
        }

        popover.behavior = .transient
        popover.contentSize = NSSize(width: 310, height: 270)
        popover.contentViewController = NSHostingController(rootView: MenuBarMiniPlayerView(appState: appState))
        refreshStatusTitle()
    }

    public func refreshStatusTitle() {
        guard let button = statusItem.button else { return }
        if appState.showMenuBarLyrics,
           appState.playbackState == .playing,
           let line = appState.activeLyricLine?.text,
           !line.isEmpty {
            let truncated = line.count > 26 ? String(line.prefix(26)) + "…" : line
            button.title = " " + truncated
        } else if appState.showMenuBarLyrics,
                  appState.playbackState == .playing,
                  let track = appState.currentTrack {
            let text = "\(track.title) - \(track.artist)"
            let truncated = text.count > 24 ? String(text.prefix(24)) + "…" : text
            button.title = " " + truncated
        } else {
            button.title = ""
        }
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

private struct MenuBarMiniPlayerView: View {
    var appState: AppState

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Group {
                    if let img = appState.currentArtworkImage {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.secondary.opacity(0.16))
                            .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
                    }
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(appState.currentTrack?.title ?? "未在播放")
                        .font(.headline)
                        .lineLimit(1)
                    Text(appState.currentTrack?.artist ?? "选择歌曲开始聆听")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !appState.formatInfo.formattedBadge.isEmpty && appState.currentTrack != nil {
                        Text(appState.formatInfo.formattedBadge)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(appState.themeManager.accentColor.opacity(0.16)))
                            .foregroundStyle(appState.themeManager.accentColor)
                    }
                }
                Spacer()
            }

            // Progress bar
            VStack(spacing: 4) {
                Slider(
                    value: Binding(
                        get: { appState.currentTime },
                        set: { appState.seek(to: $0) }
                    ),
                    in: 0...max(1, appState.duration)
                )
                .tint(appState.themeManager.accentColor)

                HStack {
                    Text(Track.formatTime(appState.currentTime))
                    Spacer()
                    Text(Track.formatTime(appState.duration))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            // Transport controls
            HStack(spacing: 24) {
                Button(action: { appState.previousTrack() }) {
                    Image(systemName: "backward.fill").font(.title3)
                }
                Button(action: { appState.togglePlayPause() }) {
                    Image(systemName: appState.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(appState.themeManager.accentColor)
                }
                Button(action: { appState.nextTrack() }) {
                    Image(systemName: "forward.fill").font(.title3)
                }
            }
            .buttonStyle(.plain)

            Divider()

            // Quick toggles
            VStack(spacing: 6) {
                HStack {
                    Toggle("桌面歌词", isOn: Bindable(appState).showDesktopLyrics)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Spacer()
                    if appState.showDesktopLyrics {
                        Button(appState.desktopLyricsLocked ? "解锁歌词" : "锁定穿透") {
                            appState.desktopLyricsLocked.toggle()
                        }
                        .font(.caption)
                    }
                }

                HStack {
                    Toggle("菜单栏歌词", isOn: Bindable(appState).showMenuBarLyrics)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Spacer()
                    Button("显示主窗口") {
                        NSApp.activate(ignoringOtherApps: true)
                        NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
                    }
                    .font(.caption)
                }
            }
        }
        .padding(14)
        .frame(width: 310)
    }
}
