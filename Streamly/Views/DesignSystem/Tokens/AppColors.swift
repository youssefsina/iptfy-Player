import AppKit
import SwiftUI

/// Semantic colors. Every screen uses these names instead of literal colors,
/// so dark and light appearance stay consistent. Values follow the Phase 4
/// palette (docs/design-system.md); light values mirror the dark hierarchy.
enum AppColors {
    /// Window/content background.
    static let background = dynamic(dark: 0x101114, light: 0xF5F5F7)
    /// Sidebar and secondary columns (Live TV categories, grid categories).
    static let sidebar = dynamic(dark: 0x17181C, light: 0xEBEBEF)
    /// Grouped surfaces: rows, panels, cards without artwork.
    static let surface = dynamic(dark: 0x1E2025, light: 0xFFFFFF)
    /// Raised surfaces: popovers, selected rows, card hover.
    static let elevated = dynamic(dark: 0x272930, light: 0xFFFFFF)
    /// Placeholder fill behind artwork that hasn't loaded.
    static let placeholder = dynamic(dark: 0x24262C, light: 0xE3E3E8)
    static let textPrimary = dynamic(dark: 0xF5F5F7, light: 0x1C1C1F)
    static let textSecondary = dynamic(dark: 0xA0A2AA, light: 0x5E6068)
    static let textTertiary = dynamic(dark: 0x6E7079, light: 0x8E9098)
    static let border = dynamic(dark: 0x2C2E35, light: 0xDCDCE2)
    /// Brand accent (indigo). Light mode uses a slightly deeper value so
    /// accent text keeps ≥ 4.5:1 contrast on white. Dark is #5F62F0 (the
    /// suggested #6366F1 gives white labels only 4.47:1).
    static let accent = dynamic(dark: 0x5F62F0, light: 0x5155E0)
    /// Text/icons on top of `accent`.
    static let onAccent = Color.white
    static let favorite = dynamic(dark: 0xF5C542, light: 0xD49B00)
    static let positive = dynamic(dark: 0x34C77B, light: 0x1F9D5C)
    static let warning = dynamic(dark: 0xF2A93B, light: 0xC77700)
    static let danger = dynamic(dark: 0xF2555A, light: 0xD92D33)
    /// Live badge.
    static let live = dynamic(dark: 0xF2555A, light: 0xE0353B)

    /// Hover tint for rows and cards (on any surface).
    static let hover = dynamicAlpha(dark: (0xFFFFFF, 0.06), light: (0x000000, 0.045))
    /// Selected row background.
    static let selection = dynamicAlpha(dark: (0x5F62F0, 0.22), light: (0x5155E0, 0.14))
    /// Scrim behind text placed on artwork (always dark).
    static let scrim = Color.black.opacity(0.55)

    static func dynamic(dark: UInt32, light: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(hex: appearance.isDark ? dark : light)
        })
    }

    static func dynamicAlpha(dark: (UInt32, CGFloat), light: (UInt32, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.isDark ? dark : light
            return NSColor(hex: value.0).withAlphaComponent(value.1)
        })
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua, .vibrantDark, .vibrantLight, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua])
        .map { [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua].contains($0) } ?? false }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
