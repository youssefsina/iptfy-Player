import Foundation

/// Composition root: the single place where concrete services are created.
/// Views and view models receive their dependencies from here, which keeps
/// them testable with mocks.
@MainActor
struct AppEnvironment {
    let makePlaybackEngine: () -> PlaybackEngine
    let secureStore: SecureStore

    static let live = AppEnvironment(
        makePlaybackEngine: { VLCPlaybackEngine() },
        secureStore: KeychainService(service: "dev.streamly.Streamly")
    )
}
