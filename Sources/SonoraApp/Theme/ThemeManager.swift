import AppKit
import Observation
import SonoraCore
import SwiftUI

@MainActor
@Observable
public final class ThemeManager {
    public var selectedTheme: SonoraThemeID = .system
    public var auraPalette: AlbumAuraPalette = .defaultAppleMusic
    public private(set) var systemColorScheme: ColorScheme

    public static let appleMusicRose = Color(red: 0.980, green: 0.137, blue: 0.231) // #FA233B

    @ObservationIgnored nonisolated(unsafe) private var systemThemeObserver: NSObjectProtocol?

    public init(selectedTheme: SonoraThemeID = .system) {
        self.selectedTheme = selectedTheme
        self.systemColorScheme = Self.readSystemColorScheme()
        self.systemThemeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.systemColorScheme = Self.readSystemColorScheme()
            }
        }
    }

    deinit {
        if let observer = systemThemeObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    private static func readSystemColorScheme() -> ColorScheme {
        let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")
        return style?.caseInsensitiveCompare("Dark") == .orderedSame ? .dark : .light
    }

    public var accentColor: Color {
        Self.appleMusicRose
    }

    public var preferredColorScheme: ColorScheme? {
        switch selectedTheme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// Always returns a concrete `.light` or `.dark` scheme (resolving `.system` from macOS system settings)
    /// so SwiftUI & AppKit window appearance always transition cleanly without getting stuck.
    public var resolvedColorScheme: ColorScheme {
        switch selectedTheme {
        case .system: return systemColorScheme
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var usesVibrancySidebar: Bool {
        true
    }

    public var contentBackground: Color {
        Color(nsColor: .windowBackgroundColor)
    }

    public var cardBackground: Color {
        Color(nsColor: .controlBackgroundColor).opacity(0.75)
    }

    public var subtleStroke: Color {
        Color.primary.opacity(0.09)
    }

    public func updateAura(with image: NSImage?) {
        let palette = AlbumAuraExtractor.extractPalette(from: image)
        withAnimation(.easeInOut(duration: 0.7)) {
            self.auraPalette = palette
        }
    }
}
