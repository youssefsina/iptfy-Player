import AppKit
@testable import Streamly

@MainActor
final class MockPlaybackEngine: PlaybackEngine {
    var state: PlaybackState = .idle
    var diagnostics = PlaybackDiagnostics()
    var volume = 0
    var onChange: (@MainActor () -> Void)?
    let videoView = NSView()

    private(set) var playedURLs: [URL] = []
    private(set) var pauseCount = 0
    private(set) var resumeCount = 0
    private(set) var stopCount = 0

    func play(url: URL) { playedURLs.append(url); state = .opening; onChange?() }
    func pause() { pauseCount += 1; state = .paused; onChange?() }
    func resume() { resumeCount += 1; state = .playing; onChange?() }
    func stop() { stopCount += 1; state = .stopped; onChange?() }

    /// Simulates the engine reporting a new state asynchronously.
    func emit(_ newState: PlaybackState) { state = newState; onChange?() }
}
