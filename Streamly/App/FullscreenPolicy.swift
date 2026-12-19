import Foundation

/// Decides what a full-screen request does (pure, unit tested).
///
/// Live TV full screen hides the inner columns and, when needed, puts the
/// window in full screen. Leaving it only takes the window out of full screen
/// if entering put it there, so an app that was already full screen stays
/// full screen. Requests while the window is animating are ignored: AppKit
/// drops `toggleFullScreen` mid-transition, which used to leave the columns
/// and the window out of sync.
enum FullscreenPolicy {
    struct State: Equatable {
        var liveSection: Bool
        var vodActive: Bool
        var liveFullscreen: Bool
        var windowFullscreen: Bool
        var transitioning: Bool
        /// Entering Live TV full screen also entered window full screen.
        var ownsWindowFullscreen: Bool
    }

    enum Action: Equatable {
        case ignore
        /// Plain window full screen (movie player, other screens).
        case toggleWindow
        case enterLive(toggleWindow: Bool)
        case exitLive(toggleWindow: Bool)
    }

    static func request(_ state: State) -> Action {
        if state.transitioning { return .ignore }
        if state.liveFullscreen {
            return .exitLive(toggleWindow: state.ownsWindowFullscreen && state.windowFullscreen)
        }
        if state.vodActive || !state.liveSection { return .toggleWindow }
        return .enterLive(toggleWindow: !state.windowFullscreen)
    }

    /// The window left full screen (green button, ⌃⌘F, Mission Control, or
    /// our own exit): Live TV full screen never outlives it.
    static func windowDidExit(liveFullscreen: Bool) -> Bool { liveFullscreen }
}
