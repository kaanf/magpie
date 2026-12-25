//
//  Theme.swift
//  Magpie
//
//  The app's light / dark theme — one source of truth.
//
//  • The user's choice (System / Light / Dark) is stored once, in `ThemeStore`
//    (UserDefaults key "themeMode"). Nothing else stores or caches it.
//  • The window root and each sheet apply it with `.magpieColorScheme()`.
//  • Every view reads the *rendered* theme from `@Environment(\.colorScheme)`,
//    never from UserDefaults, and colors itself with the adaptive palette below
//    (each token has a light and a dark value; dark values are the app's
//    original dark design).
//

import SwiftUI
import AppKit

enum ThemeMode: String, CaseIterable {
    case system, light, dark

    static let key = "themeMode"
    /// Pre-ThemeStore key that held a derived dark/light flag. Read once to
    /// migrate, never written.
    static let legacyDarkKey = "isDarkMode"

    static var systemIsDark: Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }
}

@Observable
final class ThemeStore {
    static let shared = ThemeStore()

    /// The user's choice — the only stored theme state.
    var mode: ThemeMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: ThemeMode.key) }
    }

    /// The macOS appearance, followed while `mode == .system`.
    private(set) var systemIsDark = ThemeMode.systemIsDark

    var isDark: Bool { mode == .system ? systemIsDark : mode == .dark }
    var colorScheme: ColorScheme { isDark ? .dark : .light }

    /// The toolbar sun/moon button: switch to the opposite of what's on screen.
    func toggle() { setMode(isDark ? .light : .dark) }

    /// Changes the theme with a short cross-fade (see `ThemeTransition`).
    func setMode(_ newMode: ThemeMode) {
        guard newMode != mode else { return }
        let changesLook = (newMode == .system ? systemIsDark : newMode == .dark) != isDark
        if changesLook {
            ThemeTransition.run { self.mode = newMode }
        } else {
            mode = newMode
        }
    }

    private var observer: NSObjectProtocol?

    private init() {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: ThemeMode.key), let saved = ThemeMode(rawValue: raw) {
            mode = saved
        } else {
            // Before this store the choice could live only in the old flag.
            mode = defaults.bool(forKey: ThemeMode.legacyDarkKey) ? .dark : .light
        }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // The global default can lag the notification slightly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self?.systemIsDark = ThemeMode.systemIsDark
            }
        }
    }
}

/// Cross-fades a theme switch instead of flipping it in one frame.
///
/// Cheap by design: one snapshot of the window's content is laid over it, the
/// theme changes underneath in a single re-render, then the snapshot fades out
/// on the GPU (Core Animation opacity). No SwiftUI view animates colours, so
/// a full grid costs nothing extra. Skipped when Reduce Motion is on.
enum ThemeTransition {
    static let duration: TimeInterval = 0.18

    static func run(_ change: () -> Void) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let window = NSApp.keyWindow ?? NSApp.mainWindow,
              let content = window.contentView,
              let container = content.superview,
              let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds)
        else {
            change()
            return
        }
        content.cacheDisplay(in: content.bounds, to: rep)
        let snapshot = NSImage(size: content.bounds.size)
        snapshot.addRepresentation(rep)

        let cover = NSImageView(frame: content.frame)
        cover.image = snapshot
        cover.imageScaling = .scaleAxesIndependently
        cover.autoresizingMask = [.width, .height]
        cover.wantsLayer = true
        // Directly above the content, still below the traffic lights.
        container.addSubview(cover, positioned: .above, relativeTo: content)

        change()

        // Let SwiftUI draw the new theme under the cover first, then fade it.
        DispatchQueue.main.async {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                cover.animator().alphaValue = 0
            } completionHandler: {
                cover.removeFromSuperview()
            }
        }
    }
}

private struct MagpieColorScheme: ViewModifier {
    func body(content: Content) -> some View {
        content.preferredColorScheme(ThemeStore.shared.colorScheme)
    }
}

extension View {
    /// Applies the user's theme. Use on the window root and on each sheet's
    /// root (sheets are separate windows); everything inside just reads
    /// `@Environment(\.colorScheme)`.
    func magpieColorScheme() -> some View {
        modifier(MagpieColorScheme())
    }
}

// MARK: - Adaptive palette

extension MagpieTheme {
    /// A color with a value per theme.
    static func adaptive(light: Color, dark: Color) -> Color {
        Color.dynamic(light: light, dark: dark)
    }

    /// Foreground at an opacity: white on dark, black on light. For text,
    /// icons, hairlines and the faint fills/washes layered on a panel — the
    /// adaptive form of `Color.white.opacity(x)` on a dark surface.
    static func fg(_ opacity: Double) -> Color {
        adaptive(light: Color.black.opacity(opacity), dark: Color.white.opacity(opacity))
    }

    /// A solid gray given by its brightness *in the dark design*; the light
    /// theme mirrors it (0.87 → 0.13), so hierarchy is kept in both themes.
    /// The adaptive form of `Color(white: x)` used as text on a dark surface.
    static func gray(_ white: Double) -> Color {
        adaptive(light: Color(white: 1 - white), dark: Color(white: white))
    }

    /// Opaque floating panel: settings window, menus, inspector, toolbars.
    static let panel = adaptive(
        light: Color(red: 0.985, green: 0.985, blue: 0.98),
        dark: Color(red: 0.11, green: 0.115, blue: 0.125)
    )

    /// Text on an accent-filled control (white in both themes).
    static let onAccent = Color.white
}

// MARK: - Elevation (shadows)

/// The app's only shadow scale. Pick by how far a thing floats; never inline
/// an ad-hoc `.shadow`. Light-theme shadows are kept faint — on paper a dark
/// halo reads as dirt, and borders already separate surfaces. Menus, inline
/// panels and anything with a hairline border don't need one at all.
/// (Exceptions that are not elevation: text-legibility shadows over images,
/// and the 1 px white highlight on glass buttons.)
enum Elevation {
    /// Resting cards, thumbnails, chips.
    case low
    /// Hovered cards, floating toolbars and controls.
    case mid
    /// Modal windows and the image in the viewer.
    case high
}

private struct ElevationShadow: ViewModifier {
    let elevation: Elevation?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let s = spec
        content.shadow(color: .black.opacity(s.opacity), radius: s.radius, y: s.y)
    }

    private var spec: (opacity: Double, radius: CGFloat, y: CGFloat) {
        let dark = colorScheme == .dark
        switch elevation {
        case nil:   return (0, 0, 0)
        case .low:  return dark ? (0.22, 3, 1)  : (0.05, 2, 1)
        case .mid:  return dark ? (0.30, 10, 4) : (0.07, 8, 3)
        case .high: return dark ? (0.40, 28, 14) : (0.10, 20, 8)
        }
    }
}

extension View {
    /// Shadow from the app's elevation scale; `nil` = none (animatable with
    /// hover: `.elevation(isHovered ? .mid : .low)`).
    func elevation(_ level: Elevation?) -> some View {
        modifier(ElevationShadow(elevation: level))
    }
}
