import AppKit
import SonoraData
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
    @State private var appState: AppState?
    @State private var startupErrorMessage: String?

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        do {
            _appState = State(initialValue: try AppState())
            _startupErrorMessage = State(initialValue: nil)
        } catch {
            _appState = State(initialValue: nil)
            _startupErrorMessage = State(initialValue: error.localizedDescription)
        }
    }

    var body: some Scene {
        WindowGroup("Sonora") {
            if let appState {
                SonoraRootSceneView(appState: appState)
            } else {
                StartupRecoveryView(
                    errorMessage: startupErrorMessage ?? "应用初始化失败",
                    databaseURL: SQLiteStore.defaultDatabaseURL(),
                    onRetry: retryInitialization,
                    onResetDatabaseAndRetry: backupCorruptedDatabaseAndRetry
                )
            }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .newItem) {
                Button("导入本地音乐文件夹...") {
                    appState?.promptAndAddMusicFolder()
                }
                .disabled(appState == nil)
                .keyboardShortcut("o", modifiers: .command)

                Button("导入音乐源插件 (.js)...") {
                    appState?.promptAndInstallPlugin()
                }
                .disabled(appState == nil)
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Button("导入在线歌单...") {
                    appState?.playlistImportError = nil
                    appState?.showImportPlaylistSheet = true
                }
                .disabled(appState == nil)
                .keyboardShortcut("u", modifiers: [.command, .shift])

                Divider()

                Button("搜索音乐...") {
                    appState?.requestSearchFocus()
                }
                .disabled(appState == nil)
                .keyboardShortcut("f", modifiers: .command)
            }

            CommandMenu("播放控制") {
                Button(appState?.playbackState == .playing ? "暂停" : "播放") {
                    appState?.togglePlayPause()
                }
                .disabled(appState == nil)
                .keyboardShortcut("p", modifiers: .command)

                Button("上一首") {
                    appState?.previousTrack()
                }
                .disabled(appState == nil)
                .keyboardShortcut(.leftArrow, modifiers: .command)

                Button("下一首") {
                    appState?.nextTrack()
                }
                .disabled(appState == nil)
                .keyboardShortcut(.rightArrow, modifiers: .command)

                Divider()

                Button("切换沉浸歌词") {
                    withAnimation(.spring(response: 0.44, dampingFraction: 0.88)) {
                        appState?.showImmersiveLyrics.toggle()
                    }
                }
                .disabled(appState == nil)
                .keyboardShortcut("l", modifiers: .command)

                Button("切换桌面悬浮歌词") {
                    appState?.showDesktopLyrics.toggle()
                }
                .disabled(appState == nil)
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }
    }

    @MainActor
    private func retryInitialization() {
        do {
            appState = try AppState()
            startupErrorMessage = nil
        } catch {
            startupErrorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func backupCorruptedDatabaseAndRetry() {
        let fm = FileManager.default
        let dbURL = SQLiteStore.defaultDatabaseURL()
        let stamp = Int(Date().timeIntervalSince1970)
        let relatedFiles = [
            dbURL,
            URL(fileURLWithPath: dbURL.path + "-wal"),
            URL(fileURLWithPath: dbURL.path + "-shm")
        ]
        for fileURL in relatedFiles where fm.fileExists(atPath: fileURL.path) {
            let backupURL = URL(fileURLWithPath: fileURL.path + ".backup-\(stamp)")
            try? fm.moveItem(at: fileURL, to: backupURL)
        }
        retryInitialization()
    }
}

private struct StartupRecoveryView: View {
    let errorMessage: String
    let databaseURL: URL
    let onRetry: () -> Void
    let onResetDatabaseAndRetry: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 44))
                .foregroundStyle(.orange)

            Text("Sonora 启动遇到问题")
                .font(.title2.bold())

            Text("无法初始化本地曲库或插件存储，请检查磁盘空间与权限，或将现有数据库备份后重建。")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            VStack(alignment: .leading, spacing: 6) {
                Text(errorMessage)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                Text("数据库路径：\(databaseURL.path)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(12)
            .frame(maxWidth: 500, alignment: .leading)
            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 12) {
                Button("重试启动", action: onRetry)
                    .buttonStyle(.borderedProminent)

                Button("备份并重建数据库", action: onResetDatabaseAndRetry)
                    .buttonStyle(.bordered)

                Button("退出") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(32)
        .frame(minWidth: 640, minHeight: 420)
    }
}

/// Dedicated root View so SwiftUI reliably observes nested `@Observable` theme changes
/// and synchronizes both SwiftUI (`preferredColorScheme` + `colorScheme`) and AppKit (`NSApp` + main `NSWindow`)
/// using a concrete `.light`/`.dark` scheme (never passing `nil`, which sticks on macOS).
private struct SonoraRootSceneView: View {
    @Bindable var appState: AppState

    private var resolvedScheme: ColorScheme {
        appState.themeManager.resolvedColorScheme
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
