import SwiftUI

/// Animation durations (120–250 ms). Views pass `reduceMotion`
/// (`@Environment(\.accessibilityReduceMotion)`) so motion is removed when
/// the user asks for it.
enum AppMotion {
    static let hover = Animation.easeOut(duration: 0.14)
    static let standard = Animation.easeInOut(duration: 0.2)
    static let emphasized = Animation.spring(response: 0.25, dampingFraction: 0.9)
    static let fade = Animation.easeOut(duration: 0.18)

    static func animation(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }

    /// Hover lift for cards (none with Reduce Motion).
    static func hoverScale(_ hovering: Bool, reduceMotion: Bool) -> CGFloat {
        hovering && !reduceMotion ? 1.02 : 1
    }
}

private struct ReduceMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// System Reduce Motion or Streamly's own setting (Settings ▸ Appearance).
    /// Set once at the root (`RootView`).
    var streamlyReduceMotion: Bool {
        get { self[ReduceMotionKey.self] }
        set { self[ReduceMotionKey.self] = newValue }
    }
}
