import AppKit

enum PlaybackState: Equatable, Sendable {
    case idle
    case opening
    case buffering
    case playing
    case paused
    case stopped
    case ended
    case failed(String)
}

/// Live numbers reported by the engine, used by the UI and the self-test.
struct PlaybackDiagnostics: Equatable, Sendable {
    var videoSize: CGSize = .zero
    var audioTrackCount = 0
    var positionSeconds: Double = 0
    var decodedVideoFrames = 0
    var displayedPictures = 0
    var decodedAudioBlocks = 0
    var playedAudioBuffers = 0
}

/// Abstraction over a media engine. `VLCPlaybackEngine` is the primary
/// implementation; an AVPlayer-based engine can be added later behind the
/// same protocol without touching view models or views.
@MainActor
protocol PlaybackEngine: AnyObject {
    var state: PlaybackState { get }
    var diagnostics: PlaybackDiagnostics { get }
    /// Volume in the range 0...100.
    var volume: Int { get set }
    /// Called on the main actor whenever `state` or `diagnostics` change.
    var onChange: (@MainActor () -> Void)? { get set }

    /// The view the engine renders video into.
    var videoView: NSView { get }

    func play(url: URL)
    func pause()
    func resume()
    func stop()
}
