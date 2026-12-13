import AppKit
import Observation
import SonoraCore
import SwiftUI

@MainActor
@Observable
public final class ThemeManager {
    public var selectedTheme: SonoraThemeID = .appleMusicNative
    public var auraPalette: AlbumAuraPalette = .defaultAppleMusic
    public private(set) var systemColorScheme: ColorScheme

    public static let appleMusicRose = Color(red: 0.980, green: 0.137, blue: 0.231) // #FA233B

    @ObservationIgnored nonisolated(unsafe) private var systemThemeObserver: NSObjectProtocol?

    public init(selectedTheme: SonoraThemeID = .appleMusicNative) {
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
        switch selectedTheme {
        case .appleMusicNative:
            return Self.appleMusicRose
        case .obsidianStudio:
            return Color(red: 0.98, green: 0.24, blue: 0.32)
        case .porcelainDaylight:
            return Self.appleMusicRose
        case .dynamicAlbumAura:
            return auraPalette.accent
        }
    }

    public var preferredColorScheme: ColorScheme? {
        switch selectedTheme {
        case .appleMusicNative:
            return nil // Follows system Light/Dark cleanly like Apple Music
        case .obsidianStudio, .dynamicAlbumAura:
            return .dark
        case .porcelainDaylight:
            return .light
        }
    }

    /// Always returns a concrete `.light` or `.dark` scheme (resolving `.appleMusicNative` from macOS system settings)
    /// so SwiftUI & AppKit window appearance always transition cleanly without getting stuck in dark mode.
    public var resolvedColorScheme: ColorScheme {
        switch selectedTheme {
        case .appleMusicNative:
            return systemColorScheme
        case .obsidianStudio, .dynamicAlbumAura:
            return .dark
        case .porcelainDaylight:
            return .light
        }
    }

    public var usesVibrancySidebar: Bool {
        selectedTheme == .appleMusicNative || selectedTheme == .porcelainDaylight || selectedTheme == .dynamicAlbumAura
    }

    public var contentBackground: Color {
        switch selectedTheme {
        case .appleMusicNative:
            return Color(nsColor: .windowBackgroundColor)
        case .obsidianStudio:
            return Color(red: 0.085, green: 0.088, blue: 0.098)
        case .porcelainDaylight:
            return Color(red: 0.975, green: 0.970, blue: 0.960)
        case .dynamicAlbumAura:
            return Color(red: 0.09, green: 0.09, blue: 0.11)
        }
    }

    public var cardBackground: Color {
        switch selectedTheme {
        case .appleMusicNative:
            return Color(nsColor: .controlBackgroundColor).opacity(0.75)
        case .obsidianStudio:
            return Color(red: 0.13, green: 0.135, blue: 0.15)
        case .porcelainDaylight:
            return Color.white.opacity(0.92)
        case .dynamicAlbumAura:
            return Color.white.opacity(0.08)
        }
    }

    public var subtleStroke: Color {
        switch selectedTheme {
        case .obsidianStudio, .dynamicAlbumAura:
            return Color.white.opacity(0.10)
        case .porcelainDaylight:
            return Color.black.opacity(0.08)
        case .appleMusicNative:
            return Color.primary.opacity(0.09)
        }
    }

    public func updateAura(with image: NSImage?) {
        let palette = AlbumAuraExtractor.extractPalette(from: image)
        withAnimation(.easeInOut(duration: 0.7)) {
            self.auraPalette = palette
        }
    }
}
