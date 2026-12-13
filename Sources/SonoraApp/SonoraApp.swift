import AppKit
import SwiftUI

@MainActor
final class SonoraAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }
}

@main
struct SonoraApp: App {
    @NSApplicationDelegateAdaptor(SonoraAppDelegate.self) private var appDelegate
    @State private var appState = AppState()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Sonora") {
            SonoraRootSceneView(appState: appState)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("导入本地音乐文件夹...") {
                    appState.promptAndAddMusicFolder()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("导入音乐源插件 (.js)...") {
                    appState.promptAndInstallPlugin()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Button("导入在线歌单...") {
                    appState.playlistImportError = nil
                    appState.showImportPlaylistSheet = true
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])

                Divider()

                Button("搜索音乐...") {
                    appState.requestSearchFocus()
                }
                .keyboardShortcut("f", modifiers: .command)
            }

            CommandMenu("播放控制") {
                Button(appState.playbackState == .playing ? "暂停" : "播放") {
                    appState.togglePlayPause()
                }
                .keyboardShortcut("p", modifiers: .command)

                Button("上一首") {
                    appState.previousTrack()
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)

                Button("下一首") {
                    appState.nextTrack()
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)

                Divider()

                Button("切换沉浸歌词") {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                        appState.showImmersiveLyrics.toggle()
                    }
                }
                .keyboardShortcut("l", modifiers: .command)

                Button("切换桌面悬浮歌词") {
                    appState.showDesktopLyrics.toggle()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }
    }
}

/// Dedicated root View so SwiftUI reliably observes nested `@Observable` theme changes
/// and synchronizes both SwiftUI (`preferredColorScheme` + `colorScheme`) and AppKit (`NSApp` + main `NSWindow`)
/// using a concrete `.light`/`.dark` scheme (never passing `nil`, which sticks on macOS).
private struct SonoraRootSceneView: View {
    @Bindable var appState: AppState

    private var resolvedScheme: ColorScheme {
        appState.showImmersiveLyrics ? .dark : appState.themeManager.resolvedColorScheme
    }

    var body: some View {
        MainSplitView(appState: appState)
            .frame(minWidth: 1020, minHeight: 680)
            .preferredColorScheme(resolvedScheme)
            .environment(\.colorScheme, resolvedScheme)
            .tint(appState.themeManager.accentColor)
            .onAppear {
                applyAppAppearance(resolvedScheme)
                NSApp.activate(ignoringOtherApps: true)
            }
            .onChange(of: resolvedScheme) { _, newScheme in
                applyAppAppearance(newScheme)
            }
            .task {
                await appState.bootstrapIfNeeded()
                applyAppAppearance(resolvedScheme)
            }
    }

    private func applyAppAppearance(_ scheme: ColorScheme) {
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        for window in NSApp.windows where window.canBecomeMain {
            window.appearance = appearance
        }
    }
}
