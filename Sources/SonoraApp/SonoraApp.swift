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
            let effectiveScheme: ColorScheme? = appState.showImmersiveLyrics
                ? .dark
                : appState.themeManager.preferredColorScheme

            MainSplitView(appState: appState)
                .frame(minWidth: 1020, minHeight: 680)
                .background(WindowAppearanceSync(colorScheme: effectiveScheme))
                .tint(appState.themeManager.accentColor)
                .task {
                    await appState.bootstrapIfNeeded()
                }
                .onAppear {
                    NSApp.activate(ignoringOtherApps: true)
                }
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

/// Explicitly synchronizes the host `NSWindow.appearance` because macOS SwiftUI's
/// `.preferredColorScheme(nil)` does not clear a previously applied `.dark`/`.light` window appearance.
private struct WindowAppearanceSync: NSViewRepresentable {
    let colorScheme: ColorScheme?

    func makeNSView(context: Context) -> AppearanceHostView {
        let view = AppearanceHostView()
        view.desiredColorScheme = colorScheme
        return view
    }

    func updateNSView(_ nsView: AppearanceHostView, context: Context) {
        nsView.desiredColorScheme = colorScheme
        nsView.applyAppearance()
    }

    final class AppearanceHostView: NSView {
        var desiredColorScheme: ColorScheme?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyAppearance()
        }

        func applyAppearance() {
            guard let window else { return }
            let targetAppearance: NSAppearance?
            switch desiredColorScheme {
            case .dark:
                targetAppearance = NSAppearance(named: .darkAqua)
            case .light:
                targetAppearance = NSAppearance(named: .aqua)
            case nil:
                targetAppearance = nil
            @unknown default:
                targetAppearance = nil
            }
            if window.appearance?.name != targetAppearance?.name {
                window.appearance = targetAppearance
            }
        }
    }
}
